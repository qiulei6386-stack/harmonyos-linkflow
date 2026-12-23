//go:build singbox && linux

package engine

import (
	"context"
	"errors"
	"io"
	"net"
	"net/netip"
	"os/exec"
	"sync/atomic"
	"syscall"
	"testing"
	"time"
	"unsafe"

	"github.com/sagernet/gvisor/pkg/buffer"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"

	minibox "linkflow.local/mini-box"
	"linkflow.local/mini-box/nodedial"
)

// These run both cores on a real kernel TUN, and are skipped where none can be made. No packet leaves the host:
//
//	go test -c -o engine.test ... ./pkg/engine && unshare -Urn ./engine.test -test.run RealTun -test.v
func requireRealTun(t *testing.T) {
	t.Helper()
	// Skips the whole test, not only its subtests, so that a run without a TUN never looks like a pass.
	t.Run("available", func(probe *testing.T) { realTun(probe) })
	if !realTunAvailable {
		t.Skip("needs a kernel TUN: run under unshare -Urn")
	}
}

var realTunAvailable bool

func realTun(t *testing.T) (int, func(...string)) {
	t.Helper()
	fd, err := syscall.Open("/dev/net/tun", syscall.O_RDWR|syscall.O_NONBLOCK, 0)
	if err != nil {
		t.Skipf("no TUN device: %v", err)
	}
	t.Cleanup(func() { syscall.Close(fd) })
	req := struct {
		name  [16]byte
		flags uint16
		_     [22]byte
	}{flags: syscall.IFF_TUN | syscall.IFF_NO_PI}
	copy(req.name[:], "lf-test0")
	if _, _, e := syscall.Syscall(syscall.SYS_IOCTL, uintptr(fd), syscall.TUNSETIFF, uintptr(unsafe.Pointer(&req))); e != 0 {
		t.Skipf("cannot create a TUN here (run under unshare -Urn): %v", e)
	}
	ip := func(args ...string) {
		t.Helper()
		if out, err := exec.Command("ip", args...).CombinedOutput(); err != nil {
			t.Fatalf("ip %v: %v %s", args, err, out)
		}
	}
	ip("addr", "add", "10.88.0.2/24", "dev", "lf-test0")
	ip("link", "set", "lf-test0", "up")
	realTunAvailable = true
	return fd, ip
}

type realTunCore struct {
	name  string
	start func(t *testing.T, fd int, fatal func(error)) (write func(n int), stats func() RuntimeTrafficStats, stop func())
}

func realTunCores() []realTunCore {
	packet := make([]byte, 28)
	packet[0], packet[3], packet[8], packet[9] = 0x45, 28, 64, 17
	return []realTunCore{
		{"mini-box", func(t *testing.T, fd int, fatal func(error)) (func(int), func() RuntimeTrafficStats, func()) {
			inst, err := startMiniInstance(StartParams{TunFd: fd, OnTunFatal: fatal}, routedMiniSpec(t, testPlan()), miniFakeOutbounds(make(chan miniDial, 64)), nil)
			if err != nil {
				t.Fatal(err)
			}
			m := inst.(*miniInstance)
			return func(n int) {
				for range n {
					_ = m.emit(m.stack.Load(), packet)
				}
			}, m.Stats, func() { _ = m.Stop() }
		}},
		{"sing-box", func(t *testing.T, fd int, fatal func(error)) (func(int), func() RuntimeTrafficStats, func()) {
			managed, err := OpenManagedTunFd(fd, "test")
			if err != nil {
				t.Fatal(err)
			}
			f := &harmonyVPNFile{managed: managed, mtu: 1400, onFatal: fatal, stopped: make(chan struct{})}
			if _, _, err = f.NewEndpoint(); err != nil {
				t.Fatal(err)
			}
			if err = f.Start(); err != nil {
				t.Fatal(err)
			}
			s := &singBoxInstance{platform: &ohosPlatformAdapter{vpnFile: f}}
			return func(n int) {
				for range n {
					pkt := stack.NewPacketBuffer(stack.PacketBufferOptions{Payload: buffer.MakeWithData(packet)})
					var list stack.PacketBufferList
					list.PushBack(pkt)
					_, _ = f.ep.WritePackets(list)
					pkt.DecRef()
				}
			}, s.Stats, func() { _ = f.Close() }
		}},
	}
}

// The interface goes down for a moment, as a system may do around sleep, while a last packet is on its way.
func TestRealTunBrieflyDownKeepsTheSession(t *testing.T) {
	requireRealTun(t)
	for _, core := range realTunCores() {
		t.Run(core.name, func(t *testing.T) {
			miniTestProtector(t, func(int) int32 { return 0 })
			fd, ip := realTun(t)
			var fatal atomic.Int32
			write, stats, stop := core.start(t, fd, func(error) { fatal.Add(1) })
			defer stop()
			write(1)
			waitMini(t, "a first packet", func() bool { return stats().RxPackets == 1 })
			ip("link", "set", "lf-test0", "down")
			write(40)
			time.Sleep(200 * time.Millisecond)
			if s := stats(); fatal.Load() != 0 || !s.TunChannelAlive {
				t.Fatalf("a packet to an interface that is only down ended the session: %+v", s)
			}
			ip("link", "set", "lf-test0", "up")
			before := stats().RxPackets
			write(1)
			waitMini(t, "a packet once it is up again", func() bool { return stats().RxPackets == before+1 })
		})
	}
}

// The system deletes the interface: no EOF arrives, every call fails with EBADFD.
func TestRealTunRemovedIsNoticedAtOnce(t *testing.T) {
	requireRealTun(t)
	for _, core := range realTunCores() {
		t.Run(core.name, func(t *testing.T) {
			miniTestProtector(t, func(int) int32 { return 0 })
			fd, ip := realTun(t)
			cause := make(chan string, 4)
			_, stats, stop := core.start(t, fd, func(err error) { t.Logf("exit error: %v", err); cause <- tunExitCause(err) })
			defer stop()
			time.Sleep(50 * time.Millisecond)
			start := time.Now()
			ip("link", "del", "lf-test0")
			select {
			case got := <-cause:
				if got != TunExitDescriptor {
					t.Fatalf("cause %q, want %q", got, TunExitDescriptor)
				}
				t.Logf("noticed %v after the removal began, with no packet and no poll", time.Since(start).Round(time.Millisecond))
			case <-time.After(2 * time.Second):
				t.Fatal("a removed interface went unnoticed")
			}
			if stats().TunChannelAlive {
				t.Fatal("the session still claims its TUN")
			}
		})
	}
}

// A real kernel TCP client through a real TUN: the first request after a long quiet spell in the sleep profile.
func TestRealTunFirstRequestAfterQuiet(t *testing.T) {
	restorePowerAfter(t)
	miniTestProtector(t, func(int) int32 { return 0 })
	fd, ip := realTun(t)
	ip("route", "add", "203.0.113.0/24", "dev", "lf-test0")
	echo := func(context.Context, string, string) (net.Conn, error) {
		c, r := net.Pipe()
		go func() { _, _ = io.Copy(r, r); r.Close() }()
		return c, nil
	}
	c := NewController(startFunc(func(p StartParams) (Instance, error) {
		return startMiniInstance(p, routedMiniSpec(t, testPlan()), minibox.Outbounds{Proxy: echo, Direct: echo}, nil)
	}))
	if r := c.Start(StartParams{TunFd: fd, ConfigJSON: validTestConfig}); !r.OK {
		t.Fatal(r.ErrorMessage)
	}
	defer c.Stop()
	c.UpdatePowerMode(PowerModeScreenOff)
	// A loaded host can delay one round. A lost fast path would delay all of them.
	best := time.Hour
	for range 3 {
		time.Sleep(time.Second)
		best = min(best, firstRequest(t))
	}
	if s := c.Status(); s.PowerMode != PowerModeScreenOff {
		t.Fatalf("small requests left the sleep profile: %s", s.PowerMode)
	}
	t.Logf("first request after quiet: %v", best.Round(10*time.Microsecond))
	// Generous for a race build, yet below the 300ms a stream waits when its name is not recognised.
	if best >= 300*time.Millisecond {
		t.Fatalf("the first request after quiet took %v", best)
	}
}

func firstRequest(t *testing.T) time.Duration {
	t.Helper()
	hello := []byte("GET / HTTP/1.1\r\nHost: www.example.com\r\n\r\n")
	start := time.Now()
	conn, err := net.DialTimeout("tcp", "203.0.113.9:443", 2*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	_, _ = conn.Write(hello)
	buf := make([]byte, len(hello))
	_ = conn.SetReadDeadline(time.Now().Add(2 * time.Second))
	if _, err = io.ReadFull(conn, buf); err != nil {
		t.Fatal(err)
	}
	return time.Since(start)
}

// The whole path for a node configured by name: a kernel client, a real TUN, the engine, one lookup per network,
// and the protocol's real server. The provider then moves the node and the phone changes networks.
func TestRealTunThroughNamedNodes(t *testing.T) {
	requireRealTun(t)
	for name, node := range map[string]func(*testing.T) (*nodeFixture, string){
		"shadowsocks": func(t *testing.T) (*nodeFixture, string) {
			return shadowsocksNode(t, "2022-blake3-aes-128-gcm", testSS2022Key16, testSS2022Key16), "node.example.test:8388"
		},
		"vmess": func(t *testing.T) (*nodeFixture, string) {
			return vmessNode(t, "auto", true, testVLESSUUID, nil), "node.example.test:443"
		},
		"trojan in a websocket": func(t *testing.T) (*nodeFixture, string) {
			f, _ := transportNode(t, transportVariant{protocol: "trojan", tls: true,
				ws: miniWebsocket{Path: "/ws", EarlyData: 2048, EarlyHeader: "Sec-WebSocket-Protocol"}}, nil)
			return f, "node.example.test:443"
		},
		"vmess in a websocket": func(t *testing.T) (*nodeFixture, string) {
			f, _ := transportNode(t, transportVariant{protocol: "vmess", tls: true, ws: miniWebsocket{Path: "/ws", Host: "front.example.test"}}, nil)
			return f, "node.example.test:443"
		},
		"vless over tls": func(t *testing.T) (*nodeFixture, string) {
			f, _ := transportNode(t, transportVariant{protocol: "vless", tls: true}, nil)
			return f, "node.example.test:443"
		},
		"vless in a websocket": func(t *testing.T) (*nodeFixture, string) {
			f, _ := transportNode(t, transportVariant{protocol: "vless", tls: true,
				ws: miniWebsocket{Path: "/ws", EarlyData: 2048, EarlyHeader: "Sec-WebSocket-Protocol"}}, nil)
			return f, "node.example.test:443"
		},
		"vless in grpc": func(t *testing.T) (*nodeFixture, string) {
			f, _ := transportNode(t, transportVariant{protocol: "vless", tls: true, grpc: miniGRPC{On: true, Service: "svc"}}, nil)
			return f, "node.example.test:443"
		},
	} {
		t.Run(name, func(t *testing.T) {
			miniTestProtector(t, func(int) int32 { return 0 })
			fd, ip := realTun(t)
			ip("link", "set", "lo", "up")
			ip("route", "add", "198.51.100.8/32", "dev", "lf-test0")
			f, server := node(t)
			_, port, _ := net.SplitHostPort(server)
			var lookups atomic.Int32
			var address atomic.Value
			address.Store("203.0.113.21")
			nodes, err := nodedial.New(netip.MustParseAddrPort("192.0.2.3:53"), func(ctx context.Context, network, target string) (net.Conn, error) {
				now := address.Load().(string)
				switch target {
				case "192.0.2.3:53":
					lookups.Add(1)
					client, resolver := net.Pipe()
					go serveRoutedUDPDNS(resolver, netip.MustParseAddr(now))
					return client, nil
				case net.JoinHostPort(now, port):
					return f.base(ctx, network, server)
				}
				return nil, errors.New("nothing listens there")
			})
			if err != nil {
				t.Fatal(err)
			}
			proxy, err := f.adapter(nodes.DialContext)
			if err != nil {
				t.Fatal(err)
			}
			direct := func(context.Context, string, string) (net.Conn, error) {
				t.Error("a proxied flow went direct")
				return nil, minibox.ErrOutbound
			}
			inst, err := startMiniLinked(StartParams{TunFd: fd}, routedMiniSpec(t, testPlan()), minibox.Outbounds{Proxy: proxy, Direct: direct}, nil, &miniNodeLinks{names: nodes})
			if err != nil {
				t.Fatal(err)
			}
			defer inst.Stop()
			m := inst.(*miniInstance)
			exchange := func(network, target, text string) {
				t.Helper()
				c, err := net.DialTimeout(network, target, 3*time.Second)
				if err != nil {
					t.Fatal(err)
				}
				defer c.Close()
				_ = c.SetDeadline(time.Now().Add(5 * time.Second))
				if _, err = c.Write([]byte(text)); err != nil {
					t.Fatal(err)
				}
				got := make([]byte, len(text))
				if _, err = io.ReadFull(c, got); err != nil || string(got) != text {
					t.Fatalf("%s through the node: %q %v", network, got, err)
				}
			}
			request := "GET / HTTP/1.1\r\nHost: www.example.com\r\n\r\n"
			for range 3 {
				exchange("tcp", "198.51.100.8:443", request)
				exchange("udp", "198.51.100.8:9", "a datagram")
			}
			if n := lookups.Load(); n != 1 {
				t.Fatalf("%d lookups on one network", n)
			}
			// The node moves while its old address is still remembered.
			address.Store("203.0.113.22")
			exchange("tcp", "198.51.100.8:443", request)
			if n := lookups.Load(); n != 2 {
				t.Fatalf("%d lookups after the node moved", n)
			}
			if _, _, err = m.ApplyNetworkUpdate(NetworkUpdate{Bearer: "CELLULAR", IfaceName: "r0", NetID: 9, Available: true}); err != nil {
				t.Fatal(err)
			}
			exchange("tcp", "198.51.100.8:443", request)
			exchange("udp", "198.51.100.8:9", "a datagram")
			if n := lookups.Load(); n != 3 {
				t.Fatalf("%d lookups after a network change", n)
			}
			if f.whole {
				time.Sleep(miniTailQuiet) // its flows end only after this
			}
			waitMini(t, "every connection to end", func() bool { return m.Stats().ConnectionLifecycle.Stream.Active == 0 })
		})
	}
}
