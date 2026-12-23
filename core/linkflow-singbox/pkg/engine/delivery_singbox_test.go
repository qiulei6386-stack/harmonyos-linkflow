//go:build singbox

package engine

import (
	"context"
	"net/netip"
	"testing"
	"time"

	mdns "github.com/miekg/dns"
	"github.com/sagernet/sing-box/adapter"
	"linkflow.local/mini-box/sniff/snifftest"
)

const servicesOnlyDocument = "only the chosen services, with another exit"

func TestDeliveredServiceHints(t *testing.T) {
	ip := netip.MustParseAddr("192.0.2.99")
	hello := snifftest.Record(snifftest.Hello("", false, 0))
	for _, kind := range []uint16{mdns.TypeHTTPS, mdns.TypeSVCB} {
		n := new(keptNames)
		c := openRecordedAfter(t, servicesOnlyDocument, -1, n)
		c.resolve(t, "chatgpt.com", kind, "300 IN "+mdns.TypeToString[kind]+" 1 . ipv4hint=192.0.2.99")
		if via := c.open(t, ip, hello); via != "proxy_node_1" {
			t.Errorf("%s: before restart: %s", mdns.TypeToString[kind], via)
		}
		fresh := openRecordedAfter(t, servicesOnlyDocument, -1, n)
		if via := fresh.open(t, ip, hello); via != "proxy_node_1" {
			t.Errorf("%s: after restart: %s", mdns.TypeToString[kind], via)
		}
	}
}

// One address, two different sites. A second question for the first site is a cache hit,
// and there may be no connection at all between that answer and a reset of the core.
func TestDeliveredCachedNameSurvivesReset(t *testing.T) {
	ip := netip.MustParseAddr("192.0.2.99")
	hello := snifftest.Record(snifftest.Hello("", false, 0))
	const chosen, domestic, other = "a.chatgpt.com", "b.direct.example.test", "b.youtube.com"
	for _, tc := range []struct{ first, second, want string }{
		{chosen, domestic, "proxy_node_1"}, {chosen, other, "proxy_node_1"},
		{domestic, chosen, "direct"}, {other, chosen, "proxy"},
	} {
		for _, async := range []bool{false, true} {
			for _, restart := range []bool{false, true} {
				n := new(keptNames)
				c := openRecordedAfter(t, servicesOnlyDocument, -1, n)
				for _, host := range []string{tc.first, tc.second} {
					c.resolve(t, host, mdns.TypeA, "300 IN A "+ip.String())
				}
				// No more answers from the transport: require a hit.
				c.rec.mu.Lock()
				clear(c.rec.answers)
				c.rec.mu.Unlock()
				ctx, cancel := context.WithTimeout(adapter.WithContext(context.Background(), &adapter.InboundContext{Inbound: "tun-in", InboundType: "tun"}), 3*time.Second)
				question := new(mdns.Msg).SetQuestion(mdns.Fqdn(tc.first), mdns.TypeA)
				var reply *mdns.Msg
				if async {
					ch := make(chan *mdns.Msg, 1)
					c.dns.ExchangeAsync(ctx, question, adapter.DNSQueryOptions{}, func(msg *mdns.Msg, err error) { ch <- msg })
					select {
					case reply = <-ch:
					case <-ctx.Done():
					}
				} else {
					reply, _ = c.dns.Exchange(ctx, question, adapter.DNSQueryOptions{})
				}
				cancel()
				if reply == nil || len(reply.Answer) != 1 {
					t.Fatal("no cached reply")
				}
				if restart {
					c = openRecordedAfter(t, servicesOnlyDocument, -1, n)
				} else {
					c.dns.ClearCache()
				}
				if got := c.open(t, ip, hello); got != tc.want {
					t.Errorf("cached %s after %s, async=%v restart=%v: via %s, want %s", tc.first, tc.second, async, restart, got, tc.want)
				}
			}
		}
	}
}

// A synchronous cache miss for the table-level lifetime and bound tests.
func (a *addressNames) answered(reply *mdns.Msg, direct bool, now time.Time) {
	s := a.newSources()
	s.observe(reply, direct, now)
	s.deliver(reply, now)
}

func TestDeliveredServiceHintsOverrideOlderAddress(t *testing.T) {
	ip := netip.MustParseAddr("192.0.2.99")
	hello := snifftest.Record(snifftest.Hello("", false, 0))
	c := openRecorded(t, servicesOnlyDocument)
	c.resolve(t, "b.direct.example.test", mdns.TypeA, "300 IN A "+ip.String())
	c.resolve(t, "chatgpt.com", mdns.TypeSVCB, "300 IN SVCB 1 . ipv4hint="+ip.String())
	if via := c.open(t, ip, hello); via != "proxy_node_1" {
		t.Errorf("new SVCB hint lost to older A: %s", via)
	}
	c.resolve(t, "www.youtube.com", mdns.TypeA, "300 IN A "+ip.String())
	if via := c.open(t, ip, hello); via != "proxy" {
		t.Errorf("new A lost to older SVCB: %s", via)
	}
}

func TestDeliveredLeaseAndGeneration(t *testing.T) {
	start := time.Unix(1_800_000_000, 0)
	ip := netip.MustParseAddr("192.0.2.9")
	q := new(mdns.Msg).SetQuestion("a.example.test.", mdns.TypeA)
	answer := new(mdns.Msg).SetReply(q)
	rr, err := mdns.NewRR("a.example.test. 60 IN A 192.0.2.9")
	if err != nil {
		t.Fatal(err)
	}
	answer.Answer = []mdns.RR{rr}
	names := new(addressNames)
	source := names.newSources()
	source.observe(answer, false, start)
	if names.name(ip, start) != "" {
		t.Fatal("a discarded transport response affected the live address")
	}
	source.deliver(answer, start)
	source.deliver(answer, start.Add(minNameHeld-time.Second))
	if names.name(ip, start.Add(minNameHeld)) != "" {
		t.Error("a cache hit extended the original lease")
	}
	source.observe(answer, false, start)
	next := names.newSources()
	source.deliver(answer, start)
	if names.name(ip, start) != "a.example.test" {
		t.Error("existing mapping was lost")
	}
	next.observe(answer, true, start)
	next.deliver(answer, start)
	source.observe(answer, false, start)
	source.deliver(answer, start)
	if names.name(ip, start) != "" {
		t.Error("a callback from the retired core changed the new mapping")
	}
}
