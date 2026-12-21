package platform_test

import (
	"context"
	"errors"
	"io"
	"net"
	"net/netip"
	"slices"
	"sync"
	"testing"
	"time"

	box "linkflow.local/mini-box"
	"linkflow.local/mini-box/platform"
	"linkflow.local/mini-box/policy"
	"linkflow.local/mini-box/socks5"
)

// These tests drive the real mini-box engine over loopback sockets only.

func hostSpec() platform.TunnelSpec {
	return platform.TunnelSpec{
		Addresses: []netip.Prefix{netip.MustParsePrefix("10.88.0.2/24")},
		DNS:       []netip.Addr{netip.MustParseAddr("10.88.0.53")},
		MTU:       1400,
		Routes:    []netip.Prefix{netip.MustParsePrefix("0.0.0.0/0")},
	}
}

// guard records every protected socket and refuses from call refuseAt on (1-based; 0 never).
type guard struct {
	mu       sync.Mutex
	networks []string
	refuseAt int
}

func (g *guard) ProtectSocket(network string, fd uintptr) error {
	g.mu.Lock()
	defer g.mu.Unlock()
	g.networks = append(g.networks, network)
	if g.refuseAt > 0 && len(g.networks) >= g.refuseAt {
		return errors.New("synthetic: protect refused")
	}
	return nil
}

func (g *guard) calls() []string {
	g.mu.Lock()
	defer g.mu.Unlock()
	return slices.Clone(g.networks)
}

// echo serves loopback TCP connections that send back what they receive.
func echo(t *testing.T) string {
	t.Helper()
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go func() {
				defer c.Close()
				io.Copy(c, c)
			}()
		}
	}()
	return ln.Addr().String()
}

// socksServer answers SOCKS5 CONNECT for any target on loopback and then echoes.
func socksServer(t *testing.T) netip.AddrPort {
	t.Helper()
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go func() {
				defer c.Close()
				var buf [262]byte
				if _, err := io.ReadFull(c, buf[:3]); err != nil || buf[0] != 5 {
					return
				}
				if _, err := c.Write([]byte{5, 0}); err != nil {
					return
				}
				if _, err := io.ReadFull(c, buf[:4]); err != nil || buf[1] != 1 {
					return
				}
				size := 0
				switch buf[3] {
				case 1:
					size = 4
				case 4:
					size = 16
				case 3:
					if _, err := io.ReadFull(c, buf[:1]); err != nil {
						return
					}
					size = int(buf[0])
				default:
					return
				}
				if _, err := io.ReadFull(c, buf[:size+2]); err != nil {
					return
				}
				if _, err := c.Write([]byte{5, 0, 0, 1, 0, 0, 0, 0, 0, 0}); err != nil {
					return
				}
				io.Copy(c, c)
			}()
		}
	}()
	return netip.MustParseAddrPort(ln.Addr().String())
}

func roundTrip(t *testing.T, c net.Conn, msg string) {
	t.Helper()
	if err := c.SetDeadline(time.Now().Add(5 * time.Second)); err != nil {
		t.Fatal(err)
	}
	if _, err := io.WriteString(c, msg); err != nil {
		t.Fatal(err)
	}
	buf := make([]byte, len(msg))
	if _, err := io.ReadFull(c, buf); err != nil || string(buf) != msg {
		t.Fatalf("echo %q: got %q, %v", msg, buf, err)
	}
}

func wifiEvent() platform.NetworkEvent {
	return platform.NetworkEvent{Kind: platform.NetAvailable, ID: "synthetic-wifi", Medium: platform.WiFi, Default: true}
}

func TestEngineOnEveryHost(t *testing.T) {
	ctx := context.Background()
	for _, kind := range platform.Kinds {
		t.Run(string(kind), func(t *testing.T) {
			p, err := platform.Lookup(kind)
			if err != nil {
				t.Fatal(err)
			}
			target := echo(t)
			g := &guard{}
			dialer, err := platform.NewDialer(p, g, platform.DialerOptions{})
			if err != nil {
				t.Fatal(err)
			}
			engine, err := box.Open(box.Config{Default: policy.Direct}, box.Outbounds{Direct: dialer.DialContext})
			if err != nil {
				t.Fatal(err)
			}
			s, err := platform.Start(p, hostSpec(), platform.Options{Protector: g, Dialer: dialer}, engine)
			if err != nil {
				t.Fatal(err)
			}
			defer s.Close()
			perSocket := 1
			if p.Protection == platform.ProtectImplicit {
				perSocket = 0
			}

			// Nothing is known about the network yet: refused before any socket exists.
			if _, err := engine.DialContext(ctx, "tcp", target); !errors.Is(err, box.ErrOffline) {
				t.Fatalf("dial before the first network: %v", err)
			}
			wifi := wifiEvent()
			if err := s.Network(wifi); err != nil {
				t.Fatal(err)
			}
			conn, err := engine.DialContext(ctx, "tcp", target)
			if err != nil {
				t.Fatal(err)
			}
			defer conn.Close()
			roundTrip(t, conn, "first")
			before := engine.Stats()

			// Screen off and on, rotation, split screen, windows rebuilt, the same network reported
			// again, a system sleep and its one wake report: no dial, no transition.
			for range 1000 {
				s.Power(platform.ScreenOff)
				for _, ev := range []platform.UIEvent{platform.Rotated, platform.SplitScreen, platform.WindowResized, platform.UIRecreated} {
					s.UI(ev)
				}
				if err := s.Network(wifi); err != nil {
					t.Fatal(err)
				}
				s.Power(platform.ScreenOn)
			}
			s.Power(platform.SystemSleep)
			if s.Power(platform.SystemWake) != platform.PowerReportNetwork {
				t.Fatal("a wake after sleep must ask for one network report")
			}
			if err := s.Network(wifi); err != nil {
				t.Fatal(err)
			}
			after := engine.Stats()
			if after.Generation != before.Generation || after.Opened != before.Opened || after.Active != 1 || len(g.calls()) != perSocket {
				t.Fatalf("idle events reached the engine: %+v, protected %v", after, g.calls())
			}
			roundTrip(t, conn, "still connected")

			// A real handover retires the old path's flow once. A late loss of the old network and a
			// stamped "unavailable" from before the handover change nothing; a new flow works at once.
			stale := platform.NetworkEvent{Kind: platform.NetUnavailable, Seq: s.Stamp()}
			cell := platform.NetworkEvent{Kind: platform.NetAvailable, ID: "synthetic-cell", Medium: platform.Cellular, Default: true, Seq: s.Stamp()}
			lost := wifi
			lost.Kind = platform.NetLost
			for _, ev := range []platform.NetworkEvent{cell, lost, stale} {
				if err := s.Network(ev); err != nil {
					t.Fatal(err)
				}
			}
			if st := engine.Stats(); st.Generation != before.Generation+1 || st.Active != 0 || !st.Online {
				t.Fatalf("handover: %+v", st)
			}
			again, err := engine.DialContext(ctx, "tcp", target)
			if err != nil {
				t.Fatal(err)
			}
			roundTrip(t, again, "after the handover")
			again.Close()
			if len(g.calls()) != 2*perSocket {
				t.Fatalf("protected %v", g.calls())
			}

			// Closing twice is fine; nothing dials or moves afterwards.
			for range 2 {
				if err := s.Close(); err != nil {
					t.Fatal(err)
				}
			}
			if _, err := engine.DialContext(ctx, "tcp", target); !errors.Is(err, box.ErrClosed) {
				t.Fatalf("dial after close: %v", err)
			}
			if _, err := dialer.DialContext(ctx, "tcp", target); !errors.Is(err, platform.ErrDialerStopped) {
				t.Fatalf("late dial: %v", err)
			}
			if err := s.Network(cell); err != nil {
				t.Fatal(err)
			}
			if len(g.calls()) != 2*perSocket || s.Stats().AfterClose != 1 {
				t.Fatalf("after close: %v %+v", g.calls(), s.Stats())
			}
		})
	}
}

func TestProtectionFailureStopsTheEngine(t *testing.T) {
	ctx := context.Background()
	for _, kind := range []platform.Kind{platform.AndroidPhone, platform.AndroidTablet, platform.HarmonyOS, platform.Windows} {
		t.Run(string(kind), func(t *testing.T) {
			p, err := platform.Lookup(kind)
			if err != nil {
				t.Fatal(err)
			}
			target := echo(t)
			g := &guard{refuseAt: 2}
			dialer, err := platform.NewDialer(p, g, platform.DialerOptions{})
			if err != nil {
				t.Fatal(err)
			}
			engine, err := box.Open(box.Config{Default: policy.Direct}, box.Outbounds{Direct: dialer.DialContext})
			if err != nil {
				t.Fatal(err)
			}
			var stops []error
			s, err := platform.Start(p, hostSpec(), platform.Options{Dialer: dialer, OnStop: func(err error) { stops = append(stops, err) }}, engine)
			if err != nil {
				t.Fatal(err)
			}
			if err := s.Network(wifiEvent()); err != nil {
				t.Fatal(err)
			}
			first, err := engine.DialContext(ctx, "tcp", target)
			if err != nil {
				t.Fatal(err)
			}
			defer first.Close()
			roundTrip(t, first, "protected")
			if _, err := engine.DialContext(ctx, "tcp", target); err == nil {
				t.Fatal("a socket that could not be protected was used")
			}
			if len(stops) != 1 || !errors.Is(stops[0], platform.ErrProtectFailed) {
				t.Fatalf("stop notices: %v", stops)
			}
			if st := engine.Stats(); !st.Closed || st.Active != 0 || st.Online {
				t.Fatalf("engine still running: %+v", st)
			}
			for range 3 {
				if _, err := engine.DialContext(ctx, "tcp", target); !errors.Is(err, box.ErrClosed) {
					t.Fatalf("dial after the stop: %v", err)
				}
			}
			cell := platform.NetworkEvent{Kind: platform.NetAvailable, ID: "synthetic-cell", Medium: platform.Cellular, Default: true}
			if err := s.Network(cell); err != nil {
				t.Fatal(err)
			}
			if err := s.Close(); err != nil {
				t.Fatal(err)
			}
			if n := len(g.calls()); n != 2 || len(stops) != 1 || !s.Stats().ProtectFailed {
				t.Fatalf("after the stop: %d protect calls, %d notices, %+v", n, len(stops), s.Stats())
			}
		})
	}
}

// Names are resolved where they are routed: a proxied name goes to the proxy as it is, a direct name
// is looked up on demand through the protected resolver. Every socket is protected.
func TestNamesFollowTheirRoute(t *testing.T) {
	ctx := context.Background()
	p, err := platform.Lookup(platform.AndroidPhone)
	if err != nil {
		t.Fatal(err)
	}
	target := echo(t)
	_, port, err := net.SplitHostPort(target)
	if err != nil {
		t.Fatal(err)
	}
	resolver, asked := platform.LoopbackResolver(t)
	g := &guard{}
	dialer, err := platform.NewDialer(p, g, platform.DialerOptions{Resolvers: []netip.AddrPort{resolver}})
	if err != nil {
		t.Fatal(err)
	}
	viaProxy, err := socks5.New(socksServer(t), dialer.DialContext)
	if err != nil {
		t.Fatal(err)
	}
	engine, err := box.Open(box.Config{
		Default: policy.Proxy,
		Rules:   []policy.Rule{{Action: policy.Direct, Suffixes: []string{"direct.test"}}},
	}, box.Outbounds{Direct: dialer.DialContext, Proxy: viaProxy})
	if err != nil {
		t.Fatal(err)
	}
	s, err := platform.Start(p, hostSpec(), platform.Options{Dialer: dialer}, engine)
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	if err := s.Network(wifiEvent()); err != nil {
		t.Fatal(err)
	}
	proxied, err := engine.DialContext(ctx, "tcp", "app.proxied.test:443")
	if err != nil {
		t.Fatal(err)
	}
	roundTrip(t, proxied, "via the proxy")
	proxied.Close()
	if n := len(asked()); n != 0 {
		t.Fatalf("a proxied name was resolved here (%d queries)", n)
	}
	direct, err := engine.DialContext(ctx, "tcp", net.JoinHostPort("www.direct.test", port))
	if err != nil {
		t.Fatal(err)
	}
	roundTrip(t, direct, "direct")
	direct.Close()
	if !slices.Contains(asked(), "www.direct.test") {
		t.Fatalf("the direct name was not resolved through the protected resolver: %v", asked())
	}
	tcp, udp := 0, 0
	for _, n := range g.calls() {
		switch n {
		case "tcp4":
			tcp++
		case "udp4":
			udp++
		}
	}
	if tcp != 2 || udp == 0 {
		t.Fatalf("protected %v", g.calls())
	}
}
