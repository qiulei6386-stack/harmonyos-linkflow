package platform

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"testing"
	"time"
)

// recorder is a protector that records every socket it is asked to protect.
type recorder struct {
	mu    sync.Mutex
	calls []string
	fail  bool
}

func (r *recorder) ProtectSocket(network string, fd uintptr) error {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.calls = append(r.calls, network)
	if r.fail {
		return errors.New("synthetic: protect refused")
	}
	return nil
}

func (r *recorder) seen() []string {
	r.mu.Lock()
	defer r.mu.Unlock()
	return slices.Clone(r.calls)
}

func (r *recorder) refuse() {
	r.mu.Lock()
	r.fail = true
	r.mu.Unlock()
}

func listenTCP(t testing.TB) *net.TCPListener {
	t.Helper()
	ln, err := net.ListenTCP("tcp4", &net.TCPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	return ln
}

// noConnection fails if anything reached ln.
func noConnection(t testing.TB, ln *net.TCPListener) {
	t.Helper()
	if err := ln.SetDeadline(time.Now().Add(100 * time.Millisecond)); err != nil {
		t.Fatal(err)
	}
	if c, err := ln.Accept(); err == nil {
		c.Close()
		t.Fatal("a socket that could not be protected connected")
	}
}

// LoopbackResolver serves DNS on 127.0.0.1: every A query gets 127.0.0.1, anything else an empty
// answer. It returns the server and the names asked so far. (Exported for package platform_test.)
func LoopbackResolver(t testing.TB) (netip.AddrPort, func() []string) {
	t.Helper()
	pc, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { pc.Close() })
	var mu sync.Mutex
	var names []string
	go func() {
		buf := make([]byte, 1500)
		for {
			n, from, err := pc.ReadFrom(buf)
			if err != nil {
				return
			}
			reply, name, ok := dnsAnswer(buf[:n])
			if !ok {
				continue
			}
			mu.Lock()
			names = append(names, name)
			mu.Unlock()
			pc.WriteTo(reply, from)
		}
	}()
	asked := func() []string {
		mu.Lock()
		defer mu.Unlock()
		return slices.Clone(names)
	}
	return netip.MustParseAddrPort(pc.LocalAddr().String()), asked
}

// dnsAnswer builds the reply to one query and returns the name asked.
func dnsAnswer(q []byte) ([]byte, string, bool) {
	if len(q) < 12 {
		return nil, "", false
	}
	var labels []string
	i := 12
	for {
		if i >= len(q) {
			return nil, "", false
		}
		size := int(q[i])
		i++
		if size == 0 {
			break
		}
		if size > 63 || i+size > len(q) {
			return nil, "", false
		}
		labels = append(labels, string(q[i:i+size]))
		i += size
	}
	if i+4 > len(q) {
		return nil, "", false
	}
	isA := q[i] == 0 && q[i+1] == 1
	// Response, recursion desired as asked, recursion available, one question; no OPT record.
	reply := append([]byte{q[0], q[1], 0x80 | q[2]&0x01, 0x80, 0, 1, 0, 0, 0, 0, 0, 0}, q[12:i+4]...)
	if isA {
		reply[7] = 1
		reply = append(reply, 0xc0, 12, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, 127, 0, 0, 1)
	}
	return reply, strings.Join(labels, "."), true
}

func TestDialerProtectsEverySocket(t *testing.T) {
	ln := listenTCP(t)
	pc, err := net.ListenPacket("udp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer pc.Close()
	ctx := context.Background()
	for _, k := range Kinds {
		p := mustLookup(t, k)
		rec := &recorder{}
		d, err := NewDialer(p, rec, DialerOptions{})
		if err != nil {
			t.Fatal(err)
		}
		for _, target := range []struct{ network, address string }{{"tcp", ln.Addr().String()}, {"udp", pc.LocalAddr().String()}} {
			c, err := d.DialContext(ctx, target.network, target.address)
			if err != nil {
				t.Fatalf("%s %s: %v", k, target.network, err)
			}
			c.Close()
		}
		want := "tcp4,udp4"
		if p.Protection == ProtectImplicit {
			want = "" // the OS keeps the tunnel provider's own sockets out of its tunnel
		}
		if got := strings.Join(rec.seen(), ","); got != want {
			t.Errorf("%s: protected %q, want %q", k, got, want)
		}
	}
}

func TestProtectionFailureStopsTheDialer(t *testing.T) {
	ctx := context.Background()
	for _, k := range []Kind{AndroidPhone, AndroidTablet, HarmonyOS, Windows} {
		ln := listenTCP(t)
		rec := &recorder{fail: true}
		d, err := NewDialer(mustLookup(t, k), rec, DialerOptions{})
		if err != nil {
			t.Fatal(err)
		}
		if c, err := d.DialContext(ctx, "tcp", ln.Addr().String()); !errors.Is(err, ErrProtectFailed) || c != nil {
			t.Fatalf("%s: %v", k, err)
		}
		noConnection(t, ln)
		if !errors.Is(d.Failure(), ErrProtectFailed) {
			t.Fatalf("%s: failure %v", k, d.Failure())
		}
		// Stopped: no new socket, no new protect call, no retry without protection.
		for range 3 {
			if _, err := d.DialContext(ctx, "tcp", ln.Addr().String()); !errors.Is(err, ErrProtectFailed) {
				t.Fatalf("%s: dial after the failure: %v", k, err)
			}
		}
		if n := len(rec.seen()); n != 1 {
			t.Fatalf("%s: protect called %d times", k, n)
		}
	}
}

func TestDialerNeedsAProtectorWhereTheHostDoes(t *testing.T) {
	for _, k := range Kinds {
		p := mustLookup(t, k)
		_, err := NewDialer(p, nil, DialerOptions{})
		if p.Protection == ProtectImplicit {
			if err != nil {
				t.Errorf("%s: %v", k, err)
			}
		} else if !errors.Is(err, ErrProtectorRequired) {
			t.Errorf("%s: %v", k, err)
		}
	}
	if _, err := NewDialer(Profile{Kind: "custom", Protection: "magic"}, allow, DialerOptions{}); !errors.Is(err, ErrProtectorRequired) {
		t.Fatalf("unknown protection: %v", err)
	}
	android := mustLookup(t, AndroidPhone)
	if _, err := NewDialer(android, allow, DialerOptions{Base: &net.Dialer{Resolver: &net.Resolver{}}}); !errors.Is(err, ErrDialerConfig) {
		t.Fatalf("base resolver: %v", err)
	}
	if _, err := NewDialer(android, allow, DialerOptions{Resolvers: []netip.AddrPort{netip.MustParseAddrPort("0.0.0.0:53")}}); !errors.Is(err, ErrDialerConfig) {
		t.Fatalf("unspecified resolver: %v", err)
	}
}

func TestHostHooksRunBeforeProtection(t *testing.T) {
	ln := listenTCP(t)
	ctx := context.Background()
	var mu sync.Mutex
	var order []string
	note := func(s string) {
		mu.Lock()
		order = append(order, s)
		mu.Unlock()
	}
	noted := func() string {
		mu.Lock()
		defer mu.Unlock()
		joined := strings.Join(order, ",")
		order = nil
		return joined
	}
	protector := ProtectorFunc(func(string, uintptr) error {
		note("protect")
		return nil
	})
	var refuse atomic.Bool
	refuse.Store(true)
	base := &net.Dialer{Control: func(network, address string, c syscall.RawConn) error {
		note("control")
		if refuse.Load() {
			return errors.New("synthetic: host hook refused")
		}
		return nil
	}}
	d, err := NewDialer(mustLookup(t, AndroidPhone), protector, DialerOptions{Base: base})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := d.DialContext(ctx, "tcp", ln.Addr().String()); err == nil || errors.Is(err, ErrProtectFailed) {
		t.Fatalf("host hook refusal: %v", err)
	}
	if d.Failure() != nil {
		t.Fatal("a refusal by the host's own hook stopped the dialer")
	}
	refuse.Store(false)
	c, err := d.DialContext(ctx, "tcp", ln.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	c.Close()
	if got := noted(); got != "control,control,protect" {
		t.Fatalf("order %s", got)
	}
	if base.ControlContext != nil || base.Control == nil {
		t.Fatal("the host's dialer was modified")
	}

	// ControlContext wins over Control, as in net.Dialer, and is chained the same way.
	both := &net.Dialer{
		Control: func(string, string, syscall.RawConn) error {
			note("control")
			return nil
		},
		ControlContext: func(context.Context, string, string, syscall.RawConn) error {
			note("control-context")
			return nil
		},
	}
	d, err = NewDialer(mustLookup(t, Windows), protector, DialerOptions{Base: both})
	if err != nil {
		t.Fatal(err)
	}
	c, err = d.DialContext(ctx, "tcp", ln.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	c.Close()
	if got := noted(); got != "control-context,protect" {
		t.Fatalf("order %s", got)
	}
}

func TestNamesNeedAProtectedResolver(t *testing.T) {
	ln := listenTCP(t)
	_, port, err := net.SplitHostPort(ln.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	for _, k := range []Kind{AndroidPhone, HarmonyOS, Windows} {
		rec := &recorder{}
		d, err := NewDialer(mustLookup(t, k), rec, DialerOptions{})
		if err != nil {
			t.Fatal(err)
		}
		if _, err := d.DialContext(context.Background(), "tcp", net.JoinHostPort("direct.test", port)); !errors.Is(err, ErrNoResolver) {
			t.Fatalf("%s: name without resolver: %v", k, err)
		}
		if len(rec.seen()) != 0 {
			t.Fatalf("%s: a socket was opened for a name no protected resolver can answer", k)
		}
	}
}

func TestNamesResolveOnDemandOverProtectedSockets(t *testing.T) {
	ln := listenTCP(t)
	_, port, err := net.SplitHostPort(ln.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	server, asked := LoopbackResolver(t)
	rec := &recorder{}
	d, err := NewDialer(mustLookup(t, AndroidPhone), rec, DialerOptions{Resolvers: []netip.AddrPort{server}})
	if err != nil {
		t.Fatal(err)
	}
	if len(asked()) != 0 || len(rec.seen()) != 0 {
		t.Fatal("work done before the first dial")
	}
	c, err := d.DialContext(context.Background(), "tcp", net.JoinHostPort("www.direct.test", port))
	if err != nil {
		t.Fatal(err)
	}
	c.Close()
	if !slices.Contains(asked(), "www.direct.test") {
		t.Fatalf("resolver was asked %v", asked())
	}
	tcp, udp := 0, 0
	for _, n := range rec.seen() {
		switch n {
		case "tcp4":
			tcp++
		case "udp4":
			udp++
		default:
			t.Errorf("unexpected socket %s", n)
		}
	}
	if tcp != 1 || udp == 0 {
		t.Fatalf("protected: tcp %d, udp %d", tcp, udp)
	}
}

func TestProtectionFailureStopsTheSession(t *testing.T) {
	ln := listenTCP(t)
	ctx := context.Background()
	p := mustLookup(t, AndroidPhone)
	rec := &recorder{}
	d, err := NewDialer(p, rec, DialerOptions{})
	if err != nil {
		t.Fatal(err)
	}
	e := &fakeEngine{}
	var stops []error
	s, err := Start(p, testSpec(), Options{Dialer: d, OnStop: func(err error) { stops = append(stops, err) }}, e)
	if err != nil {
		t.Fatal(err)
	}
	mustApply(t, s, available("100", WiFi))
	c, err := d.DialContext(ctx, "tcp", ln.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	c.Close()
	rec.refuse()
	if _, err := d.DialContext(ctx, "tcp", ln.Addr().String()); !errors.Is(err, ErrProtectFailed) {
		t.Fatalf("unprotected dial: %v", err)
	}
	if len(stops) != 1 || !errors.Is(stops[0], ErrProtectFailed) {
		t.Fatalf("stop notices %v", stops)
	}
	if _, closes := e.seen(); closes != 1 {
		t.Fatalf("engine closed %d times", closes)
	}
	if st := s.Stats(); !st.Closed || !st.ProtectFailed || st.Online {
		t.Fatalf("%+v", st)
	}
	// Everything afterwards is inert, and the host's own Close is a no-op.
	mustApply(t, s, available("101", Cellular))
	if err := s.Close(); err != nil {
		t.Fatal(err)
	}
	got, closes := e.seen()
	if len(got) != 2 || closes != 1 || len(stops) != 1 || len(rec.seen()) != 2 {
		t.Fatalf("after the stop: %v, %d closes, %d notices, %d protect calls", got, closes, len(stops), len(rec.seen()))
	}
	// A stopped dialer cannot start another session.
	if _, err := Start(p, testSpec(), Options{Dialer: d}, &fakeEngine{}); !errors.Is(err, ErrProtectFailed) {
		t.Fatalf("restart on a stopped dialer: %v", err)
	}
}

func TestDialerBelongsToOneSession(t *testing.T) {
	ln := listenTCP(t)
	p := mustLookup(t, Windows)
	rec := &recorder{}
	d, err := NewDialer(p, rec, DialerOptions{})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := Start(mustLookup(t, AndroidPhone), testSpec(), Options{Dialer: d}, &fakeEngine{}); !errors.Is(err, ErrDialerHost) {
		t.Fatalf("dialer of another host: %v", err)
	}
	s, err := Start(p, testSpec(), Options{Dialer: d}, &fakeEngine{})
	if err != nil {
		t.Fatal(err)
	}
	if _, err := Start(p, testSpec(), Options{Dialer: d}, &fakeEngine{}); !errors.Is(err, ErrDialerInUse) {
		t.Fatalf("second session: %v", err)
	}
	if err := s.Close(); err != nil {
		t.Fatal(err)
	}
	if _, err := d.DialContext(context.Background(), "tcp", ln.Addr().String()); !errors.Is(err, ErrDialerStopped) {
		t.Fatalf("dial after close: %v", err)
	}
	if len(rec.seen()) != 0 {
		t.Fatal("a socket was protected after close")
	}
}
