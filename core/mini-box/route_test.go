package minibox_test

import (
	"context"
	"crypto/tls"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/netip"
	"strings"
	"sync"
	"testing"
	"time"

	box "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
	"linkflow.local/mini-box/sniff"
)

// Smart routing is accepted on what was actually dialed: the fake outbounds below record every dial,
// the fake resolvers answer from a synthetic zone. Names are only names here; nothing leaves the
// process. Addresses come from the documentation ranges; 203.0.113.0/24 and 2001:db8:cc00::/40 play
// the domestic address list.

var (
	routeDirectDNS = netip.MustParseAddrPort("192.0.2.53:53")
	routeProxyDNS  = netip.MustParseAddrPort("198.51.100.53:53")
)

// smartRules follows the order LinkFlow gives sing-box: user exceptions, private and LAN, services,
// domestic names, domestic addresses. The fallback is the policy's own.
func smartRules() []policy.Rule {
	return []policy.Rule{
		{Action: policy.Direct, Domains: []string{"translate.google.com"}},
		{Action: policy.Direct, Suffixes: []string{"bank.example"}},
		{Action: policy.Proxy, Domains: []string{"forced.bilibili.com"}},
		{Action: policy.Proxy, Suffixes: []string{"overseas.qq.com"}},
		{Action: policy.Direct, CIDRs: []string{"10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "fc00::/7", "fe80::/10"}},
		{Action: policy.Direct, Suffixes: []string{"lan", "local", "home.arpa"}},
		{Action: policy.Proxy, Suffixes: []string{"google.com", "googleapis.com", "gstatic.com", "youtube.com",
			"googlevideo.com", "ytimg.com", "chatgpt.com", "openai.com", "oaistatic.com"}},
		{Action: policy.Direct, Suffixes: []string{"cn", "bilibili.com", "qq.com", "taobao.com"}},
		{Action: policy.Direct, CIDRs: []string{"203.0.113.0/24", "2001:db8:cc00::/40"}},
	}
}

var routeZone = map[string][]netip.Addr{
	"www.google.com":      {netip.MustParseAddr("203.0.113.10")},
	"rr1.googlevideo.com": {netip.MustParseAddr("192.0.2.80"), netip.MustParseAddr("2001:db8:cc00::77")},
	"chatgpt.com":         {netip.MustParseAddr("203.0.113.99")},
	"www.bilibili.com":    {netip.MustParseAddr("203.0.113.20")},
	"static.bilibili.com": {netip.MustParseAddr("203.0.113.99")},
	"www.qq.com":          {netip.MustParseAddr("2001:db8:cc00::5")},
	"corp.openai.com":     {netip.MustParseAddr("10.1.2.3")}, // a split-horizon answer
	"late.openai.com":     {netip.MustParseAddr("203.0.113.77")},
}

type dialRecord struct {
	outbound, network, address string
}

// routeWire is the fake world behind the engine's two outbounds.
type routeWire struct {
	mu        sync.Mutex
	dials     []dialRecord
	failProxy bool          // the proxy refuses flows (not its resolver)
	hold      chan struct{} // when set, the proxy resolver answers only after it is closed
	asked     chan string   // when set, receives every name a resolver was asked
}

func (w *routeWire) outbound(name string) box.DialFunc {
	return func(ctx context.Context, network, address string) (net.Conn, error) {
		w.mu.Lock()
		w.dials = append(w.dials, dialRecord{name, network, address})
		fail, hold, asked := w.failProxy, w.hold, w.asked
		w.mu.Unlock()
		resolver := address == routeDirectDNS.String() || address == routeProxyDNS.String()
		if name == "proxy" && fail && !resolver {
			return nil, errors.New("synthetic: node unreachable")
		}
		if address != routeProxyDNS.String() {
			hold = nil
		}
		local, remote := net.Pipe()
		if resolver {
			go serveZone(remote, network == "tcp", hold, asked)
		} else {
			go func() {
				io.Copy(io.Discard, remote)
				remote.Close()
			}()
		}
		return local, nil
	}
}

func (w *routeWire) snapshot() []dialRecord {
	w.mu.Lock()
	defer w.mu.Unlock()
	return append([]dialRecord(nil), w.dials...)
}

// serveZone answers one DNS query from routeZone, as a UDP datagram or a TCP frame.
func serveZone(c net.Conn, stream bool, hold chan struct{}, asked chan string) {
	defer c.Close()
	var query []byte
	if stream {
		var size [2]byte
		if _, err := io.ReadFull(c, size[:]); err != nil {
			return
		}
		query = make([]byte, binary.BigEndian.Uint16(size[:]))
		if _, err := io.ReadFull(c, query); err != nil {
			return
		}
	} else {
		buf := make([]byte, 1500)
		n, err := c.Read(buf)
		if err != nil {
			return
		}
		query = buf[:n]
	}
	name, qtype, end, ok := questionOf(query)
	if !ok {
		return
	}
	if asked != nil {
		select {
		case asked <- name:
		default:
		}
	}
	if hold != nil {
		<-hold
	}
	reply := zoneReply(query[:end], name, qtype)
	if stream {
		reply = append(binary.BigEndian.AppendUint16(nil, uint16(len(reply))), reply...)
	}
	c.Write(reply)
}

func questionOf(q []byte) (string, uint16, int, bool) {
	if len(q) < 12 {
		return "", 0, 0, false
	}
	var labels []string
	off := 12
	for off < len(q) && q[off] != 0 {
		n := int(q[off])
		if n > 63 || off+1+n > len(q) {
			return "", 0, 0, false
		}
		labels = append(labels, strings.ToLower(string(q[off+1:off+1+n])))
		off += 1 + n
	}
	if off+5 > len(q) {
		return "", 0, 0, false
	}
	return strings.Join(labels, "."), binary.BigEndian.Uint16(q[off+1:]), off + 5, true
}

// zoneReply answers the question in head (header and question of the query) from routeZone.
func zoneReply(head []byte, name string, qtype uint16) []byte {
	reply := append([]byte{}, head...)
	reply[2], reply[3] = 0x81, 0x80 // response, recursion desired and available, NOERROR
	reply[10], reply[11] = 0, 0     // the query's OPT record is not echoed
	count := 0
	if qtype == 65 {
		if record := serviceRecord(routeZone[name]); len(routeZone[name]) != 0 {
			reply = append(reply, 0xc0, 12, 0, 65, 0, 1, 0, 0, 0, 30, 0, byte(len(record)))
			reply = append(reply, record...)
			count++
		}
	}
	for _, a := range routeZone[name] {
		if (qtype != 1 && qtype != 28) || (qtype == 1) != a.Is4() {
			continue
		}
		raw := a.AsSlice()
		reply = append(reply, 0xc0, 12, byte(qtype>>8), byte(qtype), 0, 1, 0, 0, 0, 30, 0, byte(len(raw)))
		reply = append(reply, raw...)
		count++
	}
	binary.BigEndian.PutUint16(reply[6:], uint16(count))
	return reply
}

// serviceRecord is the data of an HTTPS record that names HTTP/2 and the addresses: "1 . alpn=h2 ipv4hint=... ipv6hint=...".
func serviceRecord(addrs []netip.Addr) []byte {
	r := []byte{0, 1, 0, 0, 1, 0, 3, 2, 'h', '2'}
	var four, six []byte
	for _, a := range addrs {
		if a.Is4() {
			four = append(four, a.AsSlice()...)
		} else {
			six = append(six, a.AsSlice()...)
		}
	}
	if len(four) != 0 {
		r = append(append(r, 0, 4, 0, byte(len(four))), four...)
	}
	if len(six) != 0 {
		r = append(append(r, 0, 6, 0, byte(len(six))), six...)
	}
	return r
}

func dnsQuery(name string, qtype uint16) []byte {
	q := []byte{0x42, 0x42, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0}
	for _, label := range strings.Split(name, ".") {
		q = append(q, byte(len(label)))
		q = append(q, label...)
	}
	return append(q, 0, byte(qtype>>8), byte(qtype), 0, 1)
}

// requestName is what package sniff reads from a real Go TLS ClientHello for serverName.
func requestName(t *testing.T, serverName string) string {
	t.Helper()
	client, server := net.Pipe()
	defer server.Close()
	go func() {
		defer client.Close()
		_ = tls.Client(client, &tls.Config{ServerName: serverName, MinVersion: tls.VersionTLS12}).Handshake()
	}()
	if err := server.SetReadDeadline(time.Now().Add(5 * time.Second)); err != nil {
		t.Fatal(err)
	}
	var first []byte
	buf := make([]byte, 4096)
	for {
		n, err := server.Read(buf)
		first = append(first, buf[:n]...)
		if got, st := sniff.Parse(first); st == sniff.Done {
			if got.ECH {
				return ""
			}
			return got.Name
		}
		if err != nil {
			t.Fatal(err)
		}
	}
}

func smartEngine(t *testing.T, w *routeWire, fallback policy.Action, decisions *[]box.Decision) *box.Engine {
	t.Helper()
	return portableEngine(t, box.Config{
		Default: fallback, Rules: smartRules(), DirectDNS: routeDirectDNS, ProxyDNS: routeProxyDNS,
		BlockUnnamedDirectQUIC: fallback == policy.Direct,
		Observe:                func(d box.Decision) { *decisions = append(*decisions, d) },
	}, box.Outbounds{Direct: w.outbound("direct"), Proxy: w.outbound("proxy")})
}

type outcome struct {
	route  string // "direct", "proxy" or "refused"
	origin box.Origin
}

func TestSmartRoutingFollowsTheRequestNotTheAddress(t *testing.T) {
	httpRequest := "GET /feed HTTP/1.1\r\nHost: www.youtube.com\r\nAccept: */*\r\n\r\n"
	httpName, _ := sniff.Parse([]byte(httpRequest))
	cases := []struct {
		label        string
		network, dst string
		name         string
		mustProxy    bool // the request belongs to a service that must use the node
		undetermined bool // nothing tells what the request is
		designated   outcome
		overseas     outcome
	}{
		{"Google, named, on a domestic-listed edge", "tcp", "203.0.113.10:443", requestName(t, "www.google.com"), true, false,
			outcome{"proxy", box.OriginRequest}, outcome{"proxy", box.OriginRequest}},
		{"ChatGPT, named, shared CDN address", "tcp", "203.0.113.99:443", requestName(t, "chatgpt.com"), true, false,
			outcome{"proxy", box.OriginRequest}, outcome{"proxy", box.OriginRequest}},
		{"ChatGPT over QUIC, no name, shared CDN address", "udp", "203.0.113.99:443", "", true, false,
			outcome{"proxy", box.OriginDNS}, outcome{"proxy", box.OriginDNS}},
		{"domestic site on the same shared address", "tcp", "203.0.113.99:443", "static.bilibili.com", false, false,
			outcome{"direct", box.OriginRequest}, outcome{"direct", box.OriginRequest}},
		{"YouTube QUIC, no name, unlisted address", "udp", "192.0.2.80:443", "", true, false,
			outcome{"proxy", box.OriginDNS}, outcome{"proxy", box.OriginAddress}},
		{"YouTube QUIC over IPv6, domestic-listed address", "udp", "[2001:db8:cc00::77]:443", "", true, false,
			outcome{"proxy", box.OriginDNS}, outcome{"proxy", box.OriginDNS}},
		{"YouTube over plain HTTP", "tcp", "192.0.2.82:80", httpName.Name, true, false,
			outcome{"proxy", box.OriginRequest}, outcome{"proxy", box.OriginRequest}},
		{"domestic over IPv6", "tcp", "[2001:db8:cc00::5]:443", "www.qq.com", false, false,
			outcome{"direct", box.OriginRequest}, outcome{"direct", box.OriginRequest}},
		{"domestic", "tcp", "203.0.113.20:443", "www.bilibili.com", false, false,
			outcome{"direct", box.OriginRequest}, outcome{"direct", box.OriginRequest}},
		{"user direct exception inside a service", "tcp", "192.0.2.81:443", "translate.google.com", false, false,
			outcome{"direct", box.OriginRequest}, outcome{"direct", box.OriginRequest}},
		{"user proxy exception inside a domestic site", "tcp", "203.0.113.21:443", "forced.bilibili.com", true, false,
			outcome{"proxy", box.OriginRequest}, outcome{"proxy", box.OriginRequest}},
		{"domestic name on a foreign CDN", "tcp", "192.0.2.60:443", "www.taobao.com", false, false,
			outcome{"direct", box.OriginRequest}, outcome{"direct", box.OriginRequest}},
		{"ECH: only the outer name, shared CDN address", "tcp", "203.0.113.99:443", "", true, false,
			outcome{"proxy", box.OriginDNS}, outcome{"proxy", box.OriginDNS}},
		{"no name, no answer", "tcp", "192.0.2.200:5222", "", false, true,
			outcome{"direct", box.OriginAddress}, outcome{"proxy", box.OriginAddress}},
		{"QUIC after the app's own encrypted DNS", "udp", "192.0.2.150:443", "", false, true,
			outcome{"refused", box.OriginAddress}, outcome{"proxy", box.OriginAddress}},
		{"private address", "tcp", "192.168.1.10:80", "", false, false,
			outcome{"direct", box.OriginAddress}, outcome{"direct", box.OriginAddress}},
		{"proxied name answered with a private address", "tcp", "10.1.2.3:443", "", false, false,
			outcome{"direct", box.OriginAddress}, outcome{"direct", box.OriginAddress}},
		{"local QUIC is never refused", "udp", "192.168.1.20:443", "", false, false,
			outcome{"direct", box.OriginAddress}, outcome{"direct", box.OriginAddress}},
	}
	for _, mode := range []struct {
		name     string
		fallback policy.Action
	}{{"designated only", policy.Direct}, {"domestic direct", policy.Proxy}} {
		t.Run(mode.name, func(t *testing.T) {
			w := &routeWire{}
			var decisions []box.Decision
			e := smartEngine(t, w, mode.fallback, &decisions)
			ctx := context.Background()

			// DNS first, as the apps do: service names through the node's resolver, domestic names
			// through the direct resolver.
			for name, addrs := range routeZone {
				if name == "late.openai.com" {
					continue
				}
				for _, qtype := range []uint16{1, 28} {
					before := len(w.snapshot())
					reply, err := e.ExchangeDNS(ctx, dnsQuery(name, qtype))
					if err != nil {
						t.Fatalf("%s/%d: %v", name, qtype, err)
					}
					dials := w.snapshot()
					if len(dials) != before+1 {
						t.Fatalf("%s/%d: %d resolver dials", name, qtype, len(dials)-before)
					}
					want := dialRecord{"direct", "udp", routeDirectDNS.String()}
					if strings.Contains(name, "google") || strings.Contains(name, "openai") || strings.Contains(name, "chatgpt") {
						want = dialRecord{"proxy", "tcp", routeProxyDNS.String()}
					}
					if dials[before] != want {
						t.Fatalf("%s/%d resolved via %+v, want %+v", name, qtype, dials[before], want)
					}
					answers := 0
					for _, a := range addrs {
						if (qtype == 1) == a.Is4() {
							answers++
						}
					}
					if got := int(binary.BigEndian.Uint16(reply[6:])); got != answers {
						t.Fatalf("%s/%d: %d answers, want %d", name, qtype, got, answers)
					}
				}
			}

			var correct, wrong, unknown, failed int
			for _, c := range cases {
				want := c.designated
				if mode.fallback == policy.Proxy {
					want = c.overseas
				}
				before := len(w.snapshot())
				decided := len(decisions)
				conn, err := e.DialFlow(ctx, c.network, netip.MustParseAddrPort(c.dst), c.name)
				dials := w.snapshot()
				got := "failed"
				switch {
				case err == nil && len(dials) == before+1:
					got = dials[before].outbound
					if dials[before].address != netip.MustParseAddrPort(c.dst).String() {
						t.Errorf("%s: dialed %s instead of the original address", c.label, dials[before].address)
					}
					conn.Close()
				case errors.Is(err, box.ErrBlocked) && len(dials) == before:
					got = "refused"
				}
				if len(decisions) != decided+1 {
					t.Fatalf("%s: %d decisions reported", c.label, len(decisions)-decided)
				}
				d := decisions[decided]
				switch {
				case got == "failed":
					failed++
				case c.undetermined:
					unknown++
				case got == want.route:
					correct++
				default:
					wrong++
				}
				if got != want.route || d.Origin != want.origin {
					t.Errorf("%s: %s via %s, want %s via %s", c.label, got, d.Origin, want.route, want.origin)
				}
				if c.mustProxy && got == "direct" {
					t.Errorf("%s: a request that must use the node went direct", c.label)
				}
				if c.undetermined && d.Origin != box.OriginAddress {
					t.Errorf("%s: an undetermined request was not marked as such (%s)", c.label, d.Origin)
				}
			}
			t.Logf("%s: correct %d, wrong %d, undetermined %d, failed %d", mode.name, correct, wrong, unknown, failed)
			if wrong != 0 || failed != 0 {
				t.Fatalf("wrong %d, failed %d", wrong, failed)
			}
		})
	}
}

// A node failure never turns into a direct dial, and DNS answers that arrive for an older network are
// neither returned nor remembered; answers learned before a network change still keep the proxy.
func TestSmartRoutingFailureAndLateAnswers(t *testing.T) {
	ctx := context.Background()
	w := &routeWire{}
	var decisions []box.Decision
	e := smartEngine(t, w, policy.Direct, &decisions)

	w.mu.Lock()
	w.failProxy = true
	w.mu.Unlock()
	if _, err := e.DialFlow(ctx, "tcp", netip.MustParseAddrPort("203.0.113.10:443"), "www.google.com"); err == nil {
		t.Fatal("the node failed but the flow was admitted")
	}
	for _, d := range w.snapshot() {
		if d.outbound == "direct" {
			t.Fatalf("a failed node fell back to direct: %+v", d)
		}
	}
	w.mu.Lock()
	w.failProxy = false
	w.mu.Unlock()

	if _, err := e.ExchangeDNS(ctx, dnsQuery("chatgpt.com", 1)); err != nil {
		t.Fatal(err)
	}
	w.mu.Lock()
	w.hold, w.asked = make(chan struct{}), make(chan string, 4)
	hold, asked := w.hold, w.asked
	w.mu.Unlock()
	done := make(chan error, 1)
	go func() {
		_, err := e.ExchangeDNS(ctx, dnsQuery("late.openai.com", 1))
		done <- err
	}()
	select {
	case name := <-asked:
		if name != "late.openai.com" {
			t.Fatalf("asked %q", name)
		}
	case <-time.After(5 * time.Second):
		t.Fatal("the resolver was never asked")
	}
	if err := e.UpdateNetwork("synthetic-next", true); err != nil {
		t.Fatal(err)
	}
	close(hold)
	select {
	case err := <-done:
		if err == nil {
			t.Fatal("an answer from the old network was returned")
		}
	case <-time.After(5 * time.Second):
		t.Fatal("the old query did not end")
	}

	for _, c := range []struct {
		dst  string
		want policy.Action
		kept bool
	}{
		{"203.0.113.77:443", policy.Direct, false}, // the late answer was not learned
		{"203.0.113.99:443", policy.Proxy, true},   // learned before the change, still kept
	} {
		decided := len(decisions)
		conn, err := e.DialFlow(ctx, "tcp", netip.MustParseAddrPort(c.dst), "")
		if err != nil {
			t.Fatal(err)
		}
		conn.Close()
		if d := decisions[decided]; d.Action != c.want || d.Kept != c.kept {
			t.Errorf("%s: %+v", c.dst, d)
		}
	}
}
