//go:build singbox

package engine

import (
	"net/netip"
	"testing"

	"linkflow.local/mini-box/sniff/snifftest"

	mdns "github.com/miekg/dns"
)

// Google Play fetches an application in two steps: services.googleapis.cn names a cache near whoever asks, and the cache
// sends the file. A cache in China refuses foreign exits, so a download that starts directly and goes on through the node
// waits for ever. With the App's own documents, both cores go directly to a cache in China, as to every name under .cn, and
// through the node to one abroad unless only the chosen services use it.
func TestPlayStoreDownloadsTakeOneWay(t *testing.T) {
	abroad := netip.MustParseAddr("192.0.2.99")
	check := func(t *testing.T, china netip.Addr, abroadVia string, exit func(name string, at netip.Addr) string) {
		t.Helper()
		for _, s := range []struct {
			name string
			at   netip.Addr
			via  string
		}{
			{"services.googleapis.cn", china, "direct"},
			{"rr4---sn-2x3eenes.xn--ngstr-lra8j.com", china, "direct"},
			{"rr1---sn-abcdefgh.xn--ngstr-lra8j.com", abroad, abroadVia},
		} {
			if got := exit(s.name, s.at); got != s.via {
				t.Errorf("%s at %s: left through %s, want %s", s.name, s.at, got, s.via)
			}
		}
	}
	for document, via := range map[string]string{
		"smart routing with another exit":             "proxy",
		"only the chosen services, with another exit": "direct",
	} {
		t.Run("sing-box, "+document, func(t *testing.T) {
			c := openRecorded(t, document)
			check(t, c.cn, via, func(name string, at netip.Addr) string {
				c.resolve(t, name, mdns.TypeA, "300 IN A "+at.String())
				return c.open(t, at, snifftest.Record(snifftest.Hello(name, false, 0)))
			})
		})
	}
	for plan, via := range map[string]string{"overseas_inline.json": "proxy", "designated_inline.json": "direct"} {
		t.Run("mini-box, "+plan, func(t *testing.T) {
			check(t, netip.MustParseAddr("114.5.6.7"), via, func(name string, at netip.Addr) string {
				e, rec, _ := routedFixture(t, plan) // its resolvers answer once
				rec.mu.Lock()
				rec.answer, rec.directAnswer = at, at
				rec.mu.Unlock()
				reply, err := e.ExchangeDNS(t.Context(), routedQuery(name))
				if err != nil || netip.AddrFrom4([4]byte(reply[len(reply)-4:])) != at {
					t.Fatalf("%s: %v %v", name, reply, err)
				}
				conn, err := e.DialFlow(t.Context(), "tcp", netip.AddrPortFrom(at, 443), name)
				if err != nil {
					t.Fatal(err)
				}
				defer conn.Close()
				return rec.last(t).via
			})
		})
	}
}
