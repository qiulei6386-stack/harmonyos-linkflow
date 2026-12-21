//go:build singbox

package minitun

import (
	"context"
	"io"
	"net"
	"net/netip"
	"sync/atomic"
	"testing"
	"time"

	"github.com/sagernet/gvisor/pkg/tcpip/header"
	box "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
)

// An actual gVisor stream, two memory outlets and no DNS association.
// A premature address-only dial would take the direct fallback.
func TestPrefixPacketDelayedService(t *testing.T) {
	for _, tc := range []struct{ label, tail, want string }{
		{"designated", prefixTail, "proxy"},
		{"ordinary", "ver.example\r\n\r\n", "direct"},
	} {
		t.Run(tc.label, func(t *testing.T) {
			a, b := net.Pipe()
			defer a.Close()
			defer b.Close()
			dials := make(chan string, 3)
			outlet := func(label string) box.DialFunc {
				return func(_ context.Context, n, dst string) (net.Conn, error) {
					if n != "tcp" || dst != "192.0.2.2:443" {
						t.Error("unexpected destination")
					}
					dials <- label
					return a, nil
				}
			}
			e, err := box.Open(box.Config{Default: policy.Direct, Rules: []policy.Rule{{Action: policy.Proxy, Suffixes: []string{"service.test"}}}},
				box.Outbounds{Direct: outlet("direct"), Proxy: outlet("proxy")})
			if err != nil {
				t.Fatal(err)
			}
			defer e.Close()
			s, out := namedFixture(t, e.DialFlow)
			defer s.Close()
			seq, ack := openStream(t, s, out, 443)
			send := func(part string) {
				inject(t, s, segment(443, seq, ack, header.TCPFlagAck|header.TCPFlagPsh, part))
				seq += uint32(len(part))
			}
			send(prefixHead)
			select {
			case got := <-dials:
				t.Fatalf("dialed %s before complete name", got)
			case <-time.After(sniffWait + 100*time.Millisecond):
			}
			send(tc.tail)
			select {
			case got := <-dials:
				if got != tc.want {
					t.Fatalf("dialed %s, want %s", got, tc.want)
				}
			case <-time.After(3 * time.Second):
				t.Fatal("no dial after final segment")
			}
			_ = b.SetReadDeadline(time.Now().Add(2 * time.Second))
			data := make([]byte, len(prefixHead+tc.tail))
			if _, err := io.ReadFull(b, data); err != nil || string(data) != prefixHead+tc.tail {
				t.Error("replay changed client bytes")
			}
			if err := s.Close(); err != nil {
				t.Fatal(err)
			}
			if st := e.Stats(); st.Opened != 1 || st.Active != 0 || st.Pending != 0 || len(dials) != 0 || s.active != 0 {
				t.Errorf("unexpected flow counts %+v", st)
			}
		})
	}
}

func TestPrefixPacketRetirement(t *testing.T) {
	var calls atomic.Int32
	s, out := namedFixture(t, func(context.Context, string, netip.AddrPort, string) (net.Conn, error) {
		calls.Add(1)
		return nil, net.ErrClosed
	})
	seq, ack := openStream(t, s, out, 443)
	inject(t, s, segment(443, seq, ack, header.TCPFlagAck|header.TCPFlagPsh, prefixHead))
	// The peer received the incomplete header. Closing the retiring stack
	// must interrupt its read without admitting an address-only stream.
	p := receive(t, out)
	if len(p) < 40 || header.TCP(p[20:]).AckNumber() != seq+uint32(len(prefixHead)) {
		t.Fatal("expected ACK of first segment")
	}
	start := time.Now()
	if err := s.Close(); err != nil {
		t.Fatal(err)
	}
	t.Logf("retirement=%v calls=%d remaining=%d", time.Since(start), calls.Load(), s.active)
	if calls.Load() != 0 || s.active != 0 {
		t.Error("retired packet stream dialed or remained active")
	}
}
