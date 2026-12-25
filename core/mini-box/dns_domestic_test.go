package minibox

import (
	"context"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/netip"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	"linkflow.local/mini-box/policy"
)

// The domestic re-query of Config.RequeryDomesticAnswers, with stand-in resolvers: the node's (DNS over TCP
// through the proxy outbound) and the domestic one (DNS over UDP through the direct outbound). A name no rule
// lists whose node answer is domestic is asked again directly; listed names, overseas and local answers are
// not; neither answer of a re-asked name keeps a nameless flow on the proxy; a failing domestic resolver
// leaves the node's answer; a network change ends the query. Synthetic names and documentation addresses.

const (
	domesticProxyDNS  = "192.0.2.2:853"
	domesticDirectDNS = "192.0.2.3:53"
)

type domesticResolvers struct {
	respond    func(via string, query []byte) []byte
	mu         sync.Mutex
	remote     map[string]netip.Addr // the node's resolver
	direct     map[string]netip.Addr // the domestic resolver; a missing name is answered SERVFAIL
	directDown bool
	directHang bool
	asked      []string // "proxy:name" or "direct:name", in order
	flows      []string // "proxy:addr" or "direct:addr" of the flows that are not DNS
	peers      []net.Conn
}

func (r *domesticResolvers) outbound(via, resolver string) DialFunc {
	return func(ctx context.Context, network, address string) (net.Conn, error) {
		r.mu.Lock()
		if address == resolver && via == "direct" && r.directDown {
			r.mu.Unlock()
			return nil, errors.New("synthetic: the domestic resolver is unreachable")
		}
		client, server := net.Pipe()
		r.peers = append(r.peers, server)
		if address != resolver {
			r.flows = append(r.flows, via+":"+address)
		}
		r.mu.Unlock()
		if address == resolver {
			go r.serve(via, network, server)
		}
		return client, nil
	}
}

func (r *domesticResolvers) serve(via, network string, conn net.Conn) {
	for r.answerOne(via, network, conn) {
	}
}

// answerOne reports whether the connection takes another query, as one over TCP does.
func (r *domesticResolvers) answerOne(via, network string, conn net.Conn) bool {
	var query []byte
	if network == "tcp" {
		var size [2]byte
		if _, err := io.ReadFull(conn, size[:]); err != nil {
			return false
		}
		query = make([]byte, binary.BigEndian.Uint16(size[:]))
		if _, err := io.ReadFull(conn, query); err != nil {
			return false
		}
	} else {
		buf := make([]byte, 1500)
		n, err := conn.Read(buf)
		if err != nil {
			return false
		}
		query = buf[:n]
	}
	name := domesticQuestionName(query)
	r.mu.Lock()
	r.asked = append(r.asked, via+":"+name)
	answers := r.remote
	if via == "direct" {
		answers = r.direct
	}
	addr, ok := answers[name]
	hang := via == "direct" && r.directHang
	r.mu.Unlock()
	if hang {
		_, _ = io.Copy(io.Discard, conn) // until the asking side gives up
		return false
	}
	reply := domesticReply(query, 2)
	if ok {
		reply = domesticReply(query, 0, addr)
	}
	if r.respond != nil {
		reply = r.respond(via, query)
	}
	if network == "tcp" {
		var size [2]byte
		binary.BigEndian.PutUint16(size[:], uint16(len(reply)))
		reply = append(size[:], reply...)
	}
	_, err := conn.Write(reply)
	return err == nil && network == "tcp"
}

func (r *domesticResolvers) askedNow() []string {
	r.mu.Lock()
	defer r.mu.Unlock()
	return slices.Clone(r.asked)
}

func domesticQuery(name string, qtype uint16) []byte {
	q := []byte{0x51, 0x7e, 0x01, 0x00, 0, 1, 0, 0, 0, 0, 0, 0}
	for _, label := range strings.Split(name, ".") {
		q = append(q, byte(len(label)))
		q = append(q, label...)
	}
	return append(q, 0, byte(qtype>>8), byte(qtype), 0, 1)
}

func domesticQuestionName(q []byte) string {
	var labels []string
	for off := 12; off < len(q) && q[off] != 0; off += 1 + int(q[off]) {
		if off+1+int(q[off]) > len(q) {
			return ""
		}
		labels = append(labels, string(q[off+1:off+1+int(q[off])]))
	}
	return strings.Join(labels, ".")
}

// domesticReply answers query with rcode and one record per address (A or AAAA by its family).
func domesticReply(query []byte, rcode byte, addrs ...netip.Addr) []byte {
	reply := append([]byte(nil), query...)
	reply[2] |= 0x80
	reply[3] = 0x80 | rcode
	reply[6], reply[7] = 0, byte(len(addrs))
	for _, a := range addrs {
		if a.Is4() {
			v := a.As4()
			reply = append(reply, 0xc0, 0x0c, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4)
			reply = append(reply, v[:]...)
		} else {
			v := a.As16()
			reply = append(reply, 0xc0, 0x0c, 0, 28, 0, 1, 0, 0, 0, 60, 0, 16)
			reply = append(reply, v[:]...)
		}
	}
	return reply
}

func domesticAnswerAddrs(t *testing.T, reply []byte) []netip.Addr {
	t.Helper()
	m := make(map[netip.Addr]uint32)
	collectAnswerAddrs(reply, m)
	var out []netip.Addr
	for a := range m {
		out = append(out, a)
	}
	slices.SortFunc(out, func(a, b netip.Addr) int { return a.Compare(b) })
	return out
}

func domesticEngine(t *testing.T, requery bool) (*Engine, *domesticResolvers) {
	t.Helper()
	return domesticEngineAfter(t, requery, nil)
}

// domesticEngineAfter takes the place of the engine that had these addresses.
func domesticEngineAfter(t *testing.T, requery bool, addresses *Addresses) (*Engine, *domesticResolvers) {
	t.Helper()
	r := &domesticResolvers{remote: map[string]netip.Addr{}, direct: map[string]netip.Addr{}}
	e, err := Open(Config{
		Default: policy.Proxy,
		Rules: []policy.Rule{
			{Action: policy.Proxy, Domains: []string{"chatgpt.com"}},
			{Action: policy.Direct, CIDRs: []string{"10.0.0.0/8", "fc00::/7"}},
			{Action: policy.Direct, Suffixes: []string{"bilibili.com"}},
			{Action: policy.Direct, CIDRs: []string{"114.0.0.0/8", "2400:3200::/32"}},
		},
		DirectDNS:              netip.MustParseAddrPort(domesticDirectDNS),
		ProxyDNS:               netip.MustParseAddrPort(domesticProxyDNS),
		RequeryDomesticAnswers: requery,
		Addresses:              addresses,
	}, Outbounds{Proxy: r.outbound("proxy", domesticProxyDNS), Direct: r.outbound("direct", domesticDirectDNS)})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		_ = e.Close()
		r.mu.Lock()
		for _, p := range r.peers {
			_ = p.Close()
		}
		r.mu.Unlock()
	})
	return e, r
}

// exitOf dials a nameless flow to ip and reports the outbound that carried it.
func exitOf(t *testing.T, e *Engine, r *domesticResolvers, ip string) string {
	t.Helper()
	dst := netip.AddrPortFrom(netip.MustParseAddr(ip), 443)
	conn, err := e.DialFlow(context.Background(), "tcp", dst, "")
	if err != nil {
		t.Fatalf("flow to %s: %v", ip, err)
	}
	defer conn.Close()
	r.mu.Lock()
	defer r.mu.Unlock()
	last := r.flows[len(r.flows)-1]
	via, address, _ := strings.Cut(last, ":")
	if address != dst.String() {
		t.Fatalf("flow to %s dialed %s", ip, address)
	}
	return via
}

func TestUnlistedDomesticNameIsAskedAgainDirect(t *testing.T) {
	e, r := domesticEngine(t, true)
	r.remote["shop.example"] = netip.MustParseAddr("114.114.114.114")
	r.direct["shop.example"] = netip.MustParseAddr("114.5.6.7")
	reply, err := e.ExchangeDNS(context.Background(), domesticQuery("shop.example", 1))
	if err != nil {
		t.Fatal(err)
	}
	if got := domesticAnswerAddrs(t, reply); len(got) != 1 || got[0] != netip.MustParseAddr("114.5.6.7") {
		t.Fatalf("answer %v, want the domestic resolver's", got)
	}
	if got := r.askedNow(); !slices.Equal(got, []string{"proxy:shop.example", "direct:shop.example"}) {
		t.Fatalf("asked %v", got)
	}
	// Neither answer keeps a nameless flow on the proxy: a named one would go direct too.
	for _, ip := range []string{"114.5.6.7", "114.114.114.114"} {
		if via := exitOf(t, e, r, ip); via != "direct" {
			t.Fatalf("nameless flow to %s went %s", ip, via)
		}
	}

	// The same for an IPv6 answer in the domestic ranges.
	r.remote["v6.example"] = netip.MustParseAddr("2400:3200::1")
	r.direct["v6.example"] = netip.MustParseAddr("2400:3200::8")
	reply, err = e.ExchangeDNS(context.Background(), domesticQuery("v6.example", 28))
	if err != nil {
		t.Fatal(err)
	}
	if got := domesticAnswerAddrs(t, reply); len(got) != 1 || got[0] != netip.MustParseAddr("2400:3200::8") {
		t.Fatalf("AAAA answer %v", got)
	}
}

func TestListedOverseasAndLocalNamesAreNotAskedAgain(t *testing.T) {
	e, r := domesticEngine(t, true)
	r.remote["chatgpt.com"] = netip.MustParseAddr("114.114.114.114") // a must-proxy name on a domestic address
	r.remote["news.example"] = netip.MustParseAddr("203.0.113.9")    // an overseas site
	r.remote["printer.example"] = netip.MustParseAddr("10.1.2.3")    // a local answer
	r.direct["www.bilibili.com"] = netip.MustParseAddr("114.7.7.7")  // a listed domestic name
	for _, c := range []struct{ name, via, want string }{
		{"chatgpt.com", "proxy", "114.114.114.114"},
		{"news.example", "proxy", "203.0.113.9"},
		{"printer.example", "proxy", "10.1.2.3"},
		{"www.bilibili.com", "direct", "114.7.7.7"},
	} {
		before := len(r.askedNow())
		reply, err := e.ExchangeDNS(context.Background(), domesticQuery(c.name, 1))
		if err != nil {
			t.Fatalf("%s: %v", c.name, err)
		}
		if got := domesticAnswerAddrs(t, reply); len(got) != 1 || got[0].String() != c.want {
			t.Fatalf("%s: answer %v", c.name, got)
		}
		if got := r.askedNow()[before:]; !slices.Equal(got, []string{c.via + ":" + c.name}) {
			t.Fatalf("%s: asked %v", c.name, got)
		}
	}
	// The must-proxy name's answer is kept: a nameless flow to its domestic address stays on the proxy.
	if via := exitOf(t, e, r, "114.114.114.114"); via != "proxy" {
		t.Fatalf("a nameless flow to the must-proxy answer went %s", via)
	}
}

func TestAFailingDomesticResolverLeavesTheNodeAnswer(t *testing.T) {
	saved := domesticRequeryTimeout
	domesticRequeryTimeout = 100 * time.Millisecond
	t.Cleanup(func() { domesticRequeryTimeout = saved })
	for _, mode := range []string{"unreachable", "servfail", "silent"} {
		t.Run(mode, func(t *testing.T) {
			e, r := domesticEngine(t, true)
			r.remote["shop.example"] = netip.MustParseAddr("114.114.114.114")
			switch mode {
			case "unreachable":
				r.directDown = true
			case "silent":
				r.directHang = true
			}
			start := time.Now()
			reply, err := e.ExchangeDNS(context.Background(), domesticQuery("shop.example", 1))
			if err != nil {
				t.Fatal(err)
			}
			if time.Since(start) > 2*time.Second {
				t.Fatal("the domestic re-query was not bounded")
			}
			if got := domesticAnswerAddrs(t, reply); len(got) != 1 || got[0] != netip.MustParseAddr("114.114.114.114") {
				t.Fatalf("answer %v, want the node's", got)
			}
			if via := exitOf(t, e, r, "114.114.114.114"); via != "direct" {
				t.Fatalf("the node's domestic answer was kept on the proxy: %s", via)
			}
		})
	}
}

func TestANetworkChangeEndsADomesticRequery(t *testing.T) {
	e, r := domesticEngine(t, true)
	r.remote["shop.example"] = netip.MustParseAddr("114.114.114.114")
	r.directHang = true
	done := make(chan error, 1)
	go func() {
		_, err := e.ExchangeDNS(context.Background(), domesticQuery("shop.example", 1))
		done <- err
	}()
	deadline := time.Now().Add(3 * time.Second)
	for !slices.Contains(r.askedNow(), "direct:shop.example") {
		if time.Now().After(deadline) {
			t.Fatal("the domestic re-query never started")
		}
		time.Sleep(5 * time.Millisecond)
	}
	if err := e.UpdateNetwork("2/CELLULAR/rmnet0", true); err != nil {
		t.Fatal(err)
	}
	select {
	case err := <-done:
		if !errors.Is(err, ErrChanged) {
			t.Fatalf("a query of the old network ended with %v", err)
		}
	case <-time.After(3 * time.Second):
		t.Fatal("the network change did not end the query")
	}
}

func TestWithoutTheOptionTheNodeAnswerIsKept(t *testing.T) {
	e, r := domesticEngine(t, false)
	r.remote["shop.example"] = netip.MustParseAddr("114.114.114.114")
	r.direct["shop.example"] = netip.MustParseAddr("114.5.6.7")
	reply, err := e.ExchangeDNS(context.Background(), domesticQuery("shop.example", 1))
	if err != nil {
		t.Fatal(err)
	}
	if got := domesticAnswerAddrs(t, reply); len(got) != 1 || got[0] != netip.MustParseAddr("114.114.114.114") {
		t.Fatalf("answer %v", got)
	}
	if got := r.askedNow(); !slices.Equal(got, []string{"proxy:shop.example"}) {
		t.Fatalf("asked %v", got)
	}
	if via := exitOf(t, e, r, "114.114.114.114"); via != "proxy" {
		t.Fatalf("without the option the answer is kept as before, went %s", via)
	}
}
