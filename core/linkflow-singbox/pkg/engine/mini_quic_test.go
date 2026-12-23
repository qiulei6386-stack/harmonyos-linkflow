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
	turn    chan struct{} // held while connecting; unlike a mutex it lets a virtual clock go on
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
		c := &fakeQUICClient{path: path, turn: make(chan struct{}, 1)}
		c.connect = func(ctx context.Context) error { // like the library: a failure is final for this flow only
			c.turn <- struct{}{}
			defer func() { <-c.turn }()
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
		"disowned":       {func(p *miniQUICPath) { p.received(at(0)); p.lost() }, time.Second, true},
		"after all":      {func(p *miniQUICPath) { p.received(at(0)); p.lost(); p.received(at(time.Second)) }, 2 * time.Second, false},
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

func TestQUICPathThatWasGivenUp(t *testing.T) {
	now := time.Now()
	p := new(miniQUICPath)
	if p.back(now) {
		t.Error("never heard of")
	}
	p.received(now)
	if !p.back(now) {
		t.Error("not back though it works")
	}
	p.gaveUp.Store(now.UnixNano())
	if p.back(now) {
		t.Error("back without an answer")
	}
	if !p.silentSince(now.UnixNano()+1) || p.silentSince(now.UnixNano()-1) {
		t.Error("what counts is an answer elsewhere since then")
	}
	p.unsure(now.Add(time.Second))
	p.sent(now.Add(time.Second + 25*time.Millisecond))
	if p.asked.Load() != 0 {
		t.Error("an acknowledgement waits for an answer")
	}
	if p.back(now.Add(time.Second)) || !p.silentSince(now.UnixNano()+1) {
		t.Error("back, and that is not sure")
	}
	p.received(now.Add(time.Second))
	if p.silentSince(now.UnixNano() + 1) {
		t.Error("silent though it answered")
	}
	if !p.back(now.Add(2*time.Second)) || p.back(now.Add(time.Minute)) {
		t.Error("an answer counts, and not for ever")
	}
	p.gaveUp.Store(now.UnixNano())
	p.start(nil)
	if p.gaveUp.Load() != 0 {
		t.Error("another socket is another path")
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

// An application waits on a connection that gets no answer, and nothing else is going on. Whether the node is still there
// is found out with a new connection, on which nothing is sent.
func TestQUICFindsOutWhetherTheNodeIsThere(t *testing.T) {
	for name, tc := range map[string]struct {
		node    string
		during  func(o *miniQUICOutbound) // while the new connection waits for an answer
		clients int
		reports int
		cut     bool // the old flow, by its connection
	}{
		"moved":                      {"node.example.test", func(*miniQUICOutbound) {}, 2, 1, true},
		"away":                       {"203.0.113.1", func(*miniQUICOutbound) {}, 2, 0, false},
		"stopped meanwhile":          {"node.example.test", (*miniQUICOutbound).close, 2, 1, true},
		"another network meanwhile":  {"203.0.113.1", (*miniQUICOutbound).moved, 2, 0, true},
		"stopped, known by address":  {"203.0.113.1", (*miniQUICOutbound).close, 2, 0, true},
		"another network, by a name": {"node.example.test", (*miniQUICOutbound).moved, 3, 1, true},
	} {
		t.Run(name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				f := newFakeQUIC()
				o := f.outbound(t, tc.node)
				c, err := o.connect(t.Context(), "tcp", "198.51.100.8:443")
				if err != nil {
					t.Fatal(err)
				}
				f.mu.Lock()
				f.dead["203.0.113.1:443"] = true
				f.mu.Unlock()
				old := f.clients()[0]
				time.Sleep(time.Second)
				old.path.sent(time.Now())
				time.Sleep(4 * time.Second)
				if n := len(f.clients()); n != 2 || old.closed.Load() != 0 {
					t.Fatalf("%d connections, the old one closed %d times", n, old.closed.Load())
				}
				tc.during(o)
				time.Sleep(6 * time.Second)
				old.path.sent(time.Now()) // the old connection tries again, and is not answered
				time.Sleep(3500 * time.Millisecond)
				if cut := old.closed.Load() == 1; cut != tc.cut {
					t.Errorf("the old connection closed: %t", cut)
				}
				_ = c.Close()
				time.Sleep(time.Hour)
				all := f.clients()
				if len(all) != tc.clients || len(f.reports) != tc.reports {
					t.Errorf("%d connections and reports %v, want %d and %d", len(all), f.reports, tc.clients, tc.reports)
				}
				for i, c := range all {
					if c.closed.Load() != 1 || c.flows.Load() != 0 {
						t.Errorf("connection %d closed %d times, with %d flows", i, c.closed.Load(), c.flows.Load())
					}
				}
				o.close()
			})
		})
	}
}

// A lookup gets the session just before it is given up. It must not be left waiting there.
func TestQUICLookupOnASessionJustGivenUp(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		f := newFakeQUIC()
		o := f.outbound(t, "203.0.113.1")
		c, err := o.connect(t.Context(), "tcp", "198.51.100.8:443")
		if err != nil {
			t.Fatal(err)
		}
		time.Sleep(time.Second)
		old := f.clients()[0]
		o.lookup = func(context.Context) bool { // at the worst moment
			old.path.asked.Store(1)
			o.mu.Lock()
			o.giveUp(o.current)
			o.mu.Unlock()
			return true
		}
		if _, err := o.connect(t.Context(), "tcp", "8.8.8.8:853"); err != nil {
			t.Fatal(err)
		}
		synctest.Wait()
		if n := old.flows.Load(); n != 1 {
			t.Errorf("%d flows on the session, want the application's only", n)
		}
		_ = c.Close()
		synctest.Wait()
		if old.closed.Load() != 1 {
			t.Error("the session outlived its flows")
		}
		o.close()
	})
}

// Packets leave while an earlier wait is being settled. Whenever an answer is due, its timer runs.
func TestQUICPathAlwaysTimesWhatIsDue(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		for range 20000 {
			var fired atomic.Int32
			p := new(miniQUICPath)
			p.overdue = time.AfterFunc(time.Hour, func() { fired.Add(1) })
			p.overdue.Stop()
			p.received(time.Now())
			time.Sleep(time.Second)
			p.sent(time.Now())
			var both sync.WaitGroup
			both.Go(p.settle)
			next := time.Now().Add(time.Nanosecond)
			both.Go(func() {
				for p.asked.Load() != next.UnixNano() { // the first moment it can
					p.sent(next)
				}
			})
			both.Wait()
			due := p.asked.Load() != 0
			time.Sleep(4 * time.Second)
			synctest.Wait()
			if due && fired.Load() == 0 {
				t.Fatal("an answer is due and nobody will notice that it does not come")
			}
		}
	})
}

// The node answers on a new connection. What the old one sent before that may have been lost with the network, so it is
// asked once more before its flows are cut.
func TestQUICOldConnectionGetsAnotherChance(t *testing.T) {
	for _, back := range []bool{true, false} {
		synctest.Test(t, func(t *testing.T) {
			f := newFakeQUIC()
			o := f.outbound(t, "203.0.113.1")
			c, err := o.connect(t.Context(), "tcp", "198.51.100.8:443")
			if err != nil {
				t.Fatal(err)
			}
			f.mu.Lock()
			f.dead["203.0.113.1:443"] = true
			f.mu.Unlock()
			old := f.clients()[0]
			time.Sleep(time.Second)
			old.path.sent(time.Now())
			time.Sleep(4 * time.Second) // the new connection is being opened
			old.path.sent(time.Now())   // lost as well
			time.Sleep(500 * time.Millisecond)
			f.clients()[1].path.received(time.Now()) // the network is back
			time.Sleep(4 * time.Second)
			if old.closed.Load() != 0 {
				t.Error("cut for what was sent before the network was back")
			}
			old.path.sent(time.Now())
			time.Sleep(time.Second)
			if back {
				old.path.received(time.Now())
			}
			time.Sleep(3 * time.Second)
			if cut := old.closed.Load() != 0; cut == back {
				t.Errorf("answered: %t, cut: %t", back, cut)
			}
			_ = c.Close()
			o.close()
		})
	}
}

// The old connection is back before the new one got through. The next flow must not wait for the new one's handshake.
func TestQUICOldConnectionThatIsBackIsUsedAgain(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		f := newFakeQUIC()
		o := f.outbound(t, "203.0.113.1")
		a, err := o.connect(t.Context(), "tcp", "198.51.100.8:443")
		if err != nil {
			t.Fatal(err)
		}
		f.mu.Lock()
		f.dead["203.0.113.1:443"] = true
		f.mu.Unlock()
		old := f.clients()[0]
		time.Sleep(time.Second)
		old.path.sent(time.Now())
		time.Sleep(4 * time.Second) // the new connection is being opened
		old.path.received(time.Now())
		start := time.Now()
		b, err := o.connect(t.Context(), "tcp", "198.51.100.8:443")
		if err != nil {
			t.Fatal(err)
		}
		if took := time.Since(start); took != 0 || old.flows.Load() != 2 || len(f.clients()) != 2 {
			t.Errorf("a flow after %v, %d flows on the old connection of %d", took, old.flows.Load(), len(f.clients()))
		}
		time.Sleep(time.Minute)
		if n := f.clients()[1].closed.Load(); n != 1 || old.closed.Load() != 0 {
			t.Errorf("the new connection closed %d times, the old one %d", n, old.closed.Load())
		}
		_, _ = a.Close(), b.Close()
		o.close()
	})
}
