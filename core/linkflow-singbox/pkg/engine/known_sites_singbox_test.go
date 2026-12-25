//go:build singbox

package engine

import (
	"context"
	"fmt"
	"net"
	"net/netip"
	"slices"
	"strings"
	"sync"
	"testing"
	"time"

	mdns "github.com/miekg/dns"
	"github.com/sagernet/sing-box/adapter"
)

// A site that is on no list and turned out to be domestic was asked for through the node again each time its answer
// expired and after every change of the network. While the node was down it did not open at all. mini-box has the same
// tests (dns_known_sites_test.go).

const smartDocument = "smart routing with another exit"

// siteResolvers answer in place of the node's resolver and of the domestic one, and note who was asked for what.
type siteResolvers struct {
	mu         sync.Mutex
	node, home map[string][]string // records by question; a missing question is answered SERVFAIL
	silent     map[string]bool     // whose answers do not come
	asked      []string
	conns      []net.Conn
}

func (r *siteResolvers) serve(who string) func(net.Conn) {
	return func(c net.Conn) {
		r.mu.Lock()
		r.conns = append(r.conns, c)
		r.mu.Unlock()
		buf := make([]byte, 4096)
		for {
			n, err := c.Read(buf)
			if err != nil {
				return
			}
			q := new(mdns.Msg)
			if q.Unpack(buf[:n]) != nil {
				return
			}
			question := q.Question[0].Name + " " + mdns.TypeToString[q.Question[0].Qtype]
			reply := new(mdns.Msg).SetReply(q)
			r.mu.Lock()
			r.asked = append(r.asked, who)
			table := r.node
			if who == "home" {
				table = r.home
			}
			records, ok := table[strings.ToLower(question)]
			silent := r.silent[who]
			r.mu.Unlock()
			if silent {
				continue
			}
			switch {
			case !ok:
				reply.Rcode = mdns.RcodeServerFailure
			case len(records) == 1 && records[0] == "none":
				reply.Rcode = mdns.RcodeNameError
			default:
				for _, text := range records {
					rr, err := mdns.NewRR(q.Question[0].Name + " " + text)
					if err != nil {
						panic(err)
					}
					reply.Answer = append(reply.Answer, rr)
				}
			}
			raw, err := reply.Pack()
			if err != nil {
				return
			}
			if _, err = c.Write(raw); err != nil {
				return
			}
		}
	}
}

func (r *siteResolvers) set(f func()) { r.mu.Lock(); defer r.mu.Unlock(); f() }

type siteCore struct {
	*recordedCore
	*siteResolvers
	async, ipv6 bool
	home2, away string // another domestic address, and one abroad
}

func openSites(t *testing.T, r *siteResolvers, names *keptNames, async, ipv6 bool) *siteCore {
	t.Helper()
	c := &siteCore{siteResolvers: r, async: async, ipv6: ipv6, away: "192.0.2.99"}
	c.recordedCore = openRecordedWith(t, smartDocument, -1, names, func(document map[string]any) {
		if !ipv6 {
			return
		}
		in := document["inbounds"].([]any)[0].(map[string]any)
		in["address"] = append(in["address"].([]any), "fd00::2/64")
		dns := document["dns"].(map[string]any)
		dns["rules"] = slices.DeleteFunc(dns["rules"].([]any), func(rule any) bool { return rule.(map[string]any)["action"] == "predefined" })
	})
	c.rec.resolvers = map[string]func(net.Conn){"8.8.8.8:53": r.serve("node"), "223.5.5.5:53": r.serve("home")}
	c.home2 = c.cn.Next().Next().String()
	return c
}

// ask asks as an application on the tunnel does. It returns who was asked, in order, and the answer.
func (c *siteCore) ask(t *testing.T, name string, kind uint16) (asked []string, reply *mdns.Msg, err error) {
	t.Helper()
	c.mu.Lock()
	before := len(c.asked)
	c.mu.Unlock()
	ctx, cancel := context.WithTimeout(adapter.WithContext(context.Background(), &adapter.InboundContext{Inbound: "tun-in", InboundType: "tun"}), 3*time.Second)
	defer cancel()
	question := new(mdns.Msg).SetQuestion(mdns.Fqdn(name), kind)
	if c.async {
		done := make(chan struct{})
		c.dns.ExchangeAsync(ctx, question, adapter.DNSQueryOptions{}, func(m *mdns.Msg, e error) { reply, err = m, e; close(done) })
		<-done
	} else {
		reply, err = c.dns.Exchange(ctx, question, adapter.DNSQueryOptions{})
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	return slices.Clone(c.asked[before:]), reply, err
}

func (c *siteCore) expect(t *testing.T, what, name string, kind uint16, asked, records []string) {
	t.Helper()
	got, reply, err := c.ask(t, name, kind)
	if err != nil {
		t.Fatalf("%s: asked %v: %v", what, got, err)
	}
	if !slices.Equal(got, asked) {
		t.Errorf("%s: asked %v, want %v", what, got, asked)
	}
	if len(reply.Answer) != len(records) {
		t.Fatalf("%s: %v, want %v", what, reply.Answer, records)
	}
	for i, text := range records {
		if want, err := mdns.NewRR(mdns.Fqdn(name) + " " + text); err != nil || !mdns.IsDuplicate(want, reply.Answer[i]) {
			t.Errorf("%s: %v, want %v (%v)", what, reply.Answer[i], want, err)
		}
	}
}

const siteQuestion = "shop.example.test. a"

func knownSite(names *keptNames, name string) bool {
	return names.names.(*addressNames).sites.Known(name, time.Now())
}

// eachSiteCore runs test in both ways a question can come, with a core that has resolved shop.example.test once.
func eachSiteCore(t *testing.T, ipv6 bool, test func(t *testing.T, c *siteCore, names *keptNames)) {
	for _, async := range []bool{false, true} {
		t.Run(fmt.Sprintf("async=%v", async), func(t *testing.T) {
			r := &siteResolvers{silent: map[string]bool{}}
			names := new(keptNames)
			c := openSites(t, r, names, async, ipv6)
			home := "60 IN A " + c.home2
			r.node, r.home = map[string][]string{siteQuestion: {"60 IN A " + c.cn.String()}}, map[string][]string{siteQuestion: {home}}
			c.expect(t, "the first time", "shop.example.test", mdns.TypeA, []string{"node", "home"}, []string{home})
			test(t, c, names)
		})
	}
}

func TestSingBoxKnownDomesticSiteIsAskedForDirectly(t *testing.T) {
	for name, again := range map[string]func(t *testing.T, c *siteCore, names *keptNames) *siteCore{
		"the network changed": func(_ *testing.T, c *siteCore, _ *keptNames) *siteCore { c.dns.ClearCache(); return c },
		"another core took its place": func(t *testing.T, c *siteCore, names *keptNames) *siteCore {
			return openSites(t, c.siteResolvers, names, c.async, c.ipv6)
		},
		"the node is down": func(_ *testing.T, c *siteCore, _ *keptNames) *siteCore {
			c.dns.ClearCache()
			c.set(func() { c.silent["node"] = true })
			return c
		},
	} {
		t.Run(name, func(t *testing.T) {
			eachSiteCore(t, false, func(t *testing.T, c *siteCore, names *keptNames) {
				c = again(t, c, names)
				now := "60 IN A " + c.cn.Next().String()
				c.set(func() { c.home[siteQuestion] = []string{now} })
				c.expect(t, "again", "Shop.Example.test", mdns.TypeA, []string{"home"}, []string{now})
				c.expect(t, "from memory", "Shop.Example.test", mdns.TypeA, nil, []string{now})
				if via := c.open(t, c.cn.Next(), []byte{0, 1, 2, 3, 4, 5, 6, 7}); via != "direct" {
					t.Errorf("a flow to the site left through %s", via)
				}
			})
		})
	}
}

func TestSingBoxKnownDomesticSiteWhoseAnswerExpired(t *testing.T) {
	eachSiteCore(t, false, func(t *testing.T, c *siteCore, _ *keptNames) {
		short := "1 IN A " + c.home2
		c.set(func() { c.home[siteQuestion], c.node[siteQuestion] = []string{short}, []string{short} })
		c.dns.ClearCache()
		c.expect(t, "a short answer", "shop.example.test", mdns.TypeA, []string{"home"}, []string{short})
		time.Sleep(1100 * time.Millisecond)
		c.expect(t, "after it expired", "shop.example.test", mdns.TypeA, []string{"home"}, []string{short})
	})
}

// A browser asks for the record of the service (HTTPS) next to the addresses. Most domestic sites have none.
func TestSingBoxServiceRecordOfAKnownDomesticSite(t *testing.T) {
	for _, c := range []struct {
		name    string
		records func(c *siteCore) []string
		fits    bool
	}{
		{"none", func(*siteCore) []string { return nil }, true},
		{"an alias only", func(*siteCore) []string { return []string{"60 IN CNAME cdn.example.test."} }, true},
		{"one without addresses", func(*siteCore) []string { return []string{"60 IN HTTPS 1 . alpn=h2"} }, true},
		{"one with a domestic address", func(c *siteCore) []string { return []string{"60 IN HTTPS 1 . ipv4hint=" + c.home2} }, true},
		{"one with an address abroad", func(c *siteCore) []string { return []string{"60 IN HTTPS 1 . ipv4hint=" + c.away} }, false},
		{"one with both", func(c *siteCore) []string { return []string{"60 IN HTTPS 1 . ipv4hint=" + c.home2 + "," + c.away} }, false},
	} {
		t.Run(c.name, func(t *testing.T) {
			eachSiteCore(t, false, func(t *testing.T, core *siteCore, _ *keptNames) {
				records, other := c.records(core), []string{"60 IN HTTPS 1 . alpn=h3"}
				const question = "shop.example.test. https"
				core.set(func() { core.home[question], core.node[question] = records, other })
				core.dns.ClearCache()
				asked, want := []string{"home"}, records
				if !c.fits {
					asked, want = []string{"home", "node"}, other
				}
				core.expect(t, "the record", "shop.example.test", mdns.TypeHTTPS, asked, want)
				// What does not fit a domestic site makes it an unknown one.
				if asked = []string{"home"}; !c.fits {
					asked = []string{"node", "home"}
				}
				core.expect(t, "then its address", "shop.example.test", mdns.TypeA, asked, []string{"60 IN A " + core.home2})
			})
		})
	}
}

func TestSingBoxKnownDomesticSiteOverIPv6(t *testing.T) {
	const question = "shop.example.test. aaaa"
	for _, c := range []struct {
		name    string
		records []string
		asked   []string
	}{
		{"none", nil, []string{"home"}},
		{"a domestic one", []string{"60 IN AAAA 2400:3200::1"}, []string{"home"}},
		{"one abroad", []string{"60 IN AAAA 2001:db8::8"}, []string{"home", "node"}},
	} {
		t.Run(c.name, func(t *testing.T) {
			eachSiteCore(t, true, func(t *testing.T, core *siteCore, _ *keptNames) {
				core.set(func() { core.home[question], core.node[question] = c.records, c.records })
				core.expect(t, "its IPv6 address", "shop.example.test", mdns.TypeAAAA, c.asked, c.records)
			})
			// A tunnel without IPv6 answers such questions itself.
			eachSiteCore(t, false, func(t *testing.T, core *siteCore, _ *keptNames) {
				core.set(func() { core.home[question], core.node[question] = c.records, c.records })
				core.expect(t, "in a tunnel without it", "shop.example.test", mdns.TypeAAAA, nil, nil)
			})
		})
	}
}

// That there is no such name is no answer, whatever was asked for: the node is asked, and the site is unknown again.
func TestSingBoxKnownDomesticSiteWithoutAName(t *testing.T) {
	for _, kind := range []uint16{mdns.TypeAAAA, mdns.TypeHTTPS} {
		t.Run(mdns.TypeToString[kind], func(t *testing.T) {
			eachSiteCore(t, true, func(t *testing.T, c *siteCore, _ *keptNames) {
				question := "shop.example.test. " + strings.ToLower(mdns.TypeToString[kind])
				c.set(func() { c.home[question], c.node[question] = []string{"none"}, nil })
				c.expect(t, "at first", "shop.example.test", kind, []string{"home", "node"}, nil)
				c.dns.ClearCache()
				c.expect(t, "from then on", "shop.example.test", kind, []string{"node"}, nil)
			})
		})
	}
}

// Of two sites on one address the last one asked for counts, also if only the domestic resolver was asked.
func TestSingBoxAddressOfAKnownDomesticSite(t *testing.T) {
	eachSiteCore(t, false, func(t *testing.T, c *siteCore, _ *keptNames) {
		noName := []byte{0, 1, 2, 3, 4, 5, 6, 7}
		same := []string{"60 IN A " + c.home2}
		c.set(func() { c.node["chatgpt.com. a"] = same })
		c.expect(t, "a chosen service", "chatgpt.com", mdns.TypeA, []string{"node"}, same)
		if via := c.open(t, netip.MustParseAddr(c.home2), noName); via != "proxy_node_1" {
			t.Fatalf("the service without a name left through %s", via)
		}
		c.dns.ClearCache()
		c.expect(t, "the site", "shop.example.test", mdns.TypeA, []string{"home"}, same)
		for _, when := range []string{"at once", "on the next network"} { // where sing-box itself has forgotten the name
			if via := c.open(t, netip.MustParseAddr(c.home2), noName); via != "direct" {
				t.Errorf("the site without a name left through %s %s", via, when)
			}
			c.dns.ClearCache()
		}
	})
}

// As soon as the domestic resolver says anything else, the site is asked for in full, and is unknown again.
func TestSingBoxSiteThatIsNoLongerDomestic(t *testing.T) {
	for name, says := range map[string]func(c *siteCore) []string{
		"it moved abroad":          func(c *siteCore) []string { return []string{"60 IN A " + c.away} },
		"one of its addresses did": func(c *siteCore) []string { return []string{"60 IN A " + c.home2, "60 IN A " + c.away} },
		"a private address":        func(*siteCore) []string { return []string{"60 IN A 10.1.2.3"} },
		"no address":               func(*siteCore) []string { return nil },
		"no such name":             func(*siteCore) []string { return []string{"none"} },
	} {
		t.Run(name, func(t *testing.T) {
			eachSiteCore(t, false, func(t *testing.T, c *siteCore, _ *keptNames) {
				abroad := []string{"60 IN A 192.0.2.77"}
				c.set(func() { c.home[siteQuestion], c.node[siteQuestion] = says(c), abroad })
				c.dns.ClearCache()
				c.expect(t, "at first", "shop.example.test", mdns.TypeA, []string{"home", "node"}, abroad)
				c.dns.ClearCache()
				c.expect(t, "from then on", "shop.example.test", mdns.TypeA, []string{"node"}, abroad)
			})
		})
	}
}

// What the domestic resolver said, and was not used, leaves nothing behind: here an address that a chosen service has.
func TestSingBoxAnswerThatWasNotUsedLeavesNothing(t *testing.T) {
	eachSiteCore(t, false, func(t *testing.T, c *siteCore, _ *keptNames) {
		noName := []byte{0, 1, 2, 3, 4, 5, 6, 7}
		service := []string{"300 IN A " + c.away}
		c.set(func() {
			c.node["chatgpt.com. a"] = service
			c.home[siteQuestion], c.node[siteQuestion] = []string{"60 IN A " + c.away}, []string{"60 IN A 192.0.2.77"}
		})
		c.dns.ClearCache()
		c.expect(t, "a chosen service", "chatgpt.com", mdns.TypeA, []string{"node"}, service)
		c.expect(t, "the site", "shop.example.test", mdns.TypeA, []string{"home", "node"}, []string{"60 IN A 192.0.2.77"})
		if via := c.open(t, netip.MustParseAddr(c.away), noName); via != "proxy_node_1" {
			t.Errorf("the service without a name left through %s", via)
		}
	})
}

// Without an answer from the domestic resolver the rules decide as before, and the site stays known.
func TestSingBoxKnownDomesticSiteWithoutTheDomesticResolver(t *testing.T) {
	defer func(d time.Duration) { knownSiteTimeout = d }(knownSiteTimeout)
	knownSiteTimeout = 100 * time.Millisecond
	for _, silent := range []bool{true, false} {
		t.Run(fmt.Sprintf("silent=%v", silent), func(t *testing.T) {
			eachSiteCore(t, false, func(t *testing.T, c *siteCore, _ *keptNames) {
				home := c.home[siteQuestion]
				c.set(func() { c.silent["home"] = silent; delete(c.home, siteQuestion) })
				c.dns.ClearCache()
				asked, reply, err := c.ask(t, "shop.example.test", mdns.TypeA)
				if len(asked) < 3 || asked[0] != "home" || !slices.Contains(asked, "node") || err == nil && reply.Rcode != mdns.RcodeServerFailure {
					t.Fatalf("asked %v: %v, %v", asked, reply, err)
				}
				c.set(func() { c.silent["home"] = false; c.home[siteQuestion] = home })
				c.expect(t, "when it is back", "shop.example.test", mdns.TypeA, []string{"home"}, home)
			})
		})
	}
}

// Whatever a list decides, and whatever is abroad, is never asked for anywhere else than before.
func TestSingBoxOnlyUnlistedDomesticSitesBecomeKnown(t *testing.T) {
	eachSiteCore(t, false, func(t *testing.T, c *siteCore, names *keptNames) {
		domestic, abroad := []string{"60 IN A " + c.home2}, []string{"60 IN A " + c.away}
		sites := map[string]struct {
			node, home, asked, answer []string
		}{
			"chatgpt.com":               {domestic, domestic, []string{"node"}, domestic}, // on a domestic address
			"www.youtube.com":           {domestic, domestic, []string{"node"}, domestic},
			"a.proxied.example.test":    {domestic, domestic, []string{"node"}, domestic},
			"news.example.test":         {abroad, domestic, []string{"node"}, abroad}, // whatever is said at home
			"split.example.test":        {domestic, abroad, []string{"node", "home"}, abroad},
			"a.direct.example.test":     {abroad, domestic, []string{"home"}, domestic},
			"www.example.cn":            {abroad, domestic, []string{"home"}, domestic},
			"another-shop.example.test": {domestic, domestic, []string{"node", "home"}, domestic},
		}
		c.set(func() {
			for name, s := range sites {
				c.node[name+". a"], c.home[name+". a"] = s.node, s.home
			}
		})
		for round := range 3 {
			c.dns.ClearCache()
			for name, s := range sites {
				asked := s.asked
				if round > 0 && name == "another-shop.example.test" {
					asked = []string{"home"}
				}
				c.expect(t, fmt.Sprintf("round %d, %s", round, name), name, mdns.TypeA, asked, s.answer)
				if known := knownSite(names, name); known != (name == "another-shop.example.test") {
					t.Errorf("round %d, %s: known %v", round, name, known)
				}
			}
		}
	})
}

// Only questions of applications count, and only those for what leads to a site.
func TestSingBoxOtherQuestionsAboutAKnownDomesticSite(t *testing.T) {
	eachSiteCore(t, false, func(t *testing.T, c *siteCore, _ *keptNames) {
		c.set(func() { c.node["shop.example.test. txt"], c.home["shop.example.test. txt"] = nil, nil })
		c.expect(t, "TXT", "shop.example.test", mdns.TypeTXT, []string{"node"}, nil)
		for what, ctx := range map[string]context.Context{"nobody's": context.Background(),
			"the core's own": adapter.WithContext(context.Background(), new(adapter.InboundContext))} {
			c.dns.ClearCache()
			c.mu.Lock()
			before := len(c.asked)
			c.mu.Unlock()
			if _, err := c.dns.Exchange(ctx, new(mdns.Msg).SetQuestion("shop.example.test.", mdns.TypeA), adapter.DNSQueryOptions{}); err != nil {
				t.Fatal(err)
			}
			c.mu.Lock()
			got := slices.Clone(c.asked[before:])
			c.mu.Unlock()
			if !slices.Equal(got, []string{"node", "home"}) {
				t.Errorf("%s question asked %v", what, got)
			}
		}
	})
}
