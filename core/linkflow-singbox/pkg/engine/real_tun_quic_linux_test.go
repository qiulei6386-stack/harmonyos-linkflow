//go:build singbox && with_quic && linux

package engine

import (
	"context"
	"crypto/tls"
	"errors"
	"io"
	"net"
	"net/netip"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	minibox "linkflow.local/mini-box"
	"linkflow.local/mini-box/nodedial"
)

// udpRelay stands for the way to one address of a node, over real sockets. Cut, it swallows everything, as an
// address does that nobody uses any more.
type udpRelay struct {
	front *net.UDPConn
	cut   atomic.Bool
}

func newUDPRelay(t *testing.T, server net.Addr) *udpRelay {
	t.Helper()
	front, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { front.Close() })
	r := &udpRelay{front: front}
	go func() {
		var mu sync.Mutex
		back := map[netip.AddrPort]net.Conn{}
		defer func() {
			for _, c := range back {
				c.Close()
			}
		}()
		b := make([]byte, 65535)
		for {
			n, from, err := front.ReadFromUDPAddrPort(b)
			if err != nil {
				return
			}
			if r.cut.Load() {
				continue
			}
			mu.Lock()
			c := back[from]
			mu.Unlock()
			if c == nil {
				if c, err = net.Dial("udp", server.String()); err != nil {
					return
				}
				back[from] = c
				go func() {
					b := make([]byte, 65535)
					for {
						n, err := c.Read(b)
						if err != nil {
							return
						}
						if !r.cut.Load() {
							_, _ = front.WriteToUDPAddrPort(b[:n], from)
						}
					}
				}()
			}
			_, _ = c.Write(b[:n])
		}
	}()
	return r
}

// addressedSocket is a real socket to a relay that says it is connected to the address the relay stands for.
type addressedSocket struct {
	*net.UDPConn
	remote net.Addr
}

func (s *addressedSocket) RemoteAddr() net.Addr { return s.remote }

// The same path as TestRealTunThroughNamedNodes for the protocols that share one QUIC connection: the kernel's
// flows meet on it, it follows the node to another address, and it changes with the network.
func TestRealTunThroughNamedQUICNodes(t *testing.T) {
	requireRealTun(t)
	for _, config := range []quicNodeConfig{quicNodeConfigs()[1], quicNodeConfigs()[3]} {
		t.Run(config.name, func(t *testing.T) {
			miniTestProtector(t, func(int) int32 { return 0 })
			fd, ip := realTun(t)
			ip("link", "set", "lo", "up")
			ip("route", "add", "198.51.100.8/32", "dev", "lf-test0")
			socket, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
			if err != nil {
				t.Fatal(err)
			}
			defer socket.Close()
			certificate, pool := testCertificate(t, "tls.example.test")
			config.serve(t, t.Context(), socket, quicServerTLS{&miniQUICTLS{config: &tls.Config{Certificates: []tls.Certificate{certificate}}}}, &nodeService{}, 0)
			first, second := newUDPRelay(t, socket.LocalAddr()), newUDPRelay(t, socket.LocalAddr())
			var lookups, sockets atomic.Int32
			var address atomic.Value
			address.Store("203.0.113.21")
			nodes, err := nodedial.New(netip.MustParseAddrPort("192.0.2.3:53"), func(ctx context.Context, network, target string) (net.Conn, error) {
				relay := first
				switch target {
				case "192.0.2.3:53":
					lookups.Add(1)
					client, resolver := net.Pipe()
					go serveRoutedUDPDNS(resolver, netip.MustParseAddr(address.Load().(string)))
					return client, nil
				case "203.0.113.21:443":
				case "203.0.113.22:443":
					relay = second
				default:
					return nil, errors.New("nothing is there")
				}
				sockets.Add(1)
				conn, err := net.Dial(network, relay.front.LocalAddr().String())
				if err != nil {
					return nil, err
				}
				return &addressedSocket{conn.(*net.UDPConn), net.UDPAddrFromAddrPort(netip.MustParseAddrPort(target))}, nil
			})
			if err != nil {
				t.Fatal(err)
			}
			x := config.client
			server, _ := parseMiniServer("node.example.test", 443)
			x.Hysteria2.Server, x.Hysteria2.ServerName = server, "tls.example.test"
			x.TUIC.Server, x.TUIC.ServerName = server, "tls.example.test"
			links := &miniNodeLinks{dial: nodes.DialContext, names: nodes}
			proxy, err := links.outbound(x, pool)
			if err != nil {
				t.Fatal(err)
			}
			direct := func(context.Context, string, string) (net.Conn, error) {
				t.Error("a proxied flow went direct")
				return nil, minibox.ErrOutbound
			}
			inst, err := startMiniLinked(StartParams{TunFd: fd}, routedMiniSpec(t, testPlan()), minibox.Outbounds{Proxy: proxy, Direct: direct}, nil, links)
			if err != nil {
				t.Fatal(err)
			}
			defer inst.Stop()
			exchange := func(network, target, text string, limit time.Duration) time.Duration {
				t.Helper()
				start := time.Now()
				c, err := net.DialTimeout(network, target, 3*time.Second)
				if err != nil {
					t.Fatal(err)
				}
				defer c.Close()
				_ = c.SetDeadline(time.Now().Add(limit))
				if _, err = c.Write([]byte(text)); err != nil {
					t.Fatal(err)
				}
				got := make([]byte, len(text))
				if _, err = io.ReadFull(c, got); err != nil || string(got) != text {
					t.Fatalf("%s through the node: %q %v", network, got, err)
				}
				return time.Since(start)
			}
			expect := func(what string, wantLookups, wantSockets int32) {
				t.Helper()
				if l, s := lookups.Load(), sockets.Load(); l != wantLookups || s != wantSockets {
					t.Fatalf("%s: %d lookups and %d connections, want %d and %d", what, l, s, wantLookups, wantSockets)
				}
			}
			request := "GET / HTTP/1.1\r\nHost: www.example.com\r\n\r\n"
			for range 3 {
				exchange("tcp", "198.51.100.8:443", request, 5*time.Second)
				exchange("udp", "198.51.100.8:9", "a datagram", 5*time.Second)
			}
			expect("on one network", 1, 1)

			// The node moves while its old address is remembered and its connection is in use.
			address.Store("203.0.113.22")
			first.cut.Store(true)
			if c, err := net.DialTimeout("tcp", "198.51.100.8:443", 3*time.Second); err == nil {
				_, _ = c.Write([]byte(request)) // meets the dead connection, and is what shows that it is dead
				defer c.Close()
			}
			time.Sleep(miniQUICMaxUnanswered + time.Second)
			took := exchange("tcp", "198.51.100.8:443", request, 9*time.Second)
			t.Logf("found the node's new address in %v", took.Round(10*time.Millisecond))
			expect("after the node moved", 2, 3)

			if _, _, err = inst.(*miniInstance).ApplyNetworkUpdate(NetworkUpdate{Bearer: "CELLULAR", IfaceName: "r0", NetID: 9, Available: true}); err != nil {
				t.Fatal(err)
			}
			exchange("tcp", "198.51.100.8:443", request, 5*time.Second)
			exchange("udp", "198.51.100.8:9", "a datagram", 5*time.Second)
			expect("after a network change", 3, 4)
			if _, _, err = inst.(*miniInstance).ApplyNetworkUpdate(NetworkUpdate{SoftResetOnly: true}); err != nil {
				t.Fatal(err)
			}
			exchange("tcp", "198.51.100.8:443", request, 5*time.Second)
			expect("after new DNS servers on the same network", 3, 4)
			_ = inst.Stop()
			if q := links.quic[0]; !q.closed || len(q.sessions) != 0 {
				t.Fatal("a connection outlived the session")
			}
		})
	}
}
