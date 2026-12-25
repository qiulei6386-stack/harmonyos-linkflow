//go:build go1.25

package minibox

import (
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"strings"
	"sync"
	"testing"
	"testing/synctest"
	"time"

	"linkflow.local/mini-box/policy"
)

// Lookups through a node share one connection, on a virtual clock: a connection to the resolver takes 300 ms to set
// up and an answer 100 ms. Synthetic names and addresses, in-memory pipes.
const (
	shareSetup  = 300 * time.Millisecond
	shareAnswer = 100 * time.Millisecond
)

type shareNode struct {
	mu      sync.Mutex
	dials   map[string]int // by exit
	open    int
	asked   int
	once    bool // the resolver closes a connection after its first answer
	most    int  // or after this many, whatever is on its way
	dead    bool // connections stay open and nothing comes back any more
	far     []net.Conn
	refuses bool
	silent  bool // takes no connection, and does not say so
}

func (n *shareNode) dial(exit string) DialFunc {
	return func(ctx context.Context, network, _ string) (net.Conn, error) {
		if network != "tcp" {
			return nil, errors.New("a proxied lookup left as UDP")
		}
		select {
		case <-time.After(shareSetup):
		case <-ctx.Done():
			return nil, ctx.Err()
		}
		n.mu.Lock()
		defer n.mu.Unlock()
		n.dials[exit]++
		if n.refuses {
			return nil, errors.New("node down")
		}
		if n.silent {
			n.mu.Unlock()
			<-ctx.Done()
			n.mu.Lock()
			return nil, ctx.Err()
		}
		near, far := net.Pipe()
		n.open++
		n.far = append(n.far, far)
		go n.serve(far)
		return near, nil
	}
}

func (n *shareNode) serve(c net.Conn) {
	defer func() {
		_ = c.Close()
		n.mu.Lock()
		n.open--
		n.mu.Unlock()
	}()
	var writing sync.Mutex
	answered := 0
	for {
		var size [2]byte
		if _, err := io.ReadFull(c, size[:]); err != nil {
			return
		}
		q := make([]byte, binary.BigEndian.Uint16(size[:]))
		if _, err := io.ReadFull(c, q); err != nil {
			return
		}
		n.mu.Lock()
		n.asked++
		dead, once := n.dead, n.once
		n.mu.Unlock()
		if dead {
			continue
		}
		answer := func() {
			time.Sleep(shareAnswer)
			a := append([]byte(nil), q...)
			a[2], a[3], a[7] = a[2]|0x80, 0x80, 1
			a = append(a, 0xc0, 12, 0, 1, 0, 1, 0, 0, 1, 0x2c, 0, 4, 203, 0, 113, 9)
			writing.Lock()
			defer writing.Unlock()
			_, _ = c.Write(append(binary.BigEndian.AppendUint16(nil, uint16(len(a))), a...))
			if answered++; answered == n.most {
				_ = c.Close()
			}
		}
		if once {
			answer()
			return
		}
		go answer()
	}
}

func (n *shareNode) took() (dials, open, asked int) {
	n.mu.Lock()
	defer n.mu.Unlock()
	for _, d := range n.dials {
		dials += d
	}
	return dials, n.open, n.asked
}

func shareQuery(name string) []byte {
	m := []byte{0x12, 0x34, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0}
	for _, label := range strings.Split(name, ".") {
		m = append(append(m, byte(len(label))), label...)
	}
	return append(m, 0, 0, 1, 0, 1)
}

func shareEngine(t *testing.T, n *shareNode) *Engine {
	t.Helper()
	n.dials = map[string]int{}
	e, err := Open(Config{Default: policy.Proxy, ProxyDNS: netip.MustParseAddrPort("192.0.2.53:53"),
		Rules: []policy.Rule{{Action: policy.Proxy, Outbound: "proxy-x1", Suffixes: []string{"other.test"}}}},
		Outbounds{Proxy: n.dial(""), Extra: map[string]DialFunc{"proxy-x1": n.dial("proxy-x1")}})
	if err != nil {
		t.Fatal(err)
	}
	return e
}

func shareLookup(t *testing.T, e *Engine, name string) time.Duration {
	t.Helper()
	start := time.Now()
	reply, err := e.ExchangeDNS(t.Context(), shareQuery(name))
	if err != nil || binary.BigEndian.Uint16(reply) != 0x1234 {
		t.Fatalf("%s: %v", name, err)
	}
	return time.Since(start)
}

func sharePage(t *testing.T, e *Engine, page string, names int) time.Duration {
	t.Helper()
	start := time.Now()
	var all sync.WaitGroup
	for i := range names {
		all.Go(func() {
			if _, err := e.ExchangeDNS(t.Context(), shareQuery(fmt.Sprintf("n%d.%s.test", i, page))); err != nil {
				t.Errorf("%s %d: %v", page, i, err)
			}
		})
	}
	all.Wait()
	return time.Since(start)
}

func TestLookupsThroughANodeShareAConnection(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		n := &shareNode{}
		e := shareEngine(t, n)
		if took := sharePage(t, e, "first", 20); took != shareSetup+shareAnswer {
			t.Errorf("a page of 20 names took %v", took)
		}
		time.Sleep(8 * time.Second)
		if took := sharePage(t, e, "second", 20); took != shareAnswer {
			t.Errorf("the next page took %v", took)
		}
		if dials, open, asked := n.took(); dials != 1 || open != 1 || asked != 40 {
			t.Fatalf("%d connections, %d open, %d queries", dials, open, asked)
		}
		if took := shareLookup(t, e, "www.other.test"); took != shareSetup+shareAnswer || n.dials["proxy-x1"] != 1 {
			t.Fatalf("another exit has a connection of its own: %v, %v", took, n.dials)
		}
		sharedNow(t, e, 2)
		// Unused, both end by themselves, and nothing is left running for the night.
		time.Sleep(dnsShareIdle + time.Second)
		if _, open, _ := n.took(); open != 0 || e.Stats().Active != 0 {
			t.Fatalf("%d connections open, %d flows", open, e.Stats().Active)
		}
		sharedNow(t, e, 0)
		time.Sleep(8 * time.Hour)
		if took := shareLookup(t, e, "morning.test"); took != shareSetup+shareAnswer {
			t.Errorf("the first lookup of the morning took %v", took)
		}
		_ = e.Close()
		synctest.Wait()
		if _, open, _ := n.took(); open != 0 {
			t.Fatal("a connection outlived the engine")
		}
	})
}

func TestSharedConnectionThatStopsAnswering(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		n := &shareNode{}
		e := shareEngine(t, n)
		shareLookup(t, e, "one.test")
		// The path dies without a word. Every query that waits on it moves to a new connection.
		n.mu.Lock()
		n.dead = true
		n.mu.Unlock()
		go func() {
			time.Sleep(time.Second)
			n.mu.Lock()
			n.dead = false
			n.mu.Unlock()
		}()
		took := sharePage(t, e, "after", 5)
		if limit := 1500*time.Millisecond + shareSetup + shareAnswer; took != limit {
			t.Errorf("took %v, want %v", took, limit)
		}
		if dials, _, _ := n.took(); dials != 2 {
			t.Errorf("%d connections", dials)
		}
		_ = e.Close()
	})
}

func TestResolverThatAnswersOncePerConnection(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		n := &shareNode{once: true}
		e := shareEngine(t, n)
		for page := range 4 {
			sharePage(t, e, fmt.Sprintf("p%d", page), 6)
		}
		before, _, _ := n.took()
		if took := sharePage(t, e, "learned", 6); took != shareSetup+shareAnswer {
			t.Errorf("once known, 6 lookups took %v", took)
		}
		if dials, _, _ := n.took(); dials-before != 6 {
			t.Errorf("%d connections for 6 lookups", dials-before)
		}
		// Another network, another chance.
		n.mu.Lock()
		n.once = false
		n.mu.Unlock()
		if err := e.UpdateNetwork("new", true); err != nil {
			t.Fatal(err)
		}
		before, _, _ = n.took()
		sharePage(t, e, "fresh", 6)
		if dials, _, _ := n.took(); dials-before != 1 {
			t.Errorf("%d connections on the new network", dials-before)
		}
		_ = e.Close()
	})
}

// Google's public resolver ends a connection after 1,000 answers and Quad9 after 1,001, whatever is still on its way (seen on
// 2026-12-25). It shares all the same. Three such ends were taken for a resolver that answers one lookup on each connection:
// from then on every lookup had its own, and no unlisted site was looked at from home, until the network changed.
func TestResolverThatEndsAConnectionAfterManyAnswers(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		n := &shareNode{most: 25}
		e := shareEngine(t, n)
		for page := range 20 {
			if took := sharePage(t, e, fmt.Sprintf("p%d", page), 20); took > shareAnswer+shareSetup+shareAnswer {
				t.Errorf("page %d took %v", page, took)
			}
		}
		if dials, _, asked := n.took(); dials != 20*20/25 {
			t.Errorf("%d connections for 400 lookups, 25 on each; %d questions", dials, asked)
		}
		_ = e.Close()
	})
}

func TestSharedConnectionBelongsToItsNetwork(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		for name, change := range map[string]func(*Engine){
			"network": func(e *Engine) { _ = e.UpdateNetwork("other", true) },
			"dns":     func(e *Engine) { e.ResetDNS() },
		} {
			n := &shareNode{}
			e := shareEngine(t, n)
			shareLookup(t, e, "one.test")
			change(e)
			synctest.Wait()
			if _, open, _ := n.took(); open != 0 {
				t.Errorf("%s: the old connection is still open", name)
			}
			if took := shareLookup(t, e, "two.test"); took != shareSetup+shareAnswer {
				t.Errorf("%s: %v", name, took)
			}
			// While a connection is being made: its lookups are told, and nothing of it is kept.
			result := make(chan error, 1)
			_ = e.UpdateNetwork("third", true)
			go func() { _, err := e.ExchangeDNS(t.Context(), shareQuery("three.test")); result <- err }()
			time.Sleep(shareSetup / 2)
			change(e)
			if err := <-result; !errors.Is(err, ErrChanged) {
				t.Errorf("%s: %v", name, err)
			}
			shareLookup(t, e, "four.test")
			_ = e.Close()
		}
	})
}

func TestSharedConnectionWhoseNodeIsDown(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		n := &shareNode{refuses: true}
		e := shareEngine(t, n)
		if _, err := e.ExchangeDNS(t.Context(), shareQuery("one.test")); err == nil {
			t.Fatal("answered without a node")
		}
		n.mu.Lock()
		n.refuses = false
		n.mu.Unlock()
		shareLookup(t, e, "one.test")
		// One caller giving up does not take the connection from the others.
		ctx, cancel := context.WithTimeout(t.Context(), shareAnswer/2)
		defer cancel()
		if _, err := e.ExchangeDNS(ctx, shareQuery("two.test")); !errors.Is(err, context.DeadlineExceeded) {
			t.Fatal(err)
		}
		if took := shareLookup(t, e, "three.test"); took != shareAnswer {
			t.Errorf("%v", took)
		}
		_ = e.Close()
	})
}

// A lookup joins the attempt to connect that another one began almost five seconds ago. That attempt's time is up at once,
// and this lookup's is not: it failed all the same, although by then the way to the resolver may be another.
func TestLookupThatJoinsAnAttemptLate(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		n := &shareNode{silent: true}
		e := shareEngine(t, n)
		go func() {
			if _, err := e.ExchangeDNS(t.Context(), shareQuery("first.test")); !errors.Is(err, context.DeadlineExceeded) {
				t.Errorf("the first: %v", err)
			}
		}()
		time.Sleep(dnsShareLimit - time.Second)
		time.AfterFunc(500*time.Millisecond, func() {
			n.mu.Lock()
			n.silent = false
			n.mu.Unlock()
		})
		if took := shareLookup(t, e, "second.test"); took != time.Second+shareSetup+shareAnswer {
			t.Errorf("took %v", took)
		}
		if dials, _, _ := n.took(); dials != 2 {
			t.Errorf("%d connections", dials)
		}
		_ = e.Close()
	})
	// The same when the node takes the connection, and nothing comes back through it.
	synctest.Test(t, func(t *testing.T) {
		dials := 0
		e, err := Open(Config{Default: policy.Proxy, ProxyDNS: netip.MustParseAddrPort("192.0.2.53:853"), ProxyDNSTLS: true},
			Outbounds{Proxy: func(context.Context, string, string) (net.Conn, error) {
				dials++
				near, far := net.Pipe()
				go func() { _, _ = io.Copy(io.Discard, far) }()
				return near, nil
			}})
		if err != nil {
			t.Fatal(err)
		}
		go func() { _, _ = e.ExchangeDNS(t.Context(), shareQuery("first.test")) }()
		time.Sleep(dnsShareLimit - time.Second)
		begin := time.Now()
		_, err = e.ExchangeDNS(t.Context(), shareQuery("second.test"))
		if took := time.Since(begin); !errors.Is(err, context.DeadlineExceeded) || took != dnsShareLimit || dials != 2 {
			t.Errorf("%v after %v and %d connections, want its own five seconds and two", err, took, dials)
		}
		time.Sleep(time.Minute)
		if dials != 2 {
			t.Errorf("%d connections although nobody asks", dials)
		}
		_ = e.Close()
	})
}

type endedConn struct {
	net.Conn
	err error
}

func (c endedConn) Read([]byte) (int, error) { return 0, c.err }

// An outbound may close a connection to the resolver because it found the way to the node dead. That says nothing about
// the resolver, so the lookup is asked again. Any other end during the handshake is an answer, and is not.
func TestLookupWhoseConnectionTheOutboundGaveUp(t *testing.T) {
	for _, tc := range []struct {
		err   error
		dials int
	}{{net.ErrClosed, 3}, {io.EOF, 1}, {errors.New("handshake refused"), 1}} {
		synctest.Test(t, func(t *testing.T) {
			dials, lookups := 0, 0
			e, err := Open(Config{Default: policy.Proxy, ProxyDNS: netip.MustParseAddrPort("192.0.2.53:853"), ProxyDNSTLS: true},
				Outbounds{Proxy: func(ctx context.Context, _, _ string) (net.Conn, error) {
					dials++
					if IsLookup(ctx) {
						lookups++
					}
					near, far := net.Pipe()
					go func() { _, _ = io.Copy(io.Discard, far) }()
					return endedConn{near, tc.err}, nil
				}})
			if err != nil {
				t.Fatal(err)
			}
			start := time.Now()
			if _, err := e.ExchangeDNS(t.Context(), shareQuery("a.test")); err == nil {
				t.Error("answered by nobody")
			}
			if dials != tc.dials || lookups != dials || time.Since(start) > time.Second {
				t.Errorf("%v: %d connections, %d of them marked as lookups, in %v; want %d at once", tc.err, dials, lookups, time.Since(start), tc.dials)
			}
			c, err := e.DialFlow(t.Context(), "tcp", netip.MustParseAddrPort("192.0.2.53:853"), "")
			if err != nil {
				t.Fatal(err)
			}
			if lookups != tc.dials {
				t.Error("an application's own connection was taken for a lookup")
			}
			_ = c.Close()
			_ = e.Close()
		})
	}
}
