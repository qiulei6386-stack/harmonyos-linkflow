//go:build singbox

package minitun

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/netip"
	"testing"
	"time"

	"github.com/sagernet/gvisor/pkg/tcpip/header"
	box "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
)

// Client packets enter gVisor. Both outlets and the DNS server are pipes.
// All cases deliberately share a single address in TEST-NET-1.
func TestSmartRoutePacketPath(t *testing.T) {
	for _, tc := range []struct {
		name, host, expected string
		legacy, udp          bool
	}{
		{"named-service", "media.service.test", "proxy", false, false},
		{"named-domestic", "local.example", "direct", false, false},
		{"named-transport-opaque", "", "proxy", false, true},
		{"legacy-transport-opaque", "", "proxy", true, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			type opened struct {
				exit, network, addr string
				server              net.Conn
			}
			dials := make(chan opened, 4)
			q := []byte{0x01, 0x02, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 7, 's', 'e', 'r', 'v', 'i', 'c', 'e', 4, 't', 'e', 's', 't', 0, 0, 1, 0, 1}
			resp := append(bytes.Clone(q), 0xc0, 12, 0, 1, 0, 1, 0, 0, 3, 0, 0, 4, 192, 0, 2, 2)
			resp[2] |= 0x80
			resp[7] = 1
			dns := netip.MustParseAddrPort("192.0.2.53:53")
			outlet := func(exit string) box.DialFunc {
				return func(_ context.Context, n, dst string) (net.Conn, error) {
					a, b := net.Pipe()
					if dst == dns.String() && exit == "proxy" && n == "tcp" {
						go func() {
							defer b.Close()
							data := make([]byte, len(q)+2)
							// A shared resolver stream assigns its own transaction ID.
							// Check the length and every other byte, then echo that ID.
							// The packet returned to the client must still match resp.
							if _, err := io.ReadFull(b, data); err != nil || int(binary.BigEndian.Uint16(data)) != len(q) || !bytes.Equal(data[4:], q[2:]) {
								return
							}
							binary.BigEndian.PutUint16(data, uint16(len(resp)))
							_, _ = b.Write(append(data[:4], resp[2:]...))
						}()
					} else {
						dials <- opened{exit, n, dst, b}
					}
					return a, nil
				}
			}
			e, err := box.Open(box.Config{Default: policy.Direct,
				Rules:                  []policy.Rule{{Action: policy.Proxy, Suffixes: []string{"service.test"}}},
				BlockUnnamedDirectQUIC: true, ProxyDNS: dns,
			}, box.Outbounds{Direct: outlet("direct"), Proxy: outlet("proxy")})
			if err != nil {
				t.Fatal(err)
			}
			defer e.Close()
			out := make(chan []byte, 64)
			emit := func(p []byte) error {
				select {
				case out <- bytes.Clone(p):
					return nil
				default:
					return errors.New("test output full")
				}
			}
			var s *Stack
			if tc.legacy {
				s, err = New(1500, e.DialContext, e.ExchangeDNS, emit)
			} else {
				s, err = NewNamed(1500, e.DialFlow, e.ExchangeDNS, emit)
			}
			if err != nil {
				t.Fatal(err)
			}
			defer s.Close()
			inject(t, s, datagram(false, 53, q))
			if reply := receive(t, out); len(reply) < 28 || !bytes.Equal(reply[28:], resp) {
				t.Fatal("DNS round trip")
			}
			wantNetwork, payload := "udp", "opaque"
			if tc.udp {
				inject(t, s, datagram(false, 443, []byte(payload)))
			} else {
				wantNetwork = "tcp"
				seq, ack := openStream(t, s, out, 443)
				payload = "GET / HTTP/1.1\r\nHost: " + tc.host + "\r\n\r\n"
				for _, piece := range []string{payload[:23], payload[23:]} {
					inject(t, s, segment(443, seq, ack, header.TCPFlagAck|header.TCPFlagPsh, piece))
					seq += uint32(len(piece))
				}
			}
			select {
			case got := <-dials:
				defer got.server.Close()
				if got.exit != tc.expected || got.addr != "192.0.2.2:443" || got.network != wantNetwork {
					t.Fatalf("dial %s %s %s", got.exit, got.network, got.addr)
				}
				_ = got.server.SetReadDeadline(time.Now().Add(2 * time.Second))
				b := make([]byte, len(payload))
				if _, err := io.ReadFull(got.server, b); err != nil || string(b) != payload {
					t.Fatalf("replay error %v", err)
				}
			case <-time.After(3 * time.Second):
				t.Fatal("no outbound")
			}
			if err := s.Close(); err != nil {
				t.Fatal(err)
			}
			// The stack owns the client flow. The engine owns the shared DNS
			// socket and can still be closing it asynchronously after EOF.
			if st := e.Stats(); st.Opened != 2 || st.Active != st.SharedDNS || st.Pending != 0 || len(dials) != 0 {
				t.Fatalf("expected one resolver and one released client flow %+v", st)
			}
			e.ResetDNS()
			if st := e.Stats(); st.Active != 0 || st.Pending != 0 || len(dials) != 0 {
				t.Fatalf("unreleased or duplicate flow %+v", st)
			}
		})
	}
}
