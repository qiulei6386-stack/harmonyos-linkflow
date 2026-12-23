//go:build singbox

package engine

import (
	"context"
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
// A network that is away for a while, for however long and however often, costs no connection, and neither does a slow
// answer: a node acknowledges what it gets whether or not it has an answer yet. Nothing is sent to find this out except, as
// far as nobody else happens to connect to the node, those two new connections, which are closed at once. Nothing runs on a
// connection that waits for nothing: the clock starts with something sent and stops with its acknowledgement.
//
// When one connection turns out to be lost, others of that node may be. Those that have been silent since are asked in the
// same way, with two of the kernel's keepalive packets: an application that only waits for a message learns it too.
const (
	tcpLineDoubt   = 1500 * time.Millisecond // before the node is asked for a new connection
	tcpLineSilence = 3 * time.Second         // before a connection is given up
	tcpLineMargin  = 500 * time.Millisecond  // for an acknowledgement, and two round trips
	tcpLineProbe   = 10 * time.Second        // for a new connection
	tcpLineRest    = 5 * time.Second         // after one that failed, and longer the longer they do
	tcpLineAnswer  = time.Second             // for a silent connection that is asked, and for a node that is there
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

	mu    sync.Mutex
	peers map[string]*tcpPeer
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
	conn    *net.TCPConn
	socket  syscall.RawConn
	timer   *time.Timer
	waiting atomic.Bool // the clock runs
	looked  atomic.Bool // since it started
	gaveUp  atomic.Bool

	mu    sync.Mutex
	since time.Time // the first thing sent that may not have been acknowledged
	doubt time.Time // when it had been silent for too long
	works time.Time // when the node first took a new connection after that
}

func newTCPLines(dial func(context.Context, string, string) (net.Conn, error)) *tcpLines {
	return &tcpLines{dial: dial, peers: map[string]*tcpPeer{}}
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
	l.timer = time.AfterFunc(time.Hour, l.look)
	l.timer.Stop()
	n.mu.Lock()
	defer n.mu.Unlock()
	l.peer = n.peers[l.address]
	if l.peer == nil {
		l.peer = &tcpPeer{lines: map[*tcpLine]struct{}{}}
		n.peers[l.address] = l.peer
	}
	l.peer.lines[l] = struct{}{}
	l.peer.took(state)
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

func (l *tcpLine) closed() {
	l.timer.Stop()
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
	if !l.waiting.Load() && !l.gaveUp.Load() {
		l.since, l.doubt, l.works = time.Now(), time.Time{}, time.Time{}
		l.wait(tcpLineDoubt)
	}
}

// wait runs with mu held.
func (l *tcpLine) wait(d time.Duration) {
	l.looked.Store(false)
	l.waiting.Store(true)
	l.timer.Reset(d)
}

// received: something came. With it usually came the acknowledgement, and the clock need not wake anybody.
func (l *tcpLine) received() {
	if !l.waiting.Load() || l.looked.Swap(true) {
		return
	}
	l.mu.Lock()
	defer l.mu.Unlock()
	if state, ok := readTCPLine(l.socket); ok && !state.unacked {
		l.waiting.Store(false)
		l.timer.Stop()
	}
}

// look decides, or says when to look again.
func (l *tcpLine) look() {
	l.mu.Lock()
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

// hurry looks now.
func (l *tcpLine) hurry() {
	l.mu.Lock()
	defer l.mu.Unlock()
	if l.waiting.Load() {
		l.timer.Reset(0)
	}
}

// giveUp ends a connection that is lost, and has the others of its node asked that have been silent since then.
func (l *tcpLine) giveUp(since time.Time) {
	l.end()
	l.node.mu.Lock()
	defer l.node.mu.Unlock()
	if !l.peer.asking { // it may be gone from the list already, or not
		l.peer.asking = true
		go l.node.ask(l.peer, since)
	}
}

// end closes it. What was sent on it is not repeated any more.
func (l *tcpLine) end() {
	l.gaveUp.Store(true)
	nodeTCP.lost.Add(1)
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
	if p.stop != nil {
		return
	}
	ctx, cancel := context.WithTimeout(context.Background(), tcpLineProbe)
	p.stop = cancel
	go func() {
		defer cancel()
		begin := time.Now()
		conn, err := n.dial(ctx, "tcp", l.address)
		var state tcpLineState
		if err == nil {
			if c, ok := conn.(syscall.Conn); ok {
				if socket, err := c.SyscallConn(); err == nil {
					state, _ = readTCPLine(socket)
				}
			}
			_ = conn.Close()
		}
		n.mu.Lock()
		waiting := p.then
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
		}
	}()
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
		for _, l := range silent {
			restTCPLine(l.socket)
		}
		silent = slices.DeleteFunc(silent, func(l *tcpLine) bool { return !l.silentSince(began) })
		if len(silent) == 0 {
			return
		}
		there := make(chan struct{})
		n.reach(silent[0], func() { close(there) })
		select {
		case <-there:
		case <-time.After(tcpLineAnswer):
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
