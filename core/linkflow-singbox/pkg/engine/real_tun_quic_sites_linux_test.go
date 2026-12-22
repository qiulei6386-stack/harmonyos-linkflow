//go:build singbox && with_quic && linux

package engine

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"io"
	"net"
	"sync"
	"testing"
	"time"

	qtls "github.com/sagernet/sing-quic"

	minibox "linkflow.local/mini-box"
)

// A real QUIC client on the kernel's network stack, a real TUN, the engine and a real QUIC server. The two sites
// have the wrong address for their name: the proxied service a domestic one, the domestic site a foreign one.
// Then the phone changes networks in the middle of both connections, which only the server can notice.
func TestRealTunQUICSitesByName(t *testing.T) {
	requireRealTun(t)
	designated := testPlan()
	designated["policy"], designated["fallback"], designated["block_unnamed_direct_quic"] = "designated_only", "direct", true
	for name, plan := range map[string]map[string]any{"overseas": testPlan(), "designated": designated} {
		t.Run(name, func(t *testing.T) {
			miniTestProtector(t, func(int) int32 { return 0 })
			fd, ip := realTun(t)
			ip("link", "set", "lo", "up")
			type site struct {
				name, address, exit string
				roots               *x509.CertPool
				stream              io.ReadWriteCloser
				deadline            func(time.Time) error
			}
			sites := []*site{
				{name: "www.youtube.com", address: "114.114.114.114:443", exit: "proxy"},
				{name: "www.bilibili.com", address: "203.0.113.80:443", exit: "direct"},
			}
			config := &tls.Config{NextProtos: []string{"h3"}}
			for _, s := range sites {
				host, _, _ := net.SplitHostPort(s.address)
				ip("route", "add", host+"/32", "dev", "lf-test0")
				var certificate tls.Certificate
				certificate, s.roots = testCertificate(t, s.name)
				config.Certificates = append(config.Certificates, certificate)
			}
			socket, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
			if err != nil {
				t.Fatal(err)
			}
			defer socket.Close()
			server, err := qtls.Listen(socket, quicServerTLS{&miniQUICTLS{config: config}}, nil)
			if err != nil {
				t.Fatal(err)
			}
			defer server.Close()
			go func() {
				for {
					conn, err := server.Accept(t.Context())
					if err != nil {
						return
					}
					go func() {
						for {
							stream, err := conn.AcceptStream(t.Context())
							if err != nil {
								return
							}
							go func() { _, _ = io.Copy(stream, stream) }()
						}
					}()
				}
			}()

			var mu sync.Mutex
			dials := map[miniDial]int{}
			outlet := func(exit string) minibox.DialFunc {
				return func(_ context.Context, network, address string) (net.Conn, error) {
					mu.Lock()
					dials[miniDial{exit, network, address}]++
					mu.Unlock()
					return net.Dial(network, socket.LocalAddr().String())
				}
			}
			inst, err := startMiniInstance(StartParams{TunFd: fd}, routedMiniSpec(t, plan), minibox.Outbounds{Proxy: outlet("proxy"), Direct: outlet("direct")}, nil)
			if err != nil {
				t.Fatal(err)
			}
			defer inst.Stop()
			echo := func(s *site, text string) {
				t.Helper()
				_ = s.deadline(time.Now().Add(10 * time.Second))
				if _, err := s.stream.Write([]byte(text)); err != nil {
					t.Fatalf("%s: %v", s.name, err)
				}
				got := make([]byte, len(text))
				if _, err := io.ReadFull(s.stream, got); err != nil || string(got) != text {
					t.Fatalf("%s answered %q, %v", s.name, got, err)
				}
			}
			expect := func(when string, each int) {
				t.Helper()
				mu.Lock()
				defer mu.Unlock()
				for _, s := range sites {
					if n := dials[miniDial{s.exit, "udp", s.address}]; n != each {
						t.Errorf("%s: %s was dialed %d times through %s, want %d", when, s.name, n, s.exit, each)
					}
				}
				if len(dials) != len(sites) {
					t.Fatalf("%s: dialed %v", when, dials)
				}
			}
			for _, s := range sites {
				socket, err := net.Dial("udp", s.address)
				if err != nil {
					t.Fatal(err)
				}
				defer socket.Close()
				ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
				conn, err := qtls.Dial(ctx, socket, newMiniQUICTLS(s.name, "h3", s.roots), nil)
				cancel()
				if err != nil {
					t.Fatalf("%s: %v (dialed %v)", s.name, err, dials)
				}
				defer conn.CloseWithError(0, "")
				stream, err := conn.OpenStreamSync(t.Context())
				if err != nil {
					t.Fatal(err)
				}
				s.stream, s.deadline = stream, stream.SetDeadline
				echo(s, "on the first network")
			}
			expect("on the first network", 1)
			if _, _, err = inst.(*miniInstance).ApplyNetworkUpdate(NetworkUpdate{Bearer: "CELLULAR", IfaceName: "r0", NetID: 9, Available: true}); err != nil {
				t.Fatal(err)
			}
			for _, s := range sites {
				start := time.Now()
				echo(s, "the same connection on another network")
				t.Logf("%s went on after %v", s.name, time.Since(start).Round(time.Millisecond))
			}
			expect("on another network", 2)
			if r := inst.(*miniInstance).Stats().Routing; r == nil || *r != (RoutingDecisionCounts{Named: 4}) {
				t.Errorf("decisions %+v", r)
			}
		})
	}
}
