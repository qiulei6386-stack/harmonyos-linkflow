//go:build singbox

package engine

import (
	"fmt"
	"net/netip"
	"os"
	"strings"
	"syscall"
	"testing"
	"time"

	"linkflow.local/mini-box/sniff/snifftest"

	mdns "github.com/miekg/dns"
	"github.com/sagernet/gvisor/pkg/tcpip/header"
	"github.com/sagernet/sing-box/adapter"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
)

// An application may use an address for longer than the answer said, and connects again at once after a change of the
// network, when sing-box has just forgotten all names. A chosen service without a name of its own in the request, or with
// only the front's, still goes through its node then.
func TestNamelessFlowIsKnownAfterItsAnswerIsOver(t *testing.T) {
	foreign, elsewhere := netip.MustParseAddr("192.0.2.99"), netip.MustParseAddr("192.0.2.98")
	noName := []byte{0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15}
	hello := func(name string, ech bool) []byte { return snifftest.Record(snifftest.Hello(name, ech, 0)) }
	for document, unknown := range map[string]string{
		"smart routing with another exit":             "proxy",
		"only the chosen services, with another exit": "direct",
	} {
		for event, lifetime := range map[string]int{"after its lifetime": 1, "after a network change": 300} {
			t.Run(document+" "+event, func(t *testing.T) {
				t.Parallel()
				c := openRecorded(t, document)
				a := func(ip netip.Addr) string { return fmt.Sprintf("%d IN A %s", lifetime, ip) }
				over := func() {
					if lifetime == 1 {
						time.Sleep(1200 * time.Millisecond)
					} else {
						c.dns.ClearCache()
					}
				}
				expect := func(what, want, got string) {
					t.Helper()
					if got != want {
						t.Errorf("%s: left through %s, want %s", what, got, want)
					}
				}
				for host, ip := range map[string]netip.Addr{"a.": foreign, "b.": c.cn} {
					c.resolve(t, host+"chatgpt.com", mdns.TypeHTTPS, echConfig("front.example.test"))
					c.resolve(t, host+"chatgpt.com", mdns.TypeA, a(ip))
				}
				c.resolve(t, "direct.example.test", mdns.TypeA, a(elsewhere))

				// Two services on one address: the one asked for last, also when its answer was still remembered.
				shared := netip.MustParseAddr("192.0.2.97")
				for _, name := range []string{"c.chatgpt.com", "c.youtube.com", "c.chatgpt.com"} {
					c.resolve(t, name, mdns.TypeA, "300 IN A "+shared.String())
				}
				expect("the service asked for last", "proxy_node_1", c.open(t, shared, noName))
				over()
				for where, ip := range map[string]netip.Addr{"a foreign address": foreign, "a domestic address": c.cn} {
					expect("a service without a name on "+where, "proxy_node_1", c.open(t, ip, noName))
					expect("a service behind an encrypted name on "+where, "proxy_node_1", c.open(t, ip, hello("front.example.test", true)))
					expect("another service's name on "+where, "proxy", c.open(t, ip, hello("www.youtube.com", false)))
					expect("a direct site's name on "+where, "direct", c.open(t, ip, hello("a.direct.example.test", false)))
				}
				expect("an address of a direct site", unknown, c.open(t, elsewhere, noName))

				// The application still has the key for the encrypted name and asks for the address only.
				c.resolve(t, "a.chatgpt.com", mdns.TypeA, a(elsewhere))
				expect("a new address behind an encrypted name", "proxy_node_1", c.open(t, elsewhere, hello("front.example.test", true)))

				// Given for a direct site since: what was held before is of no use.
				c.resolve(t, "other.direct.example.test", mdns.TypeA, a(foreign))
				over()
				expect("an address given for a direct site since", unknown, c.open(t, foreign, noName))
			})
		}
	}
}

// The same from the tunnel on: its inbound is the one that knows the names.
func TestTunnelInboundKnowsTheNames(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	pair, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = syscall.Close(pair[0]) })
	if err = syscall.SetNonblock(pair[1], true); err != nil {
		t.Fatal(err)
	}
	peer := os.NewFile(uintptr(pair[1]), "synthetic-tun")
	t.Cleanup(func() { _ = peer.Close() })
	c := openRecordedOn(t, "only the chosen services, with another exit", pair[0])
	service := netip.MustParseAddrPort("192.0.2.99:443")
	c.rec.answers["chatgpt.com. A"] = []string{"300 IN A " + service.Addr().String()}
	question, err := new(mdns.Msg).SetQuestion("chatgpt.com.", mdns.TypeA).Pack()
	if err != nil {
		t.Fatal(err)
	}
	if _, err := peer.Write(miniDNSPacket(40000, question)); err != nil {
		t.Fatal(err)
	}
	_ = peer.SetReadDeadline(time.Now().Add(3 * time.Second))
	for b := make([]byte, 2048); ; {
		n, err := peer.Read(b)
		if err != nil {
			t.Fatal(err)
		}
		if reply := new(mdns.Msg); n > 28 && b[9] == uint8(header.UDPProtocolNumber) && reply.Unpack(b[28:n]) == nil && len(reply.Answer) == 1 {
			break
		}
	}
	c.dns.ClearCache()

	const port = 40001
	send := func(seq, ack uint32, flags header.TCPFlags, payload []byte) {
		t.Helper()
		if _, err := peer.Write(miniFlowPacket(service, port, seq, ack, flags, payload)); err != nil {
			t.Fatal(err)
		}
	}
	send(1000, 0, header.TCPFlagSyn, nil)
	answer := awaitMiniSegment(t, peer, port, header.TCPFlagSyn|header.TCPFlagAck)
	send(1001, answer.SequenceNumber()+1, header.TCPFlagAck|header.TCPFlagPsh, []byte("\x00no name here at all"))
	var left routedDial
	waitMini(t, "the request to leave", func() bool {
		c.rec.mu.Lock()
		defer c.rec.mu.Unlock()
		if len(c.rec.dials) == 0 {
			return false
		}
		left = c.rec.dials[0]
		return true
	})
	if left.via != "proxy_node_1" || left.address != service.String() {
		t.Errorf("left %+v", left)
	}

	// The same for datagrams, as of a QUIC connection that goes on: nothing in them says where they belong.
	short := append([]byte{0x41}, make([]byte, 40)...)
	if _, err := peer.Write(miniFlowDatagram(service, port+1, short)); err != nil {
		t.Fatal(err)
	}
	waitMini(t, "the datagram to leave", func() bool {
		c.rec.mu.Lock()
		defer c.rec.mu.Unlock()
		if len(c.rec.dials) < 2 {
			return false
		}
		left = c.rec.dials[1]
		return true
	})
	if left != (routedDial{"proxy_node_1", "udp", service.String()}) {
		t.Errorf("a datagram left %+v", left)
	}

	// sing-box's first look at a flow decides about a ping, and goes by the same name.
	router := c.router.(namingRouter)
	first := &firstLook{Router: router.Router}
	router.Router = first
	router.PreMatch(adapter.InboundContext{Inbound: "tun-in", InboundType: "tun", Network: N.NetworkICMP, Destination: M.SocksaddrFrom(service.Addr(), 0)}, nil)
	if first.name != "chatgpt.com" {
		t.Errorf("the first look went by %q", first.name)
	}
}

type firstLook struct {
	adapter.Router
	name string
}

func (r *firstLook) PreMatch(request adapter.InboundContext, first []byte) adapter.PreMatchResult {
	r.name = request.Domain
	return r.Router.PreMatch(request, first)
}

func TestAddressNamesAreBounded(t *testing.T) {
	start := time.Unix(1_800_000_000, 0)
	answer := func(name string, kind uint16, records ...string) *mdns.Msg {
		reply := new(mdns.Msg).SetReply(new(mdns.Msg).SetQuestion(name, kind))
		for _, text := range records {
			rr, err := mdns.NewRR(name + " " + text)
			if err != nil {
				t.Fatal(err)
			}
			reply.Answer = append(reply.Answer, rr)
		}
		return reply
	}
	held := func() *addressNames {
		return &addressNames{names: map[netip.Addr]heldName{}, fronts: map[string]heldName{}}
	}
	site := netip.MustParseAddr("192.0.2.1")
	for lifetime, want := range map[string]time.Duration{"0": 10 * time.Minute, "1800": 30 * time.Minute, "86400": time.Hour} {
		n := held()
		n.answered(answer("site.example.", mdns.TypeA, lifetime+" IN A 192.0.2.1"), false, start)
		if n.name(site, start.Add(want-time.Second)) != "site.example" || n.name(site, start.Add(want)) != "" {
			t.Errorf("lifetime %s: not held for %v", lifetime, want)
		}
	}

	n := held()
	failed := answer("site.example.", mdns.TypeA, "300 IN A 192.0.2.1")
	failed.Rcode = mdns.RcodeServerFailure
	n.answered(failed, false, start)
	n.answered(nil, false, start)
	n.answered(answer("printer.example.", mdns.TypeA, "300 IN A 192.168.1.9"), false, start)
	n.answered(answer("six.example.", mdns.TypeAAAA, "300 IN AAAA fd00::9"), false, start)
	if len(n.names) != 0 {
		t.Errorf("held %v", n.names)
	}

	// Without a key the site shows its own name again.
	n.answered(answer("site.example.", mdns.TypeHTTPS, echConfig("front.example")), false, start)
	if got := n.front("site.example", start); got != "front.example" {
		t.Errorf("front %q", got)
	}
	n.answered(answer("site.example.", mdns.TypeA, "300 IN A 192.0.2.1"), false, start)
	if got := n.front("site.example", start); got != "front.example" {
		t.Errorf("an address record took the front away: %q", got)
	}
	n.answered(answer("site.example.", mdns.TypeHTTPS, "300 IN HTTPS 1 . alpn=h2 ipv4hint=192.0.2.2"), false, start)
	if got := n.front("site.example", start); got != "" || n.name(netip.MustParseAddr("192.0.2.2"), start) != "site.example" {
		t.Errorf("front %q, names %v", got, n.names)
	}

	n = held()
	address := func(i int) netip.Addr { return netip.AddrFrom4([4]byte{198, 18, byte(i >> 8), byte(i)}) }
	for i := range maxNames {
		lifetime := 600
		if i%2 == 0 {
			lifetime = 3600
		}
		n.answered(answer("site.example.", mdns.TypeA, fmt.Sprintf("%d IN A %s", lifetime, address(i))), false, start)
	}
	later := start.Add(30 * time.Minute)
	n.answered(answer("late.example.", mdns.TypeA, "300 IN A 192.0.2.1"), false, later)
	if len(n.names) != maxNames/2+1 || n.name(address(0), later) == "" || n.name(site, later) != "late.example" {
		t.Errorf("%d held after half of them were over", len(n.names))
	}
	for i := range 2 * maxNames {
		n.answered(answer("site.example.", mdns.TypeA, "3600 IN A "+address(i).String()), false, later)
	}
	if len(n.names) != maxNames || n.name(address(2*maxNames-1), later) == "" {
		t.Errorf("%d held", len(n.names))
	}
}

// sing-box's own name for an address is the newer one. A kept name only stands in where sing-box knows none.
func TestAddressNamesOnlyStandIn(t *testing.T) {
	ip, now := netip.MustParseAddr("192.0.2.9"), time.Now()
	names := new(addressNames)
	hold(&names.names, ip, heldName{"kept.example.test", now.Add(time.Hour)}, now)
	for own, want := range map[string]string{"": "kept.example.test", "newer.example.test": "newer.example.test"} {
		r := namingRouter{dns: knownName{name: own}, names: names}
		if got := r.named(adapter.InboundContext{Destination: M.SocksaddrFrom(ip, 443)}).Domain; got != want {
			t.Errorf("sing-box knows %q: judged as %q, want %q", own, got, want)
		}
	}
}

// knownName is sing-box's DNS router with one name for every address, or none.
type knownName struct {
	adapter.DNSRouter
	name string
}

func (k knownName) LookupReverseMapping(netip.Addr) (string, bool) { return k.name, k.name != "" }
func (k knownName) LookupECHPublicName(string) string              { return "" }

func TestECHFront(t *testing.T) {
	record := func(list []byte) *mdns.HTTPS {
		return &mdns.HTTPS{SVCB: mdns.SVCB{Value: []mdns.SVCBKeyValue{&mdns.SVCBAlpn{Alpn: []string{"h2"}}, &mdns.SVCBECHConfig{ECH: list}}}}
	}
	rr, err := mdns.NewRR("site.example. " + echConfig("front.example"))
	if err != nil {
		t.Fatal(err)
	}
	var list []byte
	for _, v := range rr.(*mdns.HTTPS).Value {
		if ech, ok := v.(*mdns.SVCBECHConfig); ok {
			list = ech.ECH
		}
	}
	if got := echFront(record(list)); got != "front.example" {
		t.Fatalf("front %q", got)
	}
	// A kind of configuration that is not known comes first.
	other := append([]byte{0xfe, 0x0a, 0, 3, 1, 2, 3}, list[2:]...)
	other = append([]byte{byte(len(other) >> 8), byte(len(other))}, other...)
	if got := echFront(record(other)); got != "front.example" {
		t.Errorf("behind another configuration: %q", got)
	}
	for size := range list {
		if got := echFront(record(list[:size])); got != "" {
			t.Errorf("cut to %d bytes: %q", size, got)
		}
		inner := append([]byte{}, list[:size]...)
		if size > 1 {
			inner[0], inner[1] = byte((size-2)>>8), byte(size-2)
		}
		if got := echFront(record(inner)); got != "" && !strings.HasPrefix("front.example", got) {
			t.Errorf("configuration cut to %d bytes: %q", size, got)
		}
	}
}
