//go:build go1.25

package engine

import (
	"context"
	"errors"
	"io"
	"net"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"
)

// Which AnyTLS connections are kept, for how long, and what an abort may touch, with connections that only keep count.
// The real protocol is in mini_anytls_interop_test.go.
type fakeAnyTLS struct {
	mu    sync.Mutex
	links []*fakeAnyTLSLink
	hang  bool // logins never finish
}

type fakeAnyTLSLink struct {
	flows, closed, aborted atomic.Int32
	broken                 atomic.Bool // can start no flow, and does not know yet
	stuck                  atomic.Bool // closing a flow waits for a path that is dead
	mute                   atomic.Bool // nothing comes back
	owed                   atomic.Int64
	gone                   chan struct{}
	once                   sync.Once
}

func (l *fakeAnyTLSLink) end() { l.once.Do(func() { close(l.gone) }) }
func (l *fakeAnyTLSLink) open(string) (net.Conn, error) {
	if l.broken.Load() {
		return nil, errors.New("broken")
	}
	l.flows.Add(1)
	conn, _ := net.Pipe()
	return &fakeAnyTLSStream{conn, l}, nil
}
func (l *fakeAnyTLSLink) alive() bool {
	select {
	case <-l.gone:
		return false
	default:
		return true
	}
}
func (l *fakeAnyTLSLink) owes() time.Duration { return time.Duration(l.owed.Load()) }

func (l *fakeAnyTLSLink) close() { l.closed.Add(1); l.end() }
func (l *fakeAnyTLSLink) abort() { l.aborted.Add(1); l.end() }

type fakeAnyTLSStream struct {
	net.Conn
	link *fakeAnyTLSLink
}

func (s *fakeAnyTLSStream) Read(p []byte) (int, error) {
	if s.link.mute.Load() {
		<-s.link.gone
		return 0, net.ErrClosed
	}
	p[0] = 'x'
	return 1, nil
}
func (s *fakeAnyTLSStream) Close() error {
	if s.link.stuck.Load() {
		<-s.link.gone
	}
	return s.Conn.Close()
}

func (f *fakeAnyTLS) outbound() *miniAnyTLSOutbound {
	server, _ := parseMiniServer("203.0.113.1", 443)
	return newMiniAnyTLSPool(server, func(context.Context, string, string) (net.Conn, error) {
		conn, _ := net.Pipe()
		return conn, nil
	}, func(ctx context.Context, _ net.Conn) (miniAnyTLSLink, error) {
		if f.hang {
			<-ctx.Done()
			return nil, ctx.Err()
		}
		l := &fakeAnyTLSLink{gone: make(chan struct{})}
		f.mu.Lock()
		f.links = append(f.links, l)
		f.mu.Unlock()
		return l, nil
	}, func(conn net.Conn, _ string) net.Conn { return conn })
}

func (f *fakeAnyTLS) living() (n int) {
	for _, l := range f.links {
		if l.alive() {
			n++
		}
	}
	return n
}

func anyTLSFlow(t *testing.T, o *miniAnyTLSOutbound, network string) net.Conn {
	t.Helper()
	c, err := o.connect(t.Context(), network, "198.51.100.8:443")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := c.Read(make([]byte, 1)); err != nil {
		t.Fatal(err)
	}
	return c
}

func TestAnyTLSConnectionsWaitBriefly(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		f := &fakeAnyTLS{}
		o := f.outbound()
		_ = anyTLSFlow(t, o, "tcp").Close()
		time.Sleep(9 * time.Second)
		c := anyTLSFlow(t, o, "udp")
		time.Sleep(time.Hour) // in use: nothing ends it
		_ = c.Close()
		_ = c.Close()
		if len(f.links) != 1 || f.links[0].flows.Load() != 2 {
			t.Fatalf("%d connections, %d flows on the first", len(f.links), f.links[0].flows.Load())
		}
		time.Sleep(miniAnyTLSIdle - time.Millisecond)
		if f.living() != 1 {
			t.Fatal("closed early")
		}
		time.Sleep(2 * time.Millisecond)
		synctest.Wait()
		if l := f.links[0]; l.closed.Load() != 1 || l.aborted.Load() != 0 || o.timer != nil {
			t.Fatalf("closed %d times, aborted %d times, timer %v", l.closed.Load(), l.aborted.Load(), o.timer)
		}

		// A page opens many at once. Few of them are kept, and all of those go together.
		var burst []net.Conn
		for range 20 {
			burst = append(burst, anyTLSFlow(t, o, "tcp"))
		}
		for _, c := range burst {
			_ = c.Close()
			time.Sleep(20 * time.Millisecond)
		}
		synctest.Wait()
		if f.living() != miniAnyTLSMaxIdle {
			t.Fatalf("%d of 20 connections kept", f.living())
		}
		time.Sleep(miniAnyTLSIdle)
		synctest.Wait()
		if f.living() != 0 || o.timer != nil || len(o.waiting) != 0 {
			t.Fatalf("%d connections left, timer %v", f.living(), o.timer)
		}
		// Nothing is left running: the bubble would not end otherwise.
	})
}

func TestAnyTLSConnectionsThatCannotBeUsed(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		f := &fakeAnyTLS{}
		o := f.outbound()
		a, b := anyTLSFlow(t, o, "tcp"), anyTLSFlow(t, o, "tcp")
		_, _ = a.Close(), b.Close()
		f.links[0].broken.Store(true)
		f.links[1].broken.Store(true)
		c := anyTLSFlow(t, o, "tcp") // both are gone: a new one, and no error
		if len(f.links) != 3 || f.living() != 1 {
			t.Fatalf("%d connections, %d alive", len(f.links), f.living())
		}
		_ = c.Close()

		// The device slept: its own clock says a moment, the wall clock five minutes.
		o.now = func() time.Time { return time.Now().Add(5 * time.Minute) }
		c = anyTLSFlow(t, o, "tcp")
		synctest.Wait()
		if len(f.links) != 4 || f.links[2].aborted.Load() != 1 {
			t.Fatal("a connection from before the sleep was used")
		}

		// Another network: waiting connections end at once, and one in use is not kept when it is given back.
		_ = anyTLSFlow(t, o, "tcp").Close()
		o.moved()
		if f.links[4].alive() || !f.links[3].alive() || o.timer != nil {
			t.Fatal("after a network change")
		}
		_ = c.Close()
		if f.links[3].alive() || len(o.waiting) != 0 {
			t.Fatal("a connection of the old network was kept")
		}

		// A flow that never heard anything says nothing for its connection.
		silent, err := o.connect(t.Context(), "tcp", "198.51.100.8:443")
		if err != nil {
			t.Fatal(err)
		}
		_ = silent.Close()
		if f.living() != 0 || len(o.waiting) != 0 {
			t.Fatal("a connection nothing came back on was kept")
		}

		f.hang = true
		start := time.Now()
		if _, err := o.connect(t.Context(), "tcp", "198.51.100.8:443"); !errors.Is(err, context.DeadlineExceeded) || time.Since(start) != miniVLESSDialTimeout {
			t.Fatalf("%v after %v", err, time.Since(start))
		}
		f.hang = false
		c = anyTLSFlow(t, o, "tcp")
		o.close()
		if _, err := o.connect(t.Context(), "tcp", "198.51.100.8:443"); !errors.Is(err, net.ErrClosed) {
			t.Fatal(err)
		}
		_ = c.Close()
		if f.living() != 0 {
			t.Fatal("a connection outlived the session")
		}
	})
}

// A connection is lost without a word. Those that had been waiting when it fell silent are not used any more. Those that
// were used since are, and what carries a flow is not touched.
func TestLostAnyTLSConnectionTakesTheWaitingAlong(t *testing.T) {
	type pool struct {
		*fakeAnyTLS
		*miniAnyTLSOutbound
		unheard, used net.Conn // on 1, since one second, and on 4, since the beginning
	}
	breaks := func(t *testing.T, l *fakeAnyTLSLink, c net.Conn) {
		l.mute.Store(true)
		l.end()
		if _, err := c.Read(make([]byte, 1)); !errors.Is(err, io.ErrUnexpectedEOF) {
			t.Error(err)
		}
	}
	for _, tc := range []struct {
		name  string
		event func(t *testing.T, p pool) // after four seconds
		alive string                     // 0 has been waiting since the beginning, 2 since two seconds, 3 since three
	}{
		{"nothing", func(t *testing.T, p pool) {}, "01234"},
		{"the library ends one that did not answer", func(t *testing.T, p pool) { breaks(t, p.links[1], p.unheard) }, "234"},
		{"one that was in use is given up", func(t *testing.T, p pool) { breaks(t, p.links[4], p.used) }, "13"},
		{"a flow is cancelled", func(t *testing.T, p pool) { _ = p.unheard.(interface{ Abort() error }).Abort() }, "0234"},
		{"a flow ends in good order", func(t *testing.T, p pool) { _ = p.used.Close() }, "01234"},
		{"a flow ends, and the node owes an acknowledgement", func(t *testing.T, p pool) {
			p.links[4].owed.Store(int64(1500 * time.Millisecond))
			_ = p.used.Close()
		}, "13"},
		{"a flow begins while the node owes one", func(t *testing.T, p pool) {
			p.silent = func() time.Duration { return 1500 * time.Millisecond }
			anyTLSFlow(t, p.miniAnyTLSOutbound, "tcp")
			if n := p.links[3].flows.Load(); n != 2 {
				t.Errorf("%d flows on the last one used", n)
			}
		}, "134"},
		{"a flow begins when all is well", func(t *testing.T, p pool) {
			p.silent = func() time.Duration { return 0 }
			anyTLSFlow(t, p.miniAnyTLSOutbound, "tcp")
		}, "01234"},
		{"a flow begins, and the last one used owes one", func(t *testing.T, p pool) {
			p.links[3].owed.Store(int64(1500 * time.Millisecond))
			anyTLSFlow(t, p.miniAnyTLSOutbound, "tcp")
			if n := p.links[2].flows.Load(); n != 2 {
				t.Errorf("%d flows on the one before", n)
			}
		}, "0124"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				f := &fakeAnyTLS{}
				p := pool{fakeAnyTLS: f, miniAnyTLSOutbound: f.outbound()}
				defer p.close()
				var flows [5]net.Conn
				for i := range flows {
					flows[i] = anyTLSFlow(t, p.miniAnyTLSOutbound, "tcp")
				}
				_, _ = flows[0].Close(), flows[1].Close()
				time.Sleep(time.Second)
				var err error
				if p.unheard, err = p.connect(t.Context(), "tcp", "198.51.100.8:443"); err != nil {
					t.Fatal(err)
				}
				time.Sleep(time.Second)
				_ = flows[2].Close()
				time.Sleep(time.Second)
				_ = flows[3].Close()
				time.Sleep(time.Second)
				p.used = flows[4]
				tc.event(t, p)
				synctest.Wait()
				alive := ""
				for i, l := range f.links {
					if l.alive() {
						alive += strconv.Itoa(i)
					}
				}
				if alive != tc.alive {
					t.Errorf("alive are %s, want %s", alive, tc.alive)
				}
			})
		})
	}
}

func TestAnyTLSAbortTouchesOnlyItsOwnFlow(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		f := &fakeAnyTLS{}
		o := f.outbound()
		for _, network := range []string{"tcp", "udp"} {
			// Late: the connection already carries another flow.
			first := anyTLSFlow(t, o, network)
			_ = first.Close()
			second := anyTLSFlow(t, o, network)
			_ = first.(interface{ Abort() error }).Abort()
			link := f.links[len(f.links)-1]
			if !link.alive() || link.flows.Load() < 2 {
				t.Fatalf("%s: an old flow ended a new one", network)
			}
			// While the close is stuck: the abort does not wait, and frees it.
			link.stuck.Store(true)
			done := make(chan struct{})
			go func() { _ = second.Close(); close(done) }()
			synctest.Wait()
			_ = second.(interface{ Abort() error }).Abort()
			<-done
			if link.alive() || len(o.waiting) != 0 {
				t.Fatalf("%s: an aborted connection was kept", network)
			}
		}
		o.close()
	})
}

// A build without uTLS refuses a node that asks for a browser's fingerprint, and never uses another in its place.
func TestMiniBrowserFingerprintNeedsTheLibrary(t *testing.T) {
	const node = `"server":"node.example.test","server_name":"tls.example.test",`
	cases := map[string]bool{}
	for _, fields := range []string{node + `"protocol":"anytls","password":"fixture"`, node + `"protocol":"trojan","password":"fixture"`,
		node + `"protocol":"vmess","tls":true,"security":"auto","uuid":"` + testVLESSUUID + `"`} {
		cases[fields] = miniLinked
		cases[fields+`,"utls_fingerprint":"chrome","alpn":"h2,http/1.1"`] = miniLinked && miniRealityLinked
	}
	for fields, want := range cases {
		for _, document := range []string{miniNodeDocument(fields),
			exitsDocument("overseas_proxy", exitsPlan, `[{"tag":"proxy-x1","server_port":443,`+fields+`}]`)} {
			if _, ok := parseMini(document); !ok {
				t.Fatal("invalid fixture")
			}
			report, spec := runtimeConfig(document)
			if report.Valid != want || (spec != nil) != want {
				t.Errorf("valid=%t, want %t: %v", report.Valid, want, report.Errors)
			}
			if miniLinked && !want && !strings.Contains(strings.Join(report.Errors, " "), "with_utls") {
				t.Error(report.Errors)
			}
		}
	}
}
