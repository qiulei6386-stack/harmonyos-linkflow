package nodedial

import (
	"context"
	"errors"
	"io"
	"net"
	"net/netip"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"
)

var resolver = netip.MustParseAddrPort("192.0.2.53:53")

// host is a synthetic network: one resolver and the addresses that accept connections. Nothing leaves memory.
type host struct {
	mu      sync.Mutex
	answer  []string // A records; nil answers nothing at all
	ttl     uint32
	rcode   byte
	up      map[string]bool
	hang    map[string]bool
	dials   []string
	lookups int
	gate    chan struct{} // holds the resolver's reply
}

func (h *host) dial(ctx context.Context, network, address string) (net.Conn, error) {
	if _, err := netip.ParseAddrPort(address); err != nil {
		panic("a name reached the protected dial: " + address)
	}
	h.mu.Lock()
	defer h.mu.Unlock()
	client, server := net.Pipe()
	if address == resolver.String() {
		h.lookups++
		answer, ttl, rcode, gate := h.answer, h.ttl, h.rcode, h.gate
		go func() {
			defer server.Close()
			q := make([]byte, 1500)
			n, err := server.Read(q)
			if err != nil || answer == nil {
				_, _ = io.Copy(io.Discard, server)
				return
			}
			if gate != nil {
				<-gate
			}
			r := append([]byte(nil), q[:n]...)
			r[2] |= 0x80
			r[3] = 0x80 | rcode
			r[7] = byte(len(answer))
			for _, a := range answer {
				ip := netip.MustParseAddr(a).As4()
				r = append(r, 0xc0, 12, 0, 1, 0, 1, byte(ttl>>24), byte(ttl>>16), byte(ttl>>8), byte(ttl), 0, 4)
				r = append(r, ip[:]...)
			}
			_, _ = server.Write(r)
		}()
		return client, nil
	}
	h.dials = append(h.dials, network+" "+address)
	if h.hang[address] {
		h.mu.Unlock()
		<-ctx.Done()
		h.mu.Lock()
		return nil, ctx.Err()
	}
	if !h.up[address] {
		return nil, errors.New("connection refused by 203.0.113.9 for node.example.test")
	}
	return client, nil
}

func (h *host) set(f func()) { h.mu.Lock(); f(); h.mu.Unlock() }

func (h *host) took() (dials []string, lookups int) {
	h.mu.Lock()
	defer h.mu.Unlock()
	dials, lookups = h.dials, h.lookups
	h.dials, h.lookups = nil, 0
	return
}

func newDialer(t *testing.T, h *host) *Dialer {
	t.Helper()
	d, err := New(resolver, h.dial)
	if err != nil {
		t.Fatal(err)
	}
	return d
}

func connect(t *testing.T, d *Dialer) error {
	t.Helper()
	ctx, cancel := context.WithTimeout(context.Background(), 3*time.Second)
	defer cancel()
	c, err := d.DialContext(ctx, "tcp", "Node.Example.test:443")
	if err == nil {
		c.Close()
	}
	return err
}

func TestNodeNameIsResolvedOnceAndRemembered(t *testing.T) {
	h := &host{answer: []string{"198.51.100.1"}, ttl: 300, up: map[string]bool{"198.51.100.1:443": true}}
	d := newDialer(t, h)
	for range 5 {
		if err := connect(t, d); err != nil {
			t.Fatal(err)
		}
	}
	if dials, lookups := h.took(); lookups != 1 || len(dials) != 5 || dials[0] != "tcp 198.51.100.1:443" {
		t.Fatalf("lookups=%d dials=%v", lookups, dials)
	}
	// A new network asks again, once, and a literal address never asks.
	d.Reset()
	for range 3 {
		if err := connect(t, d); err != nil {
			t.Fatal(err)
		}
	}
	h.set(func() { h.up["203.0.113.7:8443"] = true })
	if c, err := d.DialContext(context.Background(), "udp", "203.0.113.7:8443"); err != nil {
		t.Fatal(err)
	} else {
		c.Close()
	}
	if dials, lookups := h.took(); lookups != 1 || dials[3] != "udp 203.0.113.7:8443" {
		t.Fatalf("after a reset: lookups=%d dials=%v", lookups, dials)
	}
}

func TestNodeWithSeveralAddresses(t *testing.T) {
	h := &host{answer: []string{"198.51.100.1", "198.51.100.2", "198.51.100.1", "198.51.100.3"}, ttl: 300, up: map[string]bool{"198.51.100.2:443": true}}
	d := newDialer(t, h)
	for range 2 {
		if err := connect(t, d); err != nil {
			t.Fatal(err)
		}
	}
	dials, _ := h.took()
	if want := []string{"tcp 198.51.100.1:443", "tcp 198.51.100.2:443", "tcp 198.51.100.2:443"}; !slices.Equal(dials, want) {
		t.Fatalf("dials %v, want the working address first the second time", dials)
	}
	// An address that never answers leaves time for the next one.
	h.set(func() { h.hang = map[string]bool{"198.51.100.2:443": true}; h.up["198.51.100.1:443"] = true })
	start := time.Now()
	ctx, cancel := context.WithTimeout(context.Background(), 7*time.Second)
	defer cancel()
	c, err := d.DialContext(ctx, "tcp", "node.example.test:443")
	if err != nil {
		t.Fatal(err)
	}
	c.Close()
	if took := time.Since(start); took > 4*time.Second {
		t.Fatalf("one silent address held the connection for %v", took)
	}
}

// The provider moves the node while the old answer is still valid.
func TestMovedNodeIsFoundBeforeTheAnswerExpires(t *testing.T) {
	h := &host{answer: []string{"198.51.100.1"}, ttl: 3600, up: map[string]bool{"198.51.100.1:443": true}}
	d := newDialer(t, h)
	if err := connect(t, d); err != nil {
		t.Fatal(err)
	}
	h.set(func() { h.answer = []string{"198.51.100.9"}; h.up = map[string]bool{"198.51.100.9:443": true} })
	if err := connect(t, d); err != nil {
		t.Fatal(err)
	}
	if _, lookups := h.took(); lookups != 2 {
		t.Fatalf("lookups=%d", lookups)
	}
	// A node that is simply down costs one extra lookup and no second round to the same address.
	h.set(func() { h.up = nil })
	if err := connect(t, d); !errors.Is(err, ErrDial) {
		t.Fatal(err)
	}
	if dials, lookups := h.took(); len(dials) != 1 || lookups != 1 {
		t.Fatalf("dials=%v lookups=%d", dials, lookups)
	}
}

func TestSilentResolverFallsBackToTheLastAddress(t *testing.T) {
	h := &host{answer: []string{"198.51.100.1"}, ttl: 60, up: map[string]bool{"198.51.100.1:443": true}}
	d := newDialer(t, h)
	if err := connect(t, d); err != nil {
		t.Fatal(err)
	}
	h.set(func() { h.rcode = 2 }) // SERVFAIL
	d.Reset()
	if err := connect(t, d); err != nil {
		t.Fatalf("a failing resolver cut off a node that still works: %v", err)
	}
	// The same when it says nothing at all, without spending the whole connection on waiting.
	h.set(func() { h.rcode, h.answer = 0, nil })
	d.Reset()
	start := time.Now()
	if err := connect(t, d); err != nil || time.Since(start) > 2500*time.Millisecond {
		t.Fatalf("a silent resolver: %v after %v", err, time.Since(start))
	}
	// Without an earlier answer there is nothing to fall back to, and no other way to ask.
	h.set(func() { h.rcode, h.answer = 2, []string{"198.51.100.1"} })
	other := newDialer(t, h)
	if err := connect(t, other); !errors.Is(err, ErrLookup) {
		t.Fatal(err)
	}
	if dials, _ := h.took(); len(dials) != 3 {
		t.Fatalf("dials %v", dials)
	}
}

func TestConcurrentConnectionsShareOneLookup(t *testing.T) {
	h := &host{answer: []string{"198.51.100.1"}, ttl: 300, up: map[string]bool{"198.51.100.1:443": true}, gate: make(chan struct{})}
	d := newDialer(t, h)
	quit, cancel := context.WithCancel(context.Background())
	first := make(chan error, 1)
	go func() {
		_, err := d.DialContext(quit, "tcp", "node.example.test:443")
		first <- err
	}()
	for {
		h.mu.Lock()
		asked := h.lookups
		h.mu.Unlock()
		if asked == 1 {
			break
		}
		time.Sleep(time.Millisecond)
	}
	rest := make(chan error, 20)
	for range 20 {
		go func() { rest <- connect(t, d) }()
	}
	time.Sleep(20 * time.Millisecond)
	cancel() // the one that began the lookup gives up
	if err := <-first; !errors.Is(err, context.Canceled) {
		t.Fatal(err)
	}
	close(h.gate)
	for range 20 {
		if err := <-rest; err != nil {
			t.Fatal(err)
		}
	}
	if _, lookups := h.took(); lookups != 1 {
		t.Fatalf("lookups=%d", lookups)
	}
}

// An answer from before a network change must not become the new network's.
func TestLateAnswerOfAnEarlierNetwork(t *testing.T) {
	gate := make(chan struct{})
	h := &host{answer: []string{"198.51.100.1"}, ttl: 300, gate: gate, up: map[string]bool{"198.51.100.1:443": true, "198.51.100.2:443": true}}
	d := newDialer(t, h)
	old := make(chan error, 1)
	go func() { old <- connect(t, d) }()
	for {
		h.mu.Lock()
		asked := h.lookups
		h.mu.Unlock()
		if asked == 1 {
			break
		}
		time.Sleep(time.Millisecond)
	}
	d.Reset()
	h.set(func() { h.answer, h.gate = []string{"198.51.100.2"}, nil })
	if err := connect(t, d); err != nil {
		t.Fatal(err)
	}
	close(gate)
	<-old
	h.took()
	if err := connect(t, d); err != nil {
		t.Fatal(err)
	}
	if dials, lookups := h.took(); lookups != 0 || dials[0] != "tcp 198.51.100.2:443" {
		t.Fatalf("lookups=%d dials=%v", lookups, dials)
	}
}

func TestUnusableAnswersAndNames(t *testing.T) {
	for _, bad := range []string{"127.0.0.1", "0.0.0.0", "10.0.0.8", "192.168.1.1", "169.254.1.1", "224.0.0.1"} {
		h := &host{answer: []string{bad}, ttl: 300, up: map[string]bool{bad + ":443": true}}
		if err := connect(t, newDialer(t, h)); !errors.Is(err, ErrLookup) {
			t.Errorf("%s: %v", bad, err)
		}
		if dials, _ := h.took(); len(dials) != 0 {
			t.Errorf("a hijacked answer was dialed: %v", dials)
		}
	}
	h := &host{}
	d := newDialer(t, h)
	for _, target := range []string{"localhost:443", "node:443", "1.2.3:443", "node.example.123:443", "no de.test:443", "-a.test:443",
		"a..test:443", "node.example.test:0", "node.example.test", strings.Repeat("a", 64) + ".test:443", "例え.test:443"} {
		if _, err := d.DialContext(context.Background(), "tcp", target); !errors.Is(err, ErrTarget) {
			t.Errorf("%q: %v", target, err)
		}
	}
	if _, lookups := h.took(); lookups != 0 {
		t.Fatal("an invalid name was looked up")
	}
	for _, r := range []string{"0.0.0.0:53", "224.0.0.1:53", "192.0.2.53:0"} {
		if _, err := New(netip.MustParseAddrPort(r), h.dial); !errors.Is(err, ErrConfig) {
			t.Errorf("resolver %s accepted", r)
		}
	}
}

// Errors carry neither the node's name nor its address, whatever the dial function said.
func TestErrorsNameNoNode(t *testing.T) {
	h := &host{answer: []string{"198.51.100.1"}, ttl: 300}
	if err := connect(t, newDialer(t, h)); err == nil || strings.Contains(err.Error(), "node.") || strings.Contains(err.Error(), "203.0") {
		t.Fatalf("%v", err)
	}
}

// A UDP socket opens whether or not anyone is there, so a protocol over UDP reports what it found.
func TestFailedAddressIsAskedAgainAndTriedLast(t *testing.T) {
	const a, b, c = "203.0.113.1:443", "203.0.113.2:443", "203.0.113.3:443"
	h := &host{answer: []string{"203.0.113.1", "203.0.113.2"}, ttl: 3600, up: map[string]bool{a: true, b: true, c: true}}
	d := newDialer(t, h)
	next := func(want string, lookups int) {
		t.Helper()
		if err := connect(t, d); err != nil {
			t.Fatal(err)
		}
		if dials, n := h.took(); len(dials) != 1 || !strings.HasSuffix(dials[0], " "+want) || n != lookups {
			t.Fatalf("dialed %v with %d lookups, want %s with %d", dials, n, want, lookups)
		}
	}
	fail := func(address string) { d.Failed("Node.Example.test", netip.MustParseAddrPort(address).Addr()) }
	next(a, 1)
	next(a, 0)
	fail(a) // the same answer again: the other address goes first, for as long as the answer lives
	next(b, 1)
	next(b, 0)
	fail(b) // now both have failed, and neither is worse
	next(a, 1)
	h.set(func() { h.answer = []string{"203.0.113.3"} })
	fail(a) // the node has moved
	next(c, 1)
	fail(c) // its only address stays in use
	next(c, 1)
	fail(a) // no longer an address of the node: nothing to do
	d.Failed("other.example.test", netip.MustParseAddr("203.0.113.1"))
	next(c, 0)
	fail(c)
	d.Reset() // another network starts without grudges
	next(c, 1)
}
