// Package nodedial dials proxy nodes that are configured by name. It resolves the name on demand through one
// literal resolver, over the same protected dial function the node connection itself uses, so the lookup never
// enters the tunnel and never reaches the system resolver. It starts nothing in the background.
package nodedial

import (
	"context"
	"crypto/rand"
	"errors"
	"net"
	"net/netip"
	"strconv"
	"strings"
	"sync"
	"time"

	"linkflow.local/mini-box/directdns"
	"linkflow.local/mini-box/dnswire"
)

// DialFunc must honor ctx, protect its socket and take literal addresses only.
type DialFunc = func(ctx context.Context, network, address string) (net.Conn, error)

var (
	ErrConfig = errors.New("nodedial: invalid resolver or dial function")
	ErrTarget = errors.New("nodedial: invalid node address")
	ErrLookup = errors.New("nodedial: node name did not resolve")
	ErrDial   = errors.New("nodedial: node unreachable")
)

const (
	// A lookup may not spend the whole time a node connection has.
	lookupTimeout = 5 * time.Second
	// How long a silent resolver is waited for when the last good address is still known.
	patience = 1500 * time.Millisecond
	// Shorter lifetimes would repeat the lookup for almost every connection.
	minLifetime  = time.Minute
	maxLifetime  = time.Hour
	maxAddresses = 4
	// The least time one address gets when others are left to try.
	minAttempt = 2 * time.Second
	maxNames   = 16
)

// Dialer is safe for concurrent use. The zero value is not usable; call New.
type Dialer struct {
	resolver netip.AddrPort
	network  *directdns.Resolvers
	dial     DialFunc

	mu      sync.Mutex
	epoch   uint64 // advances on Reset
	names   map[string]*record
	pending map[string]*lookup
}

// record is the last good answer for a name. After its lifetime, or a Reset, it is only a fallback for when
// the name cannot be resolved: the node's own handshake still decides whether the address is the node.
// Published records are immutable. The first address can be reused in host:port
// form only for the port on which the previous connection succeeded.
type record struct {
	first   string
	port    uint16
	addrs   []netip.Addr
	expires time.Time
	epoch   uint64
	failed  []netip.Addr // reported by Failed; kept at the end of addrs until every address has failed
}

type lookup struct {
	done   chan struct{}
	answer *record
}

func New(resolver netip.AddrPort, dial DialFunc) (*Dialer, error) {
	if !resolver.IsValid() || resolver.Port() == 0 || resolver.Addr().Zone() != "" || !resolver.Addr().IsGlobalUnicast() || dial == nil {
		return nil, ErrConfig
	}
	return &Dialer{resolver: resolver, dial: dial, names: map[string]*record{}, pending: map[string]*lookup{}}, nil
}

// Help has the network's own resolvers asked too when the resolver does not answer. Call it before the first use.
func (d *Dialer) Help(network *directdns.Resolvers) { d.network = network }

// Reset makes every name resolve again before its next use: the network, or its DNS, has changed.
func (d *Dialer) Reset() {
	d.mu.Lock()
	d.epoch++
	d.mu.Unlock()
}

// DialContext connects to a literal address directly, and to a name through its resolved addresses in order.
// If every remembered address fails, the name is resolved once more and only addresses not tried yet are used,
// so a node that moved is found without waiting for the old answer to expire.
func (d *Dialer) DialContext(ctx context.Context, network, address string) (net.Conn, error) {
	host, rawPort, err := net.SplitHostPort(address)
	if err != nil {
		return nil, ErrTarget
	}
	port, err := strconv.ParseUint(rawPort, 10, 16)
	if err != nil || port == 0 {
		return nil, ErrTarget
	}
	// A name starting with a letter is common. Avoid allocating a parse
	// error for it, but still recognize IPv6 literals starting with a-f.
	if len(host) > 0 && (host[0] >= '0' && host[0] <= '9' || address[0] == '[') {
		if _, err := netip.ParseAddr(host); err == nil {
			return d.dial(ctx, network, address)
		}
	}
	host = strings.ToLower(host)
	if !ValidName(host) {
		return nil, ErrTarget
	}
	answer, remembered, err := d.resolve(ctx, host, false)
	if err != nil {
		return nil, err
	}
	conn, err := d.try(ctx, network, answer, uint16(port), host)
	if err == nil || !remembered || ctx.Err() != nil {
		return conn, err
	}
	fresh, _, lookupErr := d.resolve(ctx, host, true)
	if lookupErr != nil {
		return nil, err
	}
	var untried []netip.Addr
	for _, a := range fresh.addrs {
		if !contains(answer.addrs, a) {
			untried = append(untried, a)
		}
	}
	if len(untried) == 0 {
		return nil, err
	}
	return d.try(ctx, network, &record{addrs: untried}, uint16(port), host)
}

// try gives each address a share of the time left, so one that never answers cannot use it all.
func (d *Dialer) try(ctx context.Context, network string, r *record, port uint16, host string) (net.Conn, error) {
	addrs := r.addrs
	for i, a := range addrs {
		attempt, cancel := ctx, context.CancelFunc(func() {})
		if deadline, ok := ctx.Deadline(); ok && i < len(addrs)-1 {
			share := max(time.Until(deadline)/time.Duration(len(addrs)-i), minAttempt)
			attempt, cancel = context.WithTimeout(ctx, share)
		}
		address := r.first
		if i != 0 || port != r.port || address == "" {
			address = netip.AddrPortFrom(a, port).String()
		}
		conn, err := d.dial(attempt, network, address)
		cancel()
		if err == nil && conn != nil {
			d.prefer(host, a, port, address)
			return conn, nil
		}
		if conn != nil {
			conn.Close()
		}
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
	}
	return nil, ErrDial
}

// prefer puts the address that worked first for the next connection.
func (d *Dialer) prefer(host string, a netip.Addr, port uint16, address string) {
	d.mu.Lock()
	defer d.mu.Unlock()
	r := d.names[host]
	if r == nil || (r.first != "" && r.addrs[0] == a) || !contains(r.addrs, a) {
		return
	}
	next := *r
	next.first, next.port = address, port
	if r.addrs[0] != a {
		order := make([]netip.Addr, 0, len(r.addrs))
		order = append(order, a)
		for _, other := range r.addrs {
			if other != a {
				order = append(order, other)
			}
		}
		next.addrs = order
	}
	d.names[host] = &next
}

// Failed reports that the node did not answer at a, an address DialContext used. Opening a UDP socket always
// succeeds, so only the protocol above it can tell. The name resolves again before its next use, and an address
// that failed is tried last, until all have failed and none is worse than another.
func (d *Dialer) Failed(host string, a netip.Addr) {
	host = strings.ToLower(host)
	d.mu.Lock()
	defer d.mu.Unlock()
	r := d.names[host]
	if r == nil || !contains(r.addrs, a) {
		return
	}
	next := &record{addrs: r.addrs, epoch: r.epoch, failed: r.failed} // no lifetime left
	if !contains(r.failed, a) {
		next.failed = append(append([]netip.Addr(nil), r.failed...), a)
	}
	next.demote()
	d.names[host] = next
}

// demote moves the failed addresses to the end, or forgets the failures once they cover every address.
func (r *record) demote() {
	var good, bad []netip.Addr
	for _, a := range r.addrs {
		if contains(r.failed, a) {
			bad = append(bad, a)
		} else {
			good = append(good, a)
		}
	}
	if len(good) == 0 {
		r.failed = nil
		if len(bad) > 1 { // the one that failed last goes behind the others
			r.addrs = append(append([]netip.Addr(nil), bad[1:]...), bad[0])
		}
		return
	}
	r.addrs, r.failed = append(good, bad...), bad
}

// resolve returns addresses for host, and whether they were remembered rather than asked for now. Concurrent
// callers share one lookup, and one of them leaving does not end it for the others.
func (d *Dialer) resolve(ctx context.Context, host string, again bool) (*record, bool, error) {
	if err := ctx.Err(); err != nil {
		return nil, false, err
	}
	d.mu.Lock()
	if r := d.names[host]; r != nil && !again && r.epoch == d.epoch && time.Now().Before(r.expires) {
		d.mu.Unlock()
		return r, true, nil
	}
	// A lookup begun before a Reset ran on the old network and is not joined after it.
	key := host + "|" + strconv.FormatUint(d.epoch, 10)
	l := d.pending[key]
	if l == nil {
		l = &lookup{done: make(chan struct{})}
		d.pending[key] = l
		epoch := d.epoch
		shared, cancel := context.WithTimeout(context.WithoutCancel(ctx), lookupTimeout)
		go func() {
			defer cancel()
			addrs, life := d.ask(shared, host)
			d.mu.Lock()
			delete(d.pending, key)
			if len(addrs) != 0 {
				r := &record{addrs: addrs, expires: time.Now().Add(life), epoch: epoch}
				d.remember(host, r)
				l.answer = r
			}
			d.mu.Unlock()
			close(l.done)
		}()
	}
	known := d.names[host] != nil && !again
	d.mu.Unlock()
	var giveUp <-chan time.Time
	if known {
		timer := time.NewTimer(patience)
		defer timer.Stop()
		giveUp = timer.C
	}
	select {
	case <-ctx.Done():
		return nil, false, ctx.Err()
	case <-l.done:
	case <-giveUp:
		// The lookup goes on for whoever comes next.
		d.mu.Lock()
		defer d.mu.Unlock()
		if r := d.names[host]; r != nil {
			return r, false, nil
		}
		return nil, false, ErrLookup // evicted while waiting
	}
	if l.answer != nil {
		return l.answer, false, nil
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	if r := d.names[host]; r != nil && !again {
		return r, false, nil // the resolver did not answer: use what worked last
	}
	return nil, false, ErrLookup
}

// remember runs with d.mu held. A document names a handful of nodes; the bound only stops misuse.
func (d *Dialer) remember(host string, r *record) {
	if old := d.names[host]; old != nil {
		if old.epoch > r.epoch {
			return // a slow lookup from before a Reset
		}
		if old.epoch == r.epoch && len(old.failed) != 0 {
			r.failed = old.failed
			r.demote()
		}
	}
	if _, known := d.names[host]; !known && len(d.names) >= maxNames {
		for victim := range d.names {
			delete(d.names, victim)
			break
		}
	}
	d.names[host] = r
}

// ask sends one A query. Only public addresses are taken: a hijacked or filtered answer often points at a
// private, loopback or unspecified one, and a node is never there.
func (d *Dialer) ask(ctx context.Context, host string) ([]netip.Addr, time.Duration) {
	q := directdns.Wire(query(host), d.resolver, func(ctx context.Context, network string, resolver netip.AddrPort) (net.Conn, error) {
		return d.dial(ctx, network, resolver.String())
	})
	q.Node = true
	reply, err := directdns.Ask(ctx, d.network, q)
	if err != nil || reply[3]&0x0f != 0 {
		return nil, 0
	}
	var addrs []netip.Addr
	life := maxLifetime
	dnswire.EachAddress(reply, func(a netip.Addr, ttl uint32) {
		if !a.Is4() || !a.IsGlobalUnicast() || a.IsPrivate() || len(addrs) >= maxAddresses || contains(addrs, a) {
			return
		}
		addrs = append(addrs, a)
		life = min(life, time.Duration(ttl)*time.Second)
	})
	return addrs, max(life, minLifetime)
}

func query(host string) []byte {
	q := make([]byte, 12, 18+len(host))
	_, _ = rand.Read(q[:2])
	q[2], q[5] = 1, 1 // recursion desired, one question
	for label := range strings.SplitSeq(host, ".") {
		q = append(q, byte(len(label)))
		q = append(q, label...)
	}
	return append(q, 0, 0, 1, 0, 1)
}

func contains(list []netip.Addr, a netip.Addr) bool {
	for _, other := range list {
		if other == a {
			return true
		}
	}
	return false
}

// ValidName accepts a lower- or upper-case ASCII host name of at least two labels whose last label is not a
// number, so that nothing which looks like an address is ever looked up.
func ValidName(s string) bool {
	if len(s) == 0 || len(s) > 253 {
		return false
	}
	multiple := false
	for {
		label, rest, more := strings.Cut(s, ".")
		if len(label) == 0 || len(label) > 63 || label[0] == '-' || label[len(label)-1] == '-' {
			return false
		}
		numeric := true
		for j := 0; j < len(label); j++ {
			switch c := label[j]; {
			case c >= '0' && c <= '9':
			case c >= 'a' && c <= 'z', c >= 'A' && c <= 'Z', c == '-':
				numeric = false
			default:
				return false
			}
		}
		if !more {
			return multiple && !numeric
		}
		multiple, s = true, rest
	}
}
