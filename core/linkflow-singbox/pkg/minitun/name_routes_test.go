//go:build singbox

package minitun

import (
	"context"
	"encoding/binary"
	"io"
	"net"
	"net/netip"
	"strings"
	"testing"
	"time"

	"github.com/sagernet/gvisor/pkg/tcpip/header"

	box "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
	"linkflow.local/mini-box/sniff/snifftest"
)

// Every kind of browser request through a real gVisor stack and the engine: a site of a proxied service, a
// domestic one and one no rule lists, at an address the rules call domestic and at another, with and without
// encrypted_client_hello, over TCP and QUIC, in both plans, and with the site's DNS seen by this engine or not
// (a browser may ask a resolver of its own). All of them must leave by the exit their name belongs to.
func TestBrowserRequestsLeaveByTheirName(t *testing.T) {
	type tally struct{ total, right, refused, leaked int }
	sums := map[string]*tally{}
	kinds := []string{"TCP", "TCP ECH", "QUIC", "QUIC ECH"}
	for _, kind := range kinds {
		sums[kind] = &tally{}
	}
	for _, fallback := range []policy.Action{policy.Direct, policy.Proxy} {
		for _, site := range []string{"media.service.test", "www.domestic.test", "www.unlisted.test"} {
			for _, domestic := range []bool{false, true} {
				for _, asked := range []bool{false, true} {
					for _, kind := range kinds {
						want := policy.Direct
						if site == "media.service.test" || site == "www.unlisted.test" && fallback == policy.Proxy && !domestic {
							want = policy.Proxy
						}
						got := browserRequest(t, fallback, site, domestic, asked, kind)
						sum := sums[kind]
						sum.total++
						switch {
						case got.Action == want:
							sum.right++
							continue
						case got.Refused:
							sum.refused++
						case want == policy.Proxy:
							sum.leaked++
						}
						t.Errorf("%s %s, domestic address %v, DNS seen %v, fallback %s: %s (by %s), want %s",
							kind, site, domestic, asked, fallback, got.Action, got.Origin, want)
					}
				}
			}
		}
	}
	for _, kind := range kinds {
		s := sums[kind]
		t.Logf("SUMMARY|%s|%d|%d|%d|%d", kind, s.total, s.right, s.refused, s.leaked)
	}
}

func browserRequest(t *testing.T, fallback policy.Action, site string, domestic, asked bool, kind string) box.Decision {
	t.Helper()
	server := netip.MustParseAddr("192.0.2.2")
	rules := []policy.Rule{
		{Action: policy.Proxy, Suffixes: []string{"service.test"}},
		{Action: policy.Direct, Suffixes: []string{"domestic.test"}},
	}
	if domestic {
		rules = append(rules, policy.Rule{Action: policy.Direct, CIDRs: []string{server.String() + "/32"}})
	}
	outlet := func(context.Context, string, string) (net.Conn, error) {
		a, b := net.Pipe()
		go func() { _, _ = io.Copy(io.Discard, b); b.Close() }()
		return a, nil
	}
	resolver := func(stream bool) box.DialFunc {
		return func(ctx context.Context, network, target string) (net.Conn, error) {
			if !strings.HasSuffix(target, ":53") {
				return outlet(ctx, network, target)
			}
			a, b := net.Pipe()
			go answerWith(b, server, stream)
			return a, nil
		}
	}
	decisions := make(chan box.Decision, 4)
	// Each plan with the option the app gives it (engine.miniConfig).
	e, err := box.Open(box.Config{Default: fallback, Rules: rules,
		BlockUnnamedDirectQUIC: fallback == policy.Direct, RequeryDomesticAnswers: fallback == policy.Proxy,
		ProxyDNS: netip.MustParseAddrPort("192.0.2.53:53"), DirectDNS: netip.MustParseAddrPort("192.0.2.54:53"),
		Observe: func(d box.Decision) { decisions <- d },
	}, box.Outbounds{Direct: resolver(false), Proxy: resolver(true)})
	if err != nil {
		t.Fatal(err)
	}
	defer e.Close()
	if asked {
		q := []byte{0x42, 0x42, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0}
		for label := range strings.SplitSeq(site, ".") {
			q = append(append(q, byte(len(label))), label...)
		}
		if _, err := e.ExchangeDNS(t.Context(), append(q, 0, 0, 1, 0, 1)); err != nil {
			t.Fatal(err)
		}
	}
	out := make(chan []byte, 64)
	s, err := openNamed(e, func(p []byte) error {
		select {
		case out <- append([]byte(nil), p...):
		default:
		}
		return nil
	})
	if err != nil {
		t.Fatal(err)
	}
	defer s.Close()
	hello := snifftest.Hello(site, strings.HasSuffix(kind, "ECH"), 1100)
	if strings.HasPrefix(kind, "QUIC") {
		for _, d := range snifftest.Flight(snifftest.V1, []byte{1, 2, 3, 4, 5, 6, 7, 8}, hello) {
			inject(t, s, datagram(false, 443, d))
		}
	} else {
		seq, ack := openStream(t, s, out, 443)
		inject(t, s, segment(443, seq, ack, header.TCPFlagAck|header.TCPFlagPsh, string(snifftest.Record(hello))))
	}
	select {
	case d := <-decisions:
		return d
	case <-time.After(5 * time.Second):
		t.Fatalf("%s %s: no decision", kind, site)
		return box.Decision{}
	}
}

// answerWith answers every query with one A record for addr.
func answerWith(c net.Conn, addr netip.Addr, stream bool) {
	defer c.Close()
	b := make([]byte, 1500)
	for {
		head := 0
		if stream {
			head = 2
			if _, err := io.ReadFull(c, b[:2]); err != nil {
				return
			}
			if _, err := io.ReadFull(c, b[2:2+int(binary.BigEndian.Uint16(b))]); err != nil {
				return
			}
		}
		n := head + int(binary.BigEndian.Uint16(b))
		if !stream {
			var err error
			if n, err = c.Read(b); err != nil {
				return
			}
		}
		end := head + 12 // the question ends after its name, type and class
		for b[end] != 0 {
			end += 1 + int(b[end])
		}
		end += 5
		if end > n {
			return
		}
		reply := append([]byte(nil), b[:end]...)
		reply[head+2], reply[head+3] = 0x81, 0x80
		copy(reply[head+6:], []byte{0, 1, 0, 0, 0, 0})
		ip := addr.As4()
		reply = append(reply, 0xc0, 12, 0, 1, 0, 1, 0, 0, 1, 0, 0, 4, ip[0], ip[1], ip[2], ip[3])
		if stream {
			binary.BigEndian.PutUint16(reply, uint16(len(reply)-2))
		}
		if _, err := c.Write(reply); err != nil {
			return
		}
	}
}
