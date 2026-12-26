//go:build singbox

package engine

import (
	"context"
	"errors"
	"io"
	"net"
	"slices"
	"sync"
	"sync/atomic"
	"syscall"
	"time"
)

// A node over TCP can be lost without a word: a NAT forgets the connection while the phone sleeps, a carrier changes the
// way, the node loses its power. New connections work at once. What is sent on the old ones the kernel repeats for a
// quarter of an hour, and all that time the application behind such a connection waits, as does every request of a node
// whose requests share one connection (gRPC, HTTP/2, AnyTLS) and every lookup on a resolver's.
//
// The kernel knows better: it notes when the other side last acknowledged anything. A connection is given up here when
//
//   - nothing has been acknowledged for about tcpLineSilence although something was sent, and the kernel had to repeat it;
//   - the kernel repeated it once more after that, and that was not acknowledged either; and
//   - the node, at the same address, took a new connection between the doubt and that repetition, and another one right after
//     it. So the network worked, and the node, or something on the way, knows nothing of the old connection any more.
//
// A network that is away for a while, for however long and however often, costs no connection in use, and neither does a slow
// answer: a node acknowledges what it gets whether or not it has an answer yet. Nothing is sent to find this out except, as
// far as nobody else happens to connect to the node, those two new connections, which are closed at once. Nothing runs on a
// connection that waits for nothing: the clock starts with something sent and stops with its acknowledgement.
//
// When one connection turns out to be lost, others of that node may be. Those that have been silent since are asked in the
// same way, with two of the kernel's keepalive packets: an application that only waits for a message learns it too. Those
// that nobody uses, because AnyTLS keeps them for a next request, are ended at once. mini-box has silent ones asked at two
// other times as well (miniSleep).
const (
	tcpLineDoubt   = 1500 * time.Millisecond // before the node is asked for a new connection
	tcpLineSilence = 3 * time.Second         // before a connection is given up
	tcpLineMargin  = 500 * time.Millisecond  // for an acknowledgement, and two round trips
	tcpLineProbe   = 10 * time.Second        // for a new connection
	tcpLineRest    = 5 * time.Second         // after one that failed, and longer the longer they do
	tcpLineAnswer  = time.Second             // for a silent connection that is asked, and for a node that is there

	// AnyTLS keeps a connection for the next request. If the node does not confirm that one within this time, the library ends
	// the connection by itself, just before the watch is sure, and says only that it is closed.
	anyTLSPatience = 3 * time.Second
)

// tcpLineState is what the kernel tells of a connection.
type tcpLineState struct {
	unacked, repeated      bool // something is on its way, for the second time at least
	clean                  bool // nothing was ever repeated
	lastSent, lastHeard    time.Duration
	untilRepeat, roundTrip time.Duration
}

// tcpLines are the connections to one node.
type tcpLines struct {
	dial func(ctx context.Context, network, address string) (net.Conn, error) // for a new connection, outside the tunnel
	lost atomic.Int64                                                         // when one was last given up
	kept bool                                                                 // an AnyTLS node's: they wait for a next request

	mu      sync.Mutex
	asleep  bool // no keepalive packets by themselves, see miniSleep
	peers   map[string]*tcpPeer
	refused func(began time.Time)       // the node took no new connection; may be nil
	route   uint64                      // identifies the probe target, even after a switch away and back
	instead func(context.Context) error // shows that the network works when another node has this one's place, see leave
}

// tcpPeer is one address of a node.
type tcpPeer struct {
	lines   map[*tcpLine]struct{}
	reached tcpReach
	stop    context.CancelFunc // of the attempt to connect that is under way
	then    []func()           // when it succeeds
	away    time.Time          // since when they fail
	again   time.Time          // not to be tried before
	asking  bool               // the silent ones
}

// tcpReach is the last new connection a peer took: when, how long an answer took then, and whether the first packet was
// enough. If not, the network may have come back only just before.
type tcpReach struct {
	at    time.Time
	trip  time.Duration
	clean bool
}

type tcpLine struct {
	node    *tcpLines
	peer    *tcpPeer
	address string
	local   string
	conn    *net.TCPConn
	socket  syscall.RawConn
	waiting atomic.Bool // the clock runs
	looked  atomic.Bool // since it started
	gaveUp  atomic.Bool
	known   atomic.Bool  // requests on it are counted, see carries
	users   atomic.Int32 // those that have not ended

	mu    sync.Mutex
	done  bool        // Close won, including against writes or callbacks already in flight
	timer *time.Timer // first allocated on a successful write
	since time.Time   // the first thing sent that may not have been acknowledged
	doubt time.Time   // when it had been silent for too long
	works time.Time   // when the node first took a new connection after that
}

func newTCPLines(dial func(context.Context, string, string) (net.Conn, error)) *tcpLines {
	return &tcpLines{dial: dial, peers: map[string]*tcpPeer{}}
}

// lookupOnLine is what is known of a connection to a resolver through the node.
type lookupOnLine struct {
	node  *tcpLines
	since time.Time
	heard atomic.Bool
}

// lost tells, when it has ended, whether the connection to the node that it used was lost. What was asked on it is asked
// again then. One that ends after the node has lost a connection counts as such: that was probably the one.
func (l *lookupOnLine) lost(err error) bool {
	return l.node.lost.Load() > l.since.UnixNano() ||
		l.node.kept && !l.heard.Load() && time.Since(l.since) >= anyTLSPatience && (errors.Is(err, net.ErrClosed) || errors.Is(err, io.ErrUnexpectedEOF))
}

// add notes a connection the node has just taken. It returns nil if this kernel does not tell how a connection fares:
// nothing is decided without that.
func (n *tcpLines) add(conn *net.TCPConn) *tcpLine {
	socket, err := conn.SyscallConn()
	if err != nil {
		return nil
	}
	state, ok := readTCPLine(socket)
	if !ok {
		nodeTCP.unreadable.Add(1)
		return nil
	}
	nodeTCP.watched.Add(1)
	l := &tcpLine{node: n, address: conn.RemoteAddr().String(), conn: conn, socket: socket}
	if n.kept {
		l.local = conn.LocalAddr().String()
	}
	n.mu.Lock()
	defer n.mu.Unlock()
	l.peer = n.peers[l.address]
	if l.peer == nil {
		l.peer = &tcpPeer{lines: map[*tcpLine]struct{}{}}
		n.peers[l.address] = l.peer
	}
	l.peer.lines[l] = struct{}{}
	l.peer.took(state)
	if n.asleep {
		restTCPLine(socket, true)
	}
	return l
}

// took: the peer has taken a new connection. The node's mu is held.
func (p *tcpPeer) took(state tcpLineState) {
	if state.roundTrip == 0 {
		state.roundTrip = time.Second // the kernel had to repeat the first packet and does not know
	}
	p.reached = tcpReach{time.Now(), state.roundTrip, state.clean}
	p.away, p.again = time.Time{}, time.Time{}
}

// stopWatchLocked disarms a terminal connection even if a transport
// wrapper calls closed later. The caller holds l.mu.
func (l *tcpLine) stopWatchLocked() {
	l.waiting.Store(false)
	if l.timer != nil {
		l.timer.Stop()
		l.timer = nil
	}
}

func (l *tcpLine) closed() {
	// A successful kernel write may report back after Close. Stop the
	// watch under the same lock used by sent, look and hurry to arm it.
	l.mu.Lock()
	l.done = true
	l.stopWatchLocked()
	l.mu.Unlock()

	l.node.mu.Lock()
	defer l.node.mu.Unlock()
	delete(l.peer.lines, l)
	if len(l.peer.lines) == 0 && l.node.peers[l.address] == l.peer {
		delete(l.node.peers, l.address)
		if l.peer.stop != nil {
			l.peer.stop() // nobody wants to know any more
		}
	}
}

// sent: something went to the kernel.
func (l *tcpLine) sent() {
	if l.waiting.Load() {
		return
	}
	l.mu.Lock()
	defer l.mu.Unlock()
	if !l.done && !l.waiting.Load() && !l.gaveUp.Load() {
		l.since, l.doubt, l.works = time.Now(), time.Time{}, time.Time{}
		l.wait(tcpLineDoubt)
	}
}

// wait runs with mu held.
func (l *tcpLine) wait(d time.Duration) {
	l.looked.Store(false)
	l.waiting.Store(true)
	if l.timer == nil {
		l.timer = time.AfterFunc(d, l.look)
	} else {
		l.timer.Reset(d)
	}
}

// received: something came. With it usually came the acknowledgement, and the clock need not wake anybody.
func (l *tcpLine) received() {
	if !l.waiting.Load() || l.looked.Swap(true) {
		return
	}
	l.checkAck(readTCPLine)
}

func (l *tcpLine) checkAck(read func(syscall.RawConn) (tcpLineState, bool)) {
	l.mu.Lock()
	defer l.mu.Unlock()
	if !l.waiting.Load() {
		return
	}
	// Make a writer arriving after the ACK snapshot take the lock. Otherwise
	// sent could see the previous watch and return just before we stop it.
	l.waiting.Store(false)
	if state, ok := read(l.socket); ok && !state.unacked {
		l.timer.Stop()
	} else {
		l.waiting.Store(true) // retain the original timer and its evidence
	}
}

// look decides, or says when to look again.
func (l *tcpLine) look() {
	l.mu.Lock()
	if !l.waiting.Load() {
		l.mu.Unlock()
		return // an acknowledgement or Close has already stopped the watch
	}
	l.waiting.Store(false) // before the kernel is asked: what is sent from now on starts the clock again
	state, ok := readTCPLine(l.socket)
	if !ok || !state.unacked || l.gaveUp.Load() {
		l.mu.Unlock()
		return
	}
	now := time.Now()
	silent := min(now.Sub(l.since), state.lastHeard)
	if silent < tcpLineDoubt || !state.repeated {
		l.doubt, l.works = time.Time{}, time.Time{}
		l.wait(max(tcpLineDoubt-silent, state.untilRepeat, tcpLineDoubt/10))
		l.mu.Unlock()
		return
	}
	if l.doubt.IsZero() {
		l.doubt = now
	}
	verdict, works, d := judgeTCPLine(state, silent, now, l.doubt, l.works, l.node.reached(l.peer))
	if verdict == tcpLost {
		l.mu.Unlock()
		l.giveUp(works)
		return
	}
	if verdict == tcpAsk {
		l.node.reach(l, l.hurry)
	}
	l.works = works
	l.wait(d)
	l.mu.Unlock()
}

type tcpVerdict int

const (
	tcpWait tcpVerdict = iota
	tcpAsk             // the node for a new connection
	tcpLost
)

// judgeTCPLine tells of a connection that has been silent for too long, although something was repeated, whether it is lost,
// or when to look again. doubt is when that was first seen, works when the node first took a new connection after that, as
// far as is known, and reached when it last took one.
func judgeTCPLine(state tcpLineState, silent time.Duration, now, doubt, works time.Time, reached tcpReach) (tcpVerdict, time.Time, time.Duration) {
	repeated := now.Add(-state.lastSent)
	margin := tcpLineMargin + 2*reached.trip
	next := max(state.untilRepeat, 0) + margin
	if works.IsZero() && reached.at.After(doubt) {
		works = reached.at
	}
	switch {
	case works.IsZero():
		return tcpAsk, works, next
	case repeated.Before(works) || state.lastHeard < state.lastSent:
		return tcpWait, works, next
	case state.lastSent < margin:
		return tcpWait, works, margin - state.lastSent
	case !reached.at.After(repeated):
		return tcpAsk, works, next
	case !reached.clean || reached.at.Sub(repeated) > margin+reached.trip+tcpLineMargin:
		return tcpWait, reached.at, next // the network may have been away when that was sent: it all starts over
	case silent < tcpLineSilence:
		return tcpWait, works, tcpLineSilence - silent
	}
	return tcpLost, works, 0
}

// owes tells for how long the node has acknowledged nothing although something was sent to it, and repeated. 0: it has, or it
// may only be slow.
func (l *tcpLine) owes() time.Duration {
	l.mu.Lock()
	defer l.mu.Unlock()
	if !l.waiting.Load() { // with mu held: look stops the clock for a moment
		return 0
	}
	state, _ := readTCPLine(l.socket)
	return state.owes(time.Since(l.since))
}

func (s tcpLineState) owes(sent time.Duration) time.Duration {
	silent := min(sent, s.lastHeard)
	if !s.unacked || !s.repeated || silent < max(tcpLineAnswer, tcpLineMargin+2*s.roundTrip) {
		return 0
	}
	return silent
}

// silent is the longest time that the node owes an acknowledgement on any of its connections.
func (n *tcpLines) silent() (longest time.Duration) {
	var lines []*tcpLine
	n.mu.Lock()
	for _, p := range n.peers {
		for l := range p.lines {
			lines = append(lines, l)
		}
	}
	n.mu.Unlock()
	for _, l := range lines {
		longest = max(longest, l.owes())
	}
	return longest
}

// carries finds the connection that a request on an AnyTLS node has just been put on, by its address on this side, and counts
// the request. nil: it is gone again.
func (n *tcpLines) carries(request interface{ LocalAddr() net.Addr }) *tcpLine {
	address := request.LocalAddr()
	if address == nil {
		return nil
	}
	local := address.String()
	n.mu.Lock()
	defer n.mu.Unlock()
	for _, p := range n.peers {
		for l := range p.lines {
			if l.local == local && !l.gaveUp.Load() {
				l.known.Store(true)
				l.users.Add(1)
				return l
			}
		}
	}
	return nil
}

// leaves: a request on the connection has ended, and AnyTLS keeps it for the next one. Not if the node owes an answer to what
// was sent.
func (l *tcpLine) leaves() {
	silent := l.owes()
	if l.users.Add(-1); silent > 0 {
		l.node.dropSpares(time.Now().Add(-silent))
	}
}

// dropSpares ends the connections that AnyTLS keeps for a next request and that have been silent since then. Another one of
// the same node was as well, and is lost or looks like it: they most likely are, too. A new connection costs a handshake, a
// lost one holds up a request for three seconds. Connections that carry a request are not touched.
func (n *tcpLines) dropSpares(since time.Time) {
	var spare []*tcpLine
	n.mu.Lock()
	for _, p := range n.peers {
		for l := range p.lines {
			if l.known.Load() && l.users.Load() == 0 {
				spare = append(spare, l)
			}
		}
	}
	n.mu.Unlock()
	for _, l := range spare {
		// The kernel counts in ticks, and it may be the very connection that tells since when.
		if state, ok := readTCPLine(l.socket); ok && state.lastHeard+20*time.Millisecond >= time.Since(since) {
			l.drop()
		}
	}
}

// hurry looks now.
func (l *tcpLine) hurry() {
	l.mu.Lock()
	defer l.mu.Unlock()
	// An ACK may have stopped the old watch and a later write started
	// another one. Only evidence newer than the current doubt can help.
	if l.waiting.Load() && !l.doubt.IsZero() && l.node.reached(l.peer).at.After(l.doubt) {
		l.timer.Reset(0)
	}
}

// giveUp ends a connection that is lost, and has the others of its node asked that have been silent since then.
func (l *tcpLine) giveUp(since time.Time) {
	if !l.claimLoss(false) {
		return
	}
	l.node.dropSpares(since) // first: what was asked on this one is asked again at once
	l.finishLoss()
	l.node.mu.Lock()
	defer l.node.mu.Unlock()
	if !l.peer.asking { // it may be gone from the list already, or not
		l.peer.asking = true
		go l.node.ask(l.peer, since)
	}
}

// end closes it. What was sent on it is not repeated any more.
func (l *tcpLine) end() {
	if l.claimLoss(false) {
		l.finishLoss()
	}
}

// A delayed verdict must not turn a local close into a timeout, or
// account for the same loss twice. Take locks in the same order as look.
func (l *tcpLine) claimLoss(spare bool) bool {
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.done || l.gaveUp.Load() {
		return false
	}
	if spare {
		// The kernel inspection was outside the node lock. A request may
		// have claimed this connection in the meantime (see carries).
		l.node.mu.Lock()
		defer l.node.mu.Unlock()
		if !l.known.Load() || l.users.Load() != 0 {
			return false
		}
	}
	l.gaveUp.Store(true)
	l.stopWatchLocked()
	return true
}

func (l *tcpLine) finishLoss() {
	nodeTCP.lost.Add(1)
	l.dropSocket()
}

// A spare that is retired with another line is not an independent loss.
func (l *tcpLine) drop() {
	if l.claimLoss(true) {
		l.dropSocket()
	}
}

func (l *tcpLine) dropSocket() {
	l.node.lost.Store(time.Now().UnixNano())
	_ = l.conn.SetLinger(0)
	_ = l.conn.Close()
}

func (n *tcpLines) reached(p *tcpPeer) tcpReach {
	n.mu.Lock()
	defer n.mu.Unlock()
	return p.reached
}

// reach asks the line's peer for a new connection, and calls then if it takes one. There is one attempt at a time, and fewer
// and fewer of them while the node or the whole network is away, however many connections wait.
func (n *tcpLines) reach(l *tcpLine, then func()) {
	n.mu.Lock()
	defer n.mu.Unlock()
	p := l.peer
	if len(p.lines) == 0 || time.Now().Before(p.again) {
		return
	}
	p.then = append(p.then, then)
	if p.stop == nil {
		n.connect(p, l.address)
	}
}

// connect runs with mu held.
func (n *tcpLines) connect(p *tcpPeer, address string) {
	ctx, cancel := context.WithTimeout(context.Background(), tcpLineProbe)
	p.stop = cancel
	instead, route := n.instead, n.route
	go func() {
		defer cancel()
		begin := time.Now()
		state, err := n.anew(ctx, address, instead)
		n.mu.Lock()
		if len(p.lines) == 0 {
			// The last line closed. Even a late success has no listeners.
			p.stop, p.then = nil, nil
			n.mu.Unlock()
			return
		}
		if route != n.route {
			// The route changed while the probe was in flight. A canceled
			// dial may still succeed. Check the current route for the waiters.
			n.connect(p, address)
			n.mu.Unlock()
			return
		}
		waiting, refused := p.then, n.refused
		p.stop, p.then = nil, nil
		if err == nil {
			p.took(state)
		} else {
			if p.away.IsZero() {
				p.away = begin
			}
			p.again = time.Now().Add(max(tcpLineRest, time.Since(p.away)/2))
		}
		n.mu.Unlock()
		if err == nil {
			for _, then := range waiting {
				then()
			}
		} else if refused != nil && instead == nil && !errors.Is(ctx.Err(), context.Canceled) {
			refused(begin)
		}
	}()
}

func (n *tcpLines) anew(ctx context.Context, address string, instead func(context.Context) error) (state tcpLineState, err error) {
	if instead != nil {
		begin := time.Now()
		err = instead(ctx)
		return tcpLineState{clean: true, roundTrip: time.Since(begin)}, err
	}
	conn, err := n.dial(ctx, "tcp", address)
	if err != nil {
		return state, err
	}
	if c, ok := conn.(syscall.Conn); ok {
		if socket, err := c.SyscallConn(); err == nil {
			state, _ = readTCPLine(socket)
		}
	}
	_ = conn.Close()
	return state, nil
}

// leave, see nodePlace. What was sent on the connections and not acknowledged for long is lost, and those that are silent
// are asked at once.
func (n *tcpLines) leave(instead func(context.Context) error) {
	var lost []*tcpLine
	n.mu.Lock()
	n.route++
	n.instead = instead
	for _, p := range n.peers {
		p.away, p.again = time.Time{}, time.Time{}
		if p.stop != nil {
			p.stop()
		}
		for l := range p.lines {
			if state, ok := readTCPLine(l.socket); ok && state.unacked && state.repeated && state.lastHeard >= tcpLineSilence {
				lost = append(lost, l)
			}
		}
		if !p.asking {
			p.asking = true
			go n.ask(p, time.Now())
		}
	}
	n.mu.Unlock()
	for _, l := range lost {
		l.end()
	}
}

func (n *tcpLines) onRefusal(refused func(began time.Time)) {
	n.mu.Lock()
	defer n.mu.Unlock()
	n.refused = refused
}

func (n *tcpLines) resume() {
	n.mu.Lock()
	defer n.mu.Unlock()
	if n.instead != nil {
		n.route++
		n.instead = nil
		for _, p := range n.peers {
			if p.stop != nil {
				p.stop()
			}
		}
	}
}

// setAsleep has the connections send no keepalive packets by themselves, or again.
func (n *tcpLines) setAsleep(asleep bool) {
	n.mu.Lock()
	defer n.mu.Unlock()
	n.asleep = asleep
	for _, p := range n.peers {
		for l := range p.lines {
			restTCPLine(l.socket, asleep)
		}
	}
}

// askSilent asks the connections that wait for nothing and have been silent since then.
func (n *tcpLines) askSilent(since time.Time) {
	n.mu.Lock()
	defer n.mu.Unlock()
	for _, p := range n.peers {
		if !p.asking {
			p.asking = true
			go n.ask(p, since)
		}
	}
}

// ask finds out about the peer's connections that wait for nothing and have been silent since then. The other side answers
// a keepalive packet if it knows the connection. Those that stay silent twice are given up, if the node takes a new
// connection after each time. All others go back to their rare keepalive.
func (n *tcpLines) ask(p *tcpPeer, since time.Time) {
	n.mu.Lock()
	var silent []*tcpLine
	for l := range p.lines {
		silent = append(silent, l)
	}
	n.mu.Unlock()
	defer func() {
		n.mu.Lock()
		p.asking = false
		n.mu.Unlock()
	}()
	for range 2 {
		began := time.Now()
		silent = slices.DeleteFunc(silent, func(l *tcpLine) bool { return !l.silentSince(since) || !hurryTCPLine(l.socket) })
		if len(silent) == 0 {
			return
		}
		time.Sleep(max(tcpLineAnswer, tcpLineMargin+2*n.reached(p).trip))
		n.mu.Lock() // setAsleep comes before or after
		for _, l := range silent {
			restTCPLine(l.socket, n.asleep)
		}
		n.mu.Unlock()
		silent = slices.DeleteFunc(silent, func(l *tcpLine) bool { return !l.silentSince(began) })
		if len(silent) == 0 {
			return
		}
		there, patience := make(chan struct{}), tcpLineAnswer
		n.mu.Lock()
		if n.instead != nil {
			patience = tcpLineProbe // more than one round trip, on a way that nobody has used yet
		}
		n.mu.Unlock()
		n.reach(silent[0], func() { close(there) })
		select {
		case <-there:
		case <-time.After(patience):
			return // the network is away, and they may well live
		}
		since = began
	}
	for _, l := range silent {
		if l.silentSince(since) {
			l.end()
		}
	}
}

// silentSince: nothing was heard on the connection since then, and nothing waits for an acknowledgement.
func (l *tcpLine) silentSince(then time.Time) bool {
	state, ok := readTCPLine(l.socket)
	return ok && !state.unacked && time.Now().Add(-state.lastHeard).Before(then)
}
