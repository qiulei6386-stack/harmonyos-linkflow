//go:build go1.25

package engine

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"os"
	"sync"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"
)

// How QUIC connections are shared, retired and replaced, with a library client that only keeps count. The real
// clients are in mini_quic_interop_test.go.
type fakeQUIC struct {
	mu      sync.Mutex
	opened  []*fakeQUICClient
	address string // where the node's name points
	dead    map[string]bool
	reports []string
}

type fakeQUICClient struct {
	path    *miniQUICPath
	flows   atomic.Int32
	closed  atomic.Int32
	connect func(context.Context) error
	mu      sync.Mutex
	up      bool
}

type fakeQUICConn struct {
	net.Conn
	client *fakeQUICClient
}

func (c *fakeQUICConn) Close() error                              { c.client.flows.Add(-1); return c.Conn.Close() }
func (c *fakeQUICConn) ReadFrom([]byte) (int, net.Addr, error)    { return 0, nil, os.ErrInvalid }
func (c *fakeQUICConn) WriteTo(p []byte, _ net.Addr) (int, error) { return len(p), nil }

type fakeRemote struct {
	net.Conn
	remote net.Addr
}

func (c fakeRemote) RemoteAddr() net.Addr { return c.remote }

func (f *fakeQUIC) outbound(t *testing.T, name string) *miniQUICOutbound {
	t.Helper()
	server, ok := parseMiniServer(name, 443)
	if !ok {
		t.Fatal(name)
	}
	o := newMiniQUICSessions(server, func(context.Context, string, string) (net.Conn, error) {
		f.mu.Lock()
		defer f.mu.Unlock()
		return fakeRemote{remote: net.UDPAddrFromAddrPort(netip.MustParseAddrPort(f.address))}, nil
	}, func(socket func(context.Context) (net.Conn, error), path *miniQUICPath) (*miniQUICClient, error) {
		c := &fakeQUICClient{path: path}
		c.connect = func(ctx context.Context) error { // like the library: a failure is final for this flow only
			c.mu.Lock()
			defer c.mu.Unlock()
			if c.up {
				return nil
			}
			conn, err := socket(ctx)
			if err != nil {
				return err
			}
			path.sent(time.Now())
			f.mu.Lock()
			dead := f.dead[conn.RemoteAddr().String()]
			f.mu.Unlock()
			if dead {
				time.Sleep(5 * time.Second)
				return errors.New("handshake with 203.0.113.1 timed out")
			}
			path.received(time.Now())
			c.up = true
			return nil
		}
		flow := func(ctx context.Context) (*fakeQUICConn, error) {
			if err := c.connect(ctx); err != nil {
				return nil, err
			}
			if c.closed.Load() != 0 {
				return nil, net.ErrClosed
			}
			c.flows.Add(1)
			conn, peer := net.Pipe()
			_ = peer.Close()
			return &fakeQUICConn{Conn: conn, client: c}, nil
		}
		f.mu.Lock()
		f.opened = append(f.opened, c)
		f.mu.Unlock()
		return &miniQUICClient{
			stream:      func(ctx context.Context, _ string) (net.Conn, error) { return flow(ctx) },
			packets:     func(ctx context.Context) (net.PacketConn, error) { return flow(ctx) },
			close:       func() { c.closed.Add(1) },
			maxDatagram: 1200,
		}, nil
	})
	o.failed = func(host string, a netip.Addr) {
		f.mu.Lock()
		defer f.mu.Unlock()
		f.reports = append(f.reports, host+" "+a.String())
		f.address = "203.0.113.2:443" // the name resolves again, to where the node is now
	}
	return o
}

func (f *fakeQUIC) clients() []*fakeQUICClient {
	f.mu.Lock()
	defer f.mu.Unlock()
	return append([]*fakeQUICClient(nil), f.opened...)
}

func newFakeQUIC() *fakeQUIC {
	return &fakeQUIC{address: "203.0.113.1:443", dead: map[string]bool{}}
}

func TestQUICConnectionLastsAsLongAsItsFlows(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		f := newFakeQUIC()
		o := f.outbound(t, "203.0.113.1")
		open := func(network string) net.Conn {
			t.Helper()
			c, err := o.connect(t.Context(), network, "198.51.100.8:443")
			if err != nil {
				t.Fatal(err)
			}
			return c
		}
		check := func(clients, flows, closed int) {
			t.Helper()
			synctest.Wait()
			all := f.clients()
			if last := all[len(all)-1]; len(all) != clients || int(last.flows.Load()) != flows || int(last.closed.Load()) != closed {
				t.Fatalf("%d connections, the last with %d flows and closed %d times; want %d, %d, %d",
					len(all), last.flows.Load(), last.closed.Load(), clients, flows, closed)
			}
		}
		a, b := open("tcp"), open("udp")
		check(1, 2, 0)
		_ = a.Close()
		_ = a.Close() // closing twice, or after an abort, gives the place back once
		_ = a.(interface{ Abort() error }).Abort()
		check(1, 1, 0)
		_ = b.(interface{ Abort() error }).Abort()
		_ = b.Close()
		check(1, 0, 0)
		time.Sleep(miniQUICLinger - time.Millisecond)
		a = open("tcp") // just in time: the timer is off
		time.Sleep(time.Second)
		check(1, 1, 0)
		_ = a.Close()
		time.Sleep(miniQUICLinger)
		check(1, 0, 1)
		a = open("tcp")
		check(2, 1, 0)

		// A dead path: new flows leave, the old flow keeps its connection, which goes with it at once.
		old := f.clients()[1]
		old.path.asked.Store(time.Now().Add(-miniQUICMaxUnanswered - time.Millisecond).UnixNano())
		b = open("tcp")
		check(3, 1, 0)
		if old.closed.Load() != 0 {
			t.Fatal("a flow was cut off")
		}
		_ = a.Close()
		synctest.Wait()
		if old.closed.Load() != 1 {
			t.Fatal("a retired connection outlived its flows")
		}

		// Another network takes every connection at once, open flows or not.
		o.moved()
		check(3, 1, 1)
		a = open("tcp")
		check(4, 1, 0)
		_ = b.Close()
		time.Sleep(time.Hour)
		check(4, 1, 0)
		o.close()
		check(4, 1, 1)
		if _, err := o.connect(t.Context(), "tcp", "198.51.100.8:443"); !errors.Is(err, net.ErrClosed) {
			t.Fatal(err)
		}
		_ = a.Close()
		time.Sleep(time.Minute)
		for i, c := range f.clients() {
			if c.closed.Load() != 1 {
				t.Errorf("connection %d closed %d times", i, c.closed.Load())
			}
		}
	})
}

func TestQUICPathSigns(t *testing.T) {
	at := func(d time.Duration) time.Time { return time.Unix(1_800_000_000, 0).Add(d) }
	for name, tc := range map[string]struct {
		run  func(p *miniQUICPath)
		now  time.Duration
		dead bool
	}{
		"handshake running":      {func(p *miniQUICPath) { p.sent(at(0)) }, time.Hour, false},
		"just heard":             {func(p *miniQUICPath) { p.received(at(0)) }, time.Second, false},
		"idle between two pings": {func(p *miniQUICPath) { p.received(at(0)) }, 16 * time.Second, false},
		"quiet for too long":     {func(p *miniQUICPath) { p.received(at(0)) }, 26 * time.Second, true},
		"acknowledgement only":   {func(p *miniQUICPath) { p.received(at(0)); p.sent(at(25 * time.Millisecond)) }, 20 * time.Second, false},
		"asked a moment ago":     {func(p *miniQUICPath) { p.received(at(0)); p.sent(at(5 * time.Second)) }, 7 * time.Second, false},
		"asked, no answer":       {func(p *miniQUICPath) { p.received(at(0)); p.sent(at(5 * time.Second)) }, 8001 * time.Millisecond, true},
		"asking on does not help": {func(p *miniQUICPath) {
			p.received(at(0))
			for i := range 30 {
				p.sent(at(5*time.Second + time.Duration(i)*100*time.Millisecond))
			}
		}, 8001 * time.Millisecond, true},
		"answered":       {func(p *miniQUICPath) { p.received(at(0)); p.sent(at(5 * time.Second)); p.received(at(6 * time.Second)) }, 10 * time.Second, false},
		"new socket":     {func(p *miniQUICPath) { p.received(at(0)); p.start(nil); p.sent(at(time.Minute)) }, time.Hour, false},
		"clock set back": {func(p *miniQUICPath) { p.received(at(0)) }, -time.Hour, false},
	} {
		p := new(miniQUICPath)
		tc.run(p)
		if got := p.dead(at(tc.now)); got != tc.dead {
			t.Errorf("%s: dead=%t", name, got)
		}
	}
}

// A named node that does not answer may have moved: its name resolves again and the same flow tries once more.
func TestQUICNodeThatMoved(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		f := newFakeQUIC()
		f.dead["203.0.113.1:443"] = true
		o := f.outbound(t, "node.example.test")
		start := time.Now()
		c, err := o.connect(t.Context(), "tcp", "198.51.100.8:443")
		if err != nil {
			t.Fatal(err)
		}
		if len(f.reports) != 1 || f.reports[0] != "node.example.test 203.0.113.1" || time.Since(start) != 5*time.Second {
			t.Fatalf("%v after %v", f.reports, time.Since(start))
		}
		_ = c.Close()

		// Gone altogether: two attempts, then an error that names nothing.
		o.moved()
		f.dead["203.0.113.2:443"] = true
		if _, err := o.connect(t.Context(), "tcp", "198.51.100.8:443"); err != errMiniQUICDial && !errors.Is(err, context.DeadlineExceeded) {
			t.Fatal(err)
		}
		if len(f.reports) > 3 {
			t.Fatal(f.reports)
		}
		o.close()

		// By address there is nothing to look up again, and one attempt is all.
		f = newFakeQUIC()
		f.dead["203.0.113.1:443"] = true
		o = f.outbound(t, "203.0.113.1")
		if _, err := o.connect(t.Context(), "udp", "198.51.100.8:443"); err != errMiniQUICDial || len(f.reports) != 0 {
			t.Fatal(err, f.reports)
		}
		ctx, cancel := context.WithTimeout(t.Context(), time.Second)
		defer cancel()
		o.close()
		if _, err := f.outbound(t, "203.0.113.1").connect(ctx, "icmp", "198.51.100.8:443"); err == nil {
			t.Fatal("an unknown network")
		}
	})
}
