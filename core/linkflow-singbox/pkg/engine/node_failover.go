package engine

import (
	"context"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"errors"
	"net"
	"os"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// A node can stop working while the phone is locked. The page, which used to change to a backup then, is frozen or gone at
// that time, so the core does it: new requests leave through the node the user selected, and when that one no longer works,
// through one of the backups the user named for this. Never through any other node, and never directly.
//
// Nothing is tested for its own sake, and nothing wakes anybody. What applications ask for tells how the node fares:
//
//   - The node is suspected when failoverFailures requests in a row have failed because of it, one after the other, for at
//     least failoverOutage. Either it took no connection, or the resolver behind it did not answer. A site that does not
//     answer proves nothing, and neither does anything that began before the network changed.
//   - Then it is tried once, against the backups, in the user's order: each has to bring about a TLS handshake that only the
//     resolver itself can finish. If the node in use does it too, it stays. If a backup does and that node does not, the
//     backup takes its place. If nobody does, the network is probably away: everything stays as it is.
//   - After a trial that changed nothing the next one waits, longer each time. After a change it waits as well, and there are
//     at most failoverTurns of them in failoverWindow. Nothing ever changes back by itself.
//
// Requests that meet a suspected node wait for the outcome instead of failing: an application that hears of a failure while
// the phone is locked may not try again for many minutes.
const (
	failoverFailures = 3
	failoverOutage   = 15 * time.Second // a node that only restarts is back sooner
	failoverSlow     = 3 * time.Second  // a request to a suspected node counts as failed when it took this long
	failoverUnheard  = time.Second      // a question to the resolver, when whoever asked gave up so long after it
	failoverStagger  = 2 * time.Second  // from one backup to the next, unless it fails sooner
	failoverCheck    = 10 * time.Second // for one node
	failoverFair     = 5 * time.Second  // for the node in use when a backup has done it, or three times what that took
	failoverPatience = 8 * time.Second  // a request that has failed waits this long for the outcome
	failoverRest     = 30 * time.Second // after a trial that changed nothing, then twice as long each time
	failoverMaxRest  = 15 * time.Minute
	failoverCooldown = 3 * time.Minute // after a change, and twice as long after a second one
	failoverWindow   = 30 * time.Minute
	failoverTurns    = 3
	failoverSkip     = 15 * time.Minute // for a node that failed a trial

	maxFailoverNodes = 9 // the selected one and eight backups, as many as the page takes
)

// failoverType is the kind of exit that stands for them in a document of sing-box's.
const failoverType = "failover"

// NodeFailoverReport tells the App which node is in use, by the names the document gives them, and how it came to that.
type NodeFailoverReport struct {
	Node    string `json:"node"`
	From    string `json:"from,omitempty"`   // what was in use before the last change
	Reason  string `json:"reason,omitempty"` // "connection": the node took none; "answer": nothing came back through it
	AtMs    int64  `json:"atMs,omitempty"`   // when that was
	Changes uint64 `json:"changes"`
	Trials  uint64 `json:"trials"`
	Alarms  uint64 `json:"alarms"`  // trials the node in use passed
	Nobody  uint64 `json:"nobody"`  // trials nobody passed
	Backups int    `json:"backups"` // nodes that may still take its place

	Nodes []string `json:"nodes"` // all the document names, the selected one first
}

// failureRun is a number of requests that failed one after the other.
type failureRun struct {
	count int
	first time.Time // when the first of them began
	last  time.Time // when the last was seen to have failed
}

// with is the run with one more. Requests that were under way together count once.
func (r failureRun) with(began, now time.Time) failureRun {
	switch {
	case r.count == 0:
		return failureRun{1, began, now}
	case began.Before(r.last):
		return r
	}
	return failureRun{r.count + 1, r.first, now}
}

func (r failureRun) suspicious(now time.Time) bool {
	return r.count >= failoverFailures && elapsed(now, r.first) >= failoverOutage
}

// elapsed counts the time the device was suspended, during which Go's clock stands still.
func elapsed(now, then time.Time) time.Duration {
	return max(now.Sub(then), now.Round(0).Sub(then.Round(0)))
}

// failoverMemory is what stays when a core with the same document takes the place of another, to recover a connection: the
// node in use above all.
type failoverMemory struct {
	mu      sync.Mutex
	tags    []string
	node    int
	barred  []bool // the user took these back since the connection began
	off     bool   // the node in use stays, whatever happens
	skip    []time.Time
	turns   []time.Time // the changes that still count
	dials   failureRun  // connections the node did not take
	lookups failureRun  // questions to the resolver that did not get through
	rest    time.Duration
	tried   time.Time
	report  NodeFailoverReport
	probing *nodeFailover // only during a trial; a restriction must reach it even while the page sleeps
}

// failoverKeeper holds it for the controller, with what a core that finds none is to begin with.
type failoverKeeper struct {
	mu       sync.Mutex
	document [sha256.Size]byte
	memory   *failoverMemory
	first    string   // the node to begin with; empty: the selected one
	limited  bool     // only these may be used
	allowed  []string //
}

// memoryFor is what the last core left if it ran document, and a new start otherwise.
func (k *failoverKeeper) memoryFor(document string, tags []string) *failoverMemory {
	fresh := &failoverMemory{tags: tags, barred: make([]bool, len(tags)), skip: make([]time.Time, len(tags))}
	if k == nil {
		return fresh
	}
	k.mu.Lock()
	defer k.mu.Unlock()
	sum := sha256.Sum256([]byte(document))
	if k.memory == nil || k.document != sum || !slices.Equal(k.memory.tags, tags) {
		k.document, k.memory = sum, fresh
		fresh.node = max(slices.Index(tags, k.first), 0)
		if k.limited {
			fresh.limit(k.allowed)
		}
	}
	return k.memory
}

// nodeOrder is what the VPN process says of the nodes.
type nodeOrder struct {
	begin   bool     // the user connects: everything starts over, with the node the user selected
	first   string   // the connection goes on in another process, with the node it had come to
	allowed []string // otherwise: of the document's nodes only these may still take over; none: the one in use stays
}

// parseFailoverNodes reads such an order: "NODES|*", "NODES|=a", "NODES|a,b" and "NODES|".
func parseFailoverNodes(message string) (order nodeOrder, ok bool) {
	kind, list, ok := strings.Cut(message, "|")
	if !ok || kind != "NODES" {
		return order, false
	}
	if order.begin = list == "*"; order.begin {
		return order, true
	}
	if first, found := strings.CutPrefix(list, "="); found {
		order.first = strings.TrimSpace(first)
		return order, true
	}
	for tag := range strings.SplitSeq(list, ",") {
		if tag = strings.TrimSpace(tag); tag != "" {
			order.allowed = append(order.allowed, tag)
		}
	}
	return order, true
}

func (k *failoverKeeper) follow(order nodeOrder) {
	k.mu.Lock()
	defer k.mu.Unlock()
	switch {
	case order.begin:
		k.memory, k.first, k.limited, k.allowed = nil, "", false, nil
	case order.first != "":
		k.first = order.first // a core that went on in this process knows better
	default:
		k.limited, k.allowed = true, order.allowed
		if m := k.memory; m != nil {
			m.mu.Lock()
			m.limit(order.allowed)
			m.mu.Unlock()
		}
	}
}

// limit leaves only the allowed nodes to take over. The memory's mu is held.
func (m *failoverMemory) limit(allowed []string) {
	if m.off = len(allowed) == 0; m.off {
		m.dials, m.lookups = failureRun{}, failureRun{} // nobody watches from now on
	}
	restricted := m.off
	for i, tag := range m.tags {
		barred := !slices.Contains(allowed, tag)
		if !m.barred[i] && barred {
			restricted = true
		}
		m.barred[i] = barred
	}
	// A trial retains the old candidate list. Cancel it now, even if the
	// user may add the same backup back before the probe would finish.
	if f := m.probing; restricted && f != nil {
		f.since = time.Now() // late failures cannot start the obsolete trial again
		f.finish(f.trial)
	}
}

// nodeFailover is the failover of one core.
type nodeFailover struct {
	check  func(ctx context.Context, node int) error // brings about a handshake with the resolver through that node
	turned func(from, to int)                        // what else a core does when another node takes over; may be nil
	online func() bool

	ctx    context.Context
	end    context.CancelFunc
	memory *failoverMemory

	// Guarded by the memory's mu.
	since     time.Time // what began before this tells nothing of the node in use now
	trial     *nodeTrial
	resolvers map[*resolverLine]struct{} // connections through the node in use
}

type nodeTrial struct {
	done    chan struct{}
	stop    context.CancelFunc
	reason  string
	changed bool // set before done is closed
}

func newNodeFailover(ctx context.Context, memory *failoverMemory, check func(context.Context, int) error) *nodeFailover {
	f := &nodeFailover{check: check, online: IsNetworkAvailable, memory: memory, since: time.Now(), resolvers: map[*resolverLine]struct{}{}}
	f.ctx, f.end = context.WithCancel(ctx)
	return f
}

// nodePlace is what a node keeps of its connections, for the failover it is part of.
type nodePlace interface {
	// onRefusal has refused called when a connection that gets no answer makes the node be asked for a new one, and it
	// takes none.
	onRefusal(refused func(began time.Time))
	// leave: another node has taken this one's place. New requests go there, and the connections of this one have to show
	// that they live. From now on instead shows that the network works, and no new connection of this node.
	leave(instead func(context.Context) error)
	// resume: the node has its place back.
	resume()
}

// attempt is one request: which node it uses, and since when.
type attempt struct {
	node  int
	began time.Time
	wary  bool       // something has failed since the node last worked
	trial *nodeTrial // that is under way
}

func (f *nodeFailover) begin() attempt {
	m := f.memory
	m.mu.Lock()
	defer m.mu.Unlock()
	return attempt{m.node, time.Now(), f.suspects(), f.trial}
}

// suspects reports whether something has failed since the node in use last worked. The memory's mu is held.
func (f *nodeFailover) suspects() bool {
	m := f.memory
	return !m.off && (f.trial != nil || m.dials.count > 0 || m.lookups.count > 0)
}

func (f *nodeFailover) current() int {
	f.memory.mu.Lock()
	defer f.memory.mu.Unlock()
	return f.memory.node
}

// tells reports whether an attempt says anything of the node in use now. The memory's mu is held.
func (f *nodeFailover) tells(a attempt) bool {
	return a.node == f.memory.node && !a.began.Before(f.since) && f.ctx.Err() == nil && !f.memory.off
}

// worked: the node took a connection, or, if answered, brought an answer from the resolver.
func (f *nodeFailover) worked(a attempt, answered bool) {
	m := f.memory
	m.mu.Lock()
	defer m.mu.Unlock()
	if !f.tells(a) {
		return
	}
	if answered {
		m.lookups = failureRun{}
	} else {
		m.dials = failureRun{}
	}
	if m.dials.count > 0 || m.lookups.count > 0 {
		return
	}
	m.rest = 0
	if t := f.trial; t != nil {
		m.report.Alarms++
		f.finish(t)
	}
}

// failed: the node took no connection, or, if asked, brought no answer from the resolver. It returns the trial that will
// decide about the node, if there is one. A request that is not over yet is only considered.
func (f *nodeFailover) failed(a attempt, asked, dialed, over bool) *nodeTrial {
	m := f.memory
	m.mu.Lock()
	defer m.mu.Unlock()
	if !f.tells(a) || !f.online() {
		return nil
	}
	now := time.Now()
	dials, lookups := m.dials, m.lookups
	if dialed {
		dials = dials.with(a.began, now)
	}
	if asked {
		lookups = lookups.with(a.began, now)
	}
	if over {
		m.dials, m.lookups = dials, lookups
	}
	if f.trial == nil && (dials.suspicious(now) || lookups.suspicious(now)) {
		if order := f.candidates(now); len(order) > 0 {
			reason := "connection"
			if !dials.suspicious(now) {
				reason = "answer"
			}
			ctx, stop := context.WithCancel(f.ctx)
			f.trial = &nodeTrial{done: make(chan struct{}), stop: stop, reason: reason}
			m.probing = f
			m.report.Trials++
			go f.try(ctx, f.trial, m.node, order)
		}
	}
	return f.trial
}

// candidates are the nodes that may take over now, the selected one first and then the backups in the user's order. The
// memory's mu is held.
func (f *nodeFailover) candidates(now time.Time) (order []int) {
	m := f.memory
	m.turns = slices.DeleteFunc(m.turns, func(t time.Time) bool { return elapsed(now, t) >= failoverWindow })
	if n := len(m.turns); n >= failoverTurns || n > 0 && elapsed(now, m.turns[n-1]) < failoverCooldown<<(n-1) ||
		m.rest > 0 && elapsed(now, m.tried) < m.rest {
		return nil
	}
	for i := range m.tags {
		if i != m.node && !m.barred[i] && (m.skip[i].IsZero() || elapsed(now, m.skip[i]) >= failoverSkip) {
			order = append(order, i)
		}
	}
	return order
}

// try asks the node in use and the candidates.
func (f *nodeFailover) try(ctx context.Context, t *nodeTrial, current int, order []int) {
	defer t.stop() // whoever is still busy
	type outcome struct {
		node int
		err  error
		took time.Duration
	}
	outcomes := make(chan outcome, 1+len(order))
	waiting := 0
	ask := func(node int) {
		waiting++
		go func() {
			ctx, cancel := context.WithTimeout(ctx, failoverCheck)
			defer cancel()
			// The stagger timer and cancellation can become ready together.
			// Recheck admission under the same lock as a change of policy.
			m := f.memory
			m.mu.Lock()
			allowed := f.trial == t && !m.off && (node == current || !m.barred[node])
			m.mu.Unlock()
			if !allowed || ctx.Err() != nil {
				outcomes <- outcome{node: node, err: context.Canceled}
				return
			}
			began := time.Now()
			err := f.check(ctx, node)
			outcomes <- outcome{node, err, time.Since(began)}
		}()
	}
	began := time.Now()
	ask(current)
	waiting-- // it alone decides nothing
	next := time.NewTimer(0)
	defer next.Stop()
	var enough <-chan time.Time
	var failed []int
	left, found, lost := order, -1, false
	for {
		select {
		case <-next.C:
			if found < 0 && len(left) > 0 {
				ask(left[0])
				left = left[1:]
				next.Reset(failoverStagger)
			}
		case o := <-outcomes:
			switch {
			case o.node == current && o.err == nil:
				f.decide(ctx, t, current, current, nil)
				return
			case o.node == current:
				lost = true
			case o.err == nil && found < 0:
				found, waiting = o.node, waiting-1
				enough = time.After(max(failoverFair, 3*o.took) - time.Since(began))
			default:
				waiting--
				if o.err != nil {
					failed = append(failed, o.node)
				}
				next.Reset(0)
			}
		case <-enough:
			lost = true
		case <-ctx.Done():
			return // the network changed, the core ends, or a request got through
		}
		if found >= 0 && lost {
			f.decide(ctx, t, current, found, failed)
			return
		}
		if found < 0 && len(left) == 0 && waiting == 0 {
			f.decide(ctx, t, current, -1, nil)
			return
		}
	}
}

// decide ends a trial that found a node that works: the one in use, another, or none.
func (f *nodeFailover) decide(ctx context.Context, t *nodeTrial, current, found int, failed []int) {
	m := f.memory
	m.mu.Lock()
	if f.trial != t || ctx.Err() != nil {
		m.mu.Unlock()
		return
	}
	now := time.Now()
	if found < 0 || found == current || m.off || m.barred[found] {
		switch {
		case found == current:
			m.report.Alarms++
			m.dials, m.lookups = failureRun{}, failureRun{}
		case found < 0:
			m.report.Nobody++ // and the next request that fails after the rest is reason enough
		}
		m.rest, m.tried = min(max(failoverRest, 2*m.rest), failoverMaxRest), now
		f.finish(t)
		m.mu.Unlock()
		return
	}
	for _, node := range append(failed, current) {
		m.skip[node] = now
	}
	m.node, m.turns, m.rest = found, append(m.turns, now), 0
	m.dials, m.lookups = failureRun{}, failureRun{}
	m.report.Changes++
	m.report.From, m.report.Reason, m.report.AtMs = m.tags[current], t.reason, now.UnixMilli()
	resolvers := f.resolvers
	f.since, f.resolvers = now, map[*resolverLine]struct{}{}
	t.changed = true
	f.finish(t)
	m.mu.Unlock()
	for line := range resolvers {
		line.giveUp()
	}
	if f.turned != nil {
		f.turned(current, found)
	}
}

// finish runs with the memory's mu held.
func (f *nodeFailover) finish(t *nodeTrial) {
	f.trial = nil
	if f.memory.probing == f {
		f.memory.probing = nil
	}
	t.stop()
	close(t.done)
}

// changed: what is under way is about to be cut off, and says nothing of the node. On another network the node starts with a
// clean record, and so do the backups. The one in use stays.
func (f *nodeFailover) changed(network bool) {
	if f == nil {
		return
	}
	m := f.memory
	m.mu.Lock()
	defer m.mu.Unlock()
	f.since = time.Now()
	if network {
		m.dials, m.lookups, m.rest = failureRun{}, failureRun{}, 0
		clear(m.skip)
	}
	if f.trial != nil {
		f.finish(f.trial)
	}
}

// close ends the failover with its core.
func (f *nodeFailover) close() {
	if f == nil {
		return
	}
	m := f.memory
	m.mu.Lock()
	defer m.mu.Unlock()
	f.end()
	if f.trial != nil {
		f.finish(f.trial)
	}
}

func (f *nodeFailover) stats() *NodeFailoverReport {
	if f == nil {
		return nil
	}
	m := f.memory
	m.mu.Lock()
	defer m.mu.Unlock()
	report := m.report
	report.Node, report.Nodes = m.tags[m.node], m.tags
	for i := range m.tags {
		if i != m.node && !m.off && !m.barred[i] {
			report.Backups++
		}
	}
	return &report
}

// dialed notes how the attempt to reach the node ended, and returns the trial it led to. proves says whether the connection
// shows that the node is there: a datagram needs no answer. asked says whether it leads to the resolver.
func (f *nodeFailover) dialed(ctx context.Context, a attempt, asked, proves bool, err error) *nodeTrial {
	switch {
	case err == nil:
		if proves && a.wary {
			f.worked(a, false)
		}
		return nil
	case errors.Is(ctx.Err(), context.Canceled), ctx.Err() != nil && time.Since(a.began) < failoverSlow:
		return nil // the application, or whoever asked for it, did not want to wait
	}
	return f.failed(a, asked, true, true)
}

// errReplaced ends an attempt whose node was replaced before it was over.
var errReplaced = errors.New("another node has taken over")

// carry has do use the node in use. If another node takes over meanwhile, do is called again for that one, so that the
// request does not fail. do must give up when its context ends.
func carry[T any](ctx context.Context, f *nodeFailover, asked, proves bool, do func(context.Context, int) (T, error), drop func(T)) (conn T, a attempt, err error) {
	for {
		a = f.begin()
		if a.wary {
			conn, err = hurry(ctx, f, a, asked, do, drop)
		} else {
			conn, err = do(ctx, a.node)
		}
		if trial := f.dialed(ctx, a, asked, proves, err); err == nil || !f.replaced(ctx, a, trial) {
			return conn, a, err
		}
	}
}

// hurry is do for a node that is suspected: it need not fail by itself for the trial to begin, and ends if the trial finds
// a better one.
func hurry[T any](ctx context.Context, f *nodeFailover, a attempt, asked bool, do func(context.Context, int) (T, error), drop func(T)) (conn T, err error) {
	type result struct {
		conn T
		err  error
	}
	results := make(chan result, 1)
	// The connection may depend on this context for as long as it lives, and the request's may live for as long as the core
	// does: it must not go on holding this one.
	doing, stop := context.WithCancel(context.WithoutCancel(ctx))
	if deadline, ok := ctx.Deadline(); ok {
		doing, stop = context.WithDeadline(doing, deadline)
	}
	release := context.AfterFunc(ctx, stop)
	defer func() {
		if release(); err != nil {
			stop()
		}
	}()
	go func() {
		conn, err := do(doing, a.node)
		results <- result{conn, err}
	}()
	slow := time.NewTimer(failoverSlow)
	defer slow.Stop()
	trial := a.trial
	for err == nil {
		var outcome chan struct{}
		if trial != nil {
			outcome = trial.done
		}
		select {
		case r := <-results:
			return r.conn, r.err
		case <-slow.C:
			trial = f.failed(a, asked, true, false)
		case <-outcome:
			if trial.changed {
				err = errReplaced
			}
			trial = nil
		case <-ctx.Done():
			err = ctx.Err()
		}
	}
	go func() {
		if late := <-results; late.err == nil {
			drop(late.conn)
		}
	}()
	return conn, err
}

// replaced waits for the outcome of a trial, for as long as a request can wait, and tells whether another node has taken
// over since the attempt began.
func (f *nodeFailover) replaced(ctx context.Context, a attempt, trial *nodeTrial) bool {
	if trial != nil {
		patience := time.NewTimer(failoverPatience)
		defer patience.Stop()
		select {
		case <-trial.done:
		case <-patience.C:
		case <-ctx.Done():
		}
	}
	f.memory.mu.Lock()
	defer f.memory.mu.Unlock()
	return f.memory.node != a.node && ctx.Err() == nil
}

// resolverLine is a connection to the resolver through the node in use. What comes back on it tells whether the node carries
// anything at all.
type resolverLine struct {
	net.Conn
	failover *nodeFailover
	attempt  attempt
	ended    error // what a reader hears when the connection is given up here: whoever asked asks again
	gaveUp   atomic.Bool
	open     context.Context
	shut     context.CancelFunc

	mu      sync.Mutex
	waiting time.Time // since when an answer is due
	wrote   bool
	heard   int // answers so far, those of the handshake included
	over    bool
	again   bool        // what was asked here is asked again at once
	slow    *time.Timer // runs only while a suspected node owes an answer
}

// resolver watches a connection to the resolver that the node has just taken.
func (f *nodeFailover) resolver(conn net.Conn, a attempt, ended error) net.Conn {
	line := &resolverLine{Conn: conn, failover: f, attempt: a, ended: ended}
	line.open, line.shut = context.WithCancel(f.ctx)
	m := f.memory
	m.mu.Lock()
	current := a.node == m.node
	if current {
		f.resolvers[line] = struct{}{}
	}
	m.mu.Unlock()
	if !current { // another node has taken over since
		line.giveUp()
	}
	return line
}

// leastQuestion: no TLS record with a question to the resolver is as short as that. A goodbye is, and nobody answers it. The
// resolver may well hang up upon it before the rest of the closing is done here.
const leastQuestion = 32

func (c *resolverLine) Write(p []byte) (int, error) {
	c.mu.Lock()
	c.wrote = true
	if c.waiting.IsZero() && !c.over && len(p) >= leastQuestion {
		c.waiting = time.Now()
		if c.heard > 1 { // a shared connection may be hours old: what counts is the question
			c.attempt.began = c.waiting
		}
		m := c.failover.memory
		m.mu.Lock()
		if c.failover.suspects() {
			c.slow = time.AfterFunc(failoverSlow, c.overdue)
		}
		m.mu.Unlock()
	}
	c.mu.Unlock()
	return c.Conn.Write(p)
}

func (c *resolverLine) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	if n > 0 {
		c.answered(p[0])
	}
	if err != nil && !c.gaveUp.Load() {
		if trial := c.finish(errors.Is(err, c.ended), !errors.Is(err, os.ErrDeadlineExceeded)); trial != nil {
			// The question waits for the outcome. If another node takes over, it is asked again there.
			select {
			case <-trial.done:
				if trial.changed {
					c.gaveUp.Store(true)
				}
			case <-c.open.Done():
			}
		}
	}
	if err != nil && c.gaveUp.Load() {
		err = c.ended
	}
	return n, err
}

// answered: something came. The first answer has to be TLS: a node that does not know its user may pass the connection on to
// a website, which answers as well. The second is an answer to somebody who has seen the resolver's certificate.
func (c *resolverLine) answered(first byte) {
	const alert, handshake = 0x15, 0x16
	c.mu.Lock()
	defer c.mu.Unlock()
	if c.waiting.IsZero() || c.heard == 0 && first != alert && first != handshake {
		return
	}
	c.waiting = time.Time{}
	if c.slow != nil {
		c.slow.Stop()
	}
	if c.heard++; c.heard > 1 {
		c.failover.worked(c.attempt, true)
	}
}

// overdue: the node is suspected, and an answer through it does not come. The trial begins now, so that there is time left
// to ask this question again. It does not matter that the question has been asked again on another connection since: had it
// been answered there, the node would no longer be suspected.
func (c *resolverLine) overdue() {
	c.mu.Lock()
	due, a := !c.waiting.IsZero() && (!c.over || c.again), c.attempt
	c.mu.Unlock()
	if due {
		c.failover.failed(a, true, false, false)
	}
}

// finish: the connection has ended. excused says that it was the node's doing to begin anew, and it will be asked again.
// If that counts against the node, the trial that will decide about it is returned, if there is one.
func (c *resolverLine) finish(excused, byOther bool) *nodeTrial {
	c.mu.Lock()
	over := c.over
	if !over {
		c.over, c.again = true, excused
	}
	due := !c.waiting.IsZero() && (byOther || time.Since(c.waiting) >= failoverUnheard)
	unheard, a := c.wrote && c.heard < 2, c.attempt
	if c.slow != nil && !c.again {
		c.slow.Stop()
	}
	c.mu.Unlock()
	if over {
		return nil
	}
	m := c.failover.memory
	m.mu.Lock()
	delete(c.failover.resolvers, c)
	m.mu.Unlock()
	if (due || unheard) && !excused {
		return c.failover.failed(a, true, false, true)
	}
	return nil
}

func (c *resolverLine) giveUp() {
	c.gaveUp.Store(true)
	c.finish(true, false)
	c.shut()
	_ = c.Conn.Close()
}

func (c *resolverLine) Close() error {
	c.finish(false, false)
	c.shut()
	return c.Conn.Close()
}

// Abort is the node's, for a network that is gone.
func (c *resolverLine) Abort() error {
	c.finish(false, false)
	c.shut()
	if a, ok := c.Conn.(interface{ Abort() error }); ok {
		return a.Abort()
	}
	return c.Conn.Close()
}

// checkResolver brings about a TLS handshake with the resolver on a connection through a node, and asks nothing.
func checkResolver(ctx context.Context, conn net.Conn, name string, roots *x509.CertPool) error {
	defer conn.Close()
	return tls.Client(conn, &tls.Config{ServerName: name, RootCAs: roots, MinVersion: tls.VersionTLS12}).HandshakeContext(ctx)
}
