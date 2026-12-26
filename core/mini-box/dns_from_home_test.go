//go:build go1.25

package minibox

import (
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"slices"
	"strings"
	"sync"
	"testing"
	"testing/synctest"
	"time"

	"linkflow.local/mini-box/directdns"
	"linkflow.local/mini-box/dnswire"
	"linkflow.local/mini-box/policy"
)

// Domestic sites on no list that have servers abroad as well (dns_from_home.go). Stand-ins for the DNS: a site looks
// different to the node's resolver, to a visitor from home whom that resolver is asked for, and to the direct resolver.
// Synthetic names, and addresses of the test's own ranges.

type worldSite struct {
	alias, aliasAtHome   string // the name it leads to
	abroad, home, direct []netip.Addr
	service, serviceHome []byte // of its HTTPS record
	code                 byte   // of the node's resolver, instead of an answer
	codeHome             byte
}

type homeWorld struct {
	mu    sync.Mutex
	sites map[string]worldSite
	zones map[string]string // and their primary name servers
	// How long an answer takes; negative: there is none.
	late     func(asked string) time.Duration // soon, unless a test changes it
	single   bool                             // the node's resolver answers one question on each connection
	most     int                              // or this many, and ends it then, whatever is on its way
	noDirect bool
	asked    []string
	flows    []string
	resolver int // connections to the node's resolver
	peers    []net.Conn
}

var homeSubnet = netip.MustParsePrefix("198.51.100.0/24")

const moment = 10 * time.Millisecond

func soon(string) time.Duration { return moment }

func homeEngine(t *testing.T, change func(*Config)) (*Engine, *homeWorld) {
	t.Helper()
	w := &homeWorld{sites: map[string]worldSite{}, zones: map[string]string{"example": "ns.dns-cn.example"}, late: soon}
	c := Config{
		Default: policy.Proxy,
		Rules: []policy.Rule{
			{Action: policy.Proxy, Suffixes: []string{"chatgpt.com"}},
			{Action: policy.Direct, Suffixes: directdns.LocalNames()},
			{Action: policy.Direct, CIDRs: []string{"10.0.0.0/8", "fc00::/7"}},
			{Action: policy.Direct, Suffixes: []string{"bilibili.com", "cdn-cn.example", "dns-cn.example"}},
			{Action: policy.Direct, CIDRs: []string{"114.0.0.0/8", "2400:3200::/32"}},
		},
		DirectDNS: netip.MustParseAddrPort(domesticDirectDNS), ProxyDNS: netip.MustParseAddrPort(domesticProxyDNS),
		RequeryDomesticAnswers: true, HomeSubnet: homeSubnet, IPv4Only: true,
	}
	c.HomeDomains = c.Rules[3:4:4]
	if change != nil {
		change(&c)
	}
	e, err := Open(c, Outbounds{Proxy: w.outbound("node", domesticProxyDNS), Direct: w.outbound("direct", domesticDirectDNS)})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		_ = e.Close()
		w.mu.Lock()
		defer w.mu.Unlock()
		for _, p := range w.peers {
			_ = p.Close()
		}
	})
	return e, w
}

func (w *homeWorld) outbound(via, resolver string) DialFunc {
	return func(_ context.Context, network, address string) (net.Conn, error) {
		w.mu.Lock()
		defer w.mu.Unlock()
		if via == "direct" && address == resolver && w.noDirect {
			return nil, errors.New("synthetic: the direct resolver is out of reach")
		}
		client, server := net.Pipe()
		w.peers = append(w.peers, server)
		if address != resolver {
			w.flows = append(w.flows, via+" "+address)
			return client, nil
		}
		if via == "node" {
			w.resolver++
		}
		go w.serve(via, network, server)
		return client, nil
	}
}

func (w *homeWorld) serve(via, network string, conn net.Conn) {
	var writing sync.Mutex
	answered := 0
	buf := make([]byte, 1500)
	for {
		var query []byte
		if network == "tcp" {
			var size [2]byte
			if _, err := io.ReadFull(conn, size[:]); err != nil {
				return
			}
			query = make([]byte, binary.BigEndian.Uint16(size[:]))
			if _, err := io.ReadFull(conn, query); err != nil {
				return
			}
		} else if n, err := conn.Read(buf); err != nil {
			return
		} else {
			query = slices.Clone(buf[:n])
		}
		asked := via + ": " + whatIsAsked(query)
		w.mu.Lock()
		w.asked = append(w.asked, asked)
		reply, wait, single := w.answer(via, query), w.late(asked), w.single && via == "node"
		w.mu.Unlock()
		if network == "tcp" {
			reply = append(binary.BigEndian.AppendUint16(nil, uint16(len(reply))), reply...)
		}
		go func() {
			if time.Sleep(wait); wait >= 0 {
				writing.Lock()
				defer writing.Unlock()
				_, _ = conn.Write(reply)
				if answered++; single || via == "node" && answered == w.most {
					_ = conn.Close()
				}
			}
		}()
		if single {
			return
		}
	}
}

// whatIsAsked names the question: the name, the kind, and for whom.
func whatIsAsked(query []byte) string {
	name, err := dnswire.Question(query)
	if err != nil {
		return "what is no question"
	}
	what := name + " " + map[int]string{1: "A", 28: "AAAA", 65: "HTTPS", 6: "SOA"}[asksFor(query)]
	if at := skipName(query, 12) + 4; len(query) > at+15 && binary.BigEndian.Uint16(query[at+11:]) == 8 {
		option := query[at+15:]
		subnet := make([]byte, 4)
		copy(subnet, option[4:])
		what += " from " + netip.PrefixFrom(netip.AddrFrom4([4]byte(subnet)), int(option[2])).String()
		what = strings.Replace(what, homeSubnet.String(), "home", 1)
	}
	return what
}

func nameWire(name string) (out []byte) {
	for _, label := range strings.Split(name, ".") {
		out = append(append(out, byte(len(label))), label...)
	}
	return append(out, 0)
}

func ownedBy(name string, typ uint16, data []byte) []byte { // dcRecord's owner is the question
	return append(nameWire(name), dcRecord(typ, 60, data)[2:]...)
}

func (w *homeWorld) answer(via string, query []byte) []byte {
	name, _ := dnswire.Question(query)
	kind, forHome := asksFor(query), strings.HasSuffix(whatIsAsked(query), " from home")
	site, ok := w.sites[name]
	question := query[:skipName(query, 12)+4]
	reply := func(code byte, answers, authorities [][]byte) []byte {
		m := slices.Clone(question)
		m[2], m[3] = 0x81, 0x80|code
		m[7], m[9], m[11] = byte(len(answers)), byte(len(authorities)), 0
		return append(m, slices.Concat(slices.Concat(answers...), slices.Concat(authorities...))...)
	}
	zone := func(name string) [][]byte {
		for at := name; at != ""; _, at, _ = strings.Cut(at, ".") {
			if primary, ok := w.zones[at]; ok {
				return [][]byte{ownedBy(at, 6, append(append(nameWire(primary), 0), make([]byte, 20)...))}
			}
		}
		return nil
	}
	if kind == 6 {
		if _, apex := w.zones[name]; apex {
			return reply(0, zone(name), nil)
		}
		if site.alias != "" {
			return reply(0, [][]byte{dcRecord(5, 60, nameWire(site.alias))}, zone(site.alias))
		}
		return reply(0, nil, zone(name))
	}
	if !ok {
		return reply(3, nil, zone(name))
	}
	addrs, alias, service, code := site.abroad, site.alias, site.service, site.code
	if forHome {
		addrs, alias, code = site.home, site.aliasAtHome, site.codeHome
	} else if via == "direct" {
		addrs, alias, service, code = site.direct, site.aliasAtHome, site.serviceHome, 0
	}
	if code != 0 {
		return reply(code, nil, nil)
	}
	var records [][]byte
	owner := name
	if alias != "" {
		records, owner = append(records, dcRecord(5, 60, nameWire(alias))), alias
	}
	for _, a := range addrs {
		if kind == 1 && a.Is4() || kind == 28 && a.Is6() {
			records = append(records, ownedBy(owner, uint16(kind), a.AsSlice()))
		}
	}
	if kind == 65 && service != nil {
		records = append(records, ownedBy(owner, 65, service))
	}
	return reply(0, records, nil)
}

func (w *homeWorld) set(f func()) { w.mu.Lock(); defer w.mu.Unlock(); f() }

func (w *homeWorld) askedNow() []string {
	w.mu.Lock()
	defer w.mu.Unlock()
	return slices.Clone(w.asked)
}

// look asks as an application does, and tells who was asked for what, in alphabetical order.
func (w *homeWorld) look(t *testing.T, e *Engine, name string, kind uint16) (got []netip.Addr, asked []string, reply []byte) {
	t.Helper()
	before := len(w.askedNow())
	reply, err := e.ExchangeDNS(t.Context(), domesticQuery(name, kind))
	if err != nil {
		t.Fatalf("%s: %v", name, err)
	}
	synctest.Wait()
	asked = w.askedNow()[before:]
	slices.Sort(asked)
	return domesticAnswerAddrs(t, reply), asked, reply
}

func (w *homeWorld) expect(t *testing.T, e *Engine, name string, want netip.Addr, questions ...string) {
	t.Helper()
	got, asked, _ := w.look(t, e, name, siteA)
	questions = slices.Sorted(slices.Values(questions))
	if !slices.Equal(got, []netip.Addr{want}) || !slices.Equal(asked, questions) {
		t.Fatalf("%s: got %v and asked %q, want %v and %q", name, got, asked, want, questions)
	}
}

// way tells how a connection of an application goes that names the site, and one that does not.
func (w *homeWorld) way(t *testing.T, e *Engine, name string, ip netip.Addr) (named, unnamed string) {
	t.Helper()
	for i, name := range []string{name, ""} {
		conn, err := e.DialFlow(t.Context(), "tcp", netip.AddrPortFrom(ip, 443), name)
		if err != nil {
			t.Fatal(err)
		}
		_ = conn.Close()
		w.mu.Lock()
		via, _, _ := strings.Cut(w.flows[len(w.flows)-1], " ")
		w.mu.Unlock()
		if i == 0 {
			named = via
		} else {
			unnamed = via
		}
	}
	return named, unnamed
}

// Aliases or an inconclusive first SOA need parent questions.
func zoneQuestions(name, alias string) (asks []string) {
	if alias == "" {
		return []string{"node: " + name + " SOA"}
	}
	for at := name; strings.Contains(at, ".") && len(asks) < 3; _, at, _ = strings.Cut(at, ".") {
		asks = append(asks, "node: "+at+" SOA")
	}
	return asks
}

// domesticShops are sites on no list, abroad for the node, whose company is a domestic one.
var domesticShops = map[string]struct {
	name  string
	site  worldSite
	zones map[string]string // that prove it; none if what it leads to does
}{
	"a Chinese CDN serves it abroad": {
		name: "www.shop.example",
		site: worldSite{alias: "www.shop.example.w.cdn-cn.example", aliasAtHome: "www.shop.example.w.cdn-cn.example"},
	},
	"its zone is with a Chinese registrar": {
		name: "shop.example", zones: map[string]string{"shop.example": "dns9.dns-cn.example"},
	},
	"so is that of a name below it": {
		name: "api.eu.shop.example", zones: map[string]string{"shop.example": "dns9.dns-cn.example"},
	},
	"however far below it": { // the two names above do as well, nobody asks for more
		name: "v1.api.eu.shop.example", zones: map[string]string{"shop.example": "dns9.dns-cn.example"},
	},
	"a foreign CDN serves it abroad": {
		name: "www.shop.example", zones: map[string]string{"shop.example": "dns9.dns-cn.example", "cdn.example": "ns.cdn.example"},
		site: worldSite{alias: "shop.cdn.example"},
	},
	"a Chinese CDN serves it at home only": {
		name: "www.shop.example", zones: map[string]string{"shop.example": "dns9.dns-cn.example"},
		site: worldSite{aliasAtHome: "www.shop.example.w.cdn-cn.example"},
	},
	"its name alone leads elsewhere at home": {
		name: "shop.example", zones: map[string]string{"shop.example": "dns9.dns-cn.example"},
		site: worldSite{aliasAtHome: "lb.cloud.example"},
	},
	"the name above it leads elsewhere, too": {
		name: "img.www.shop.example", zones: map[string]string{"shop.example": "dns9.dns-cn.example", "cdn.example": "ns.cdn.example"},
		site: worldSite{alias: "img.cdn.example"},
	},
}

// inShops runs test for each of them. www.shop.example always leads to a foreign CDN unless it is the site itself.
func inShops(t *testing.T, change func(*Config), test func(t *testing.T, e *Engine, w *homeWorld, name string, asks []string)) {
	for what, c := range domesticShops {
		t.Run(what, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				e, w := homeEngine(t, change)
				w.sites["www.shop.example"] = worldSite{alias: "shop.cdn.example", abroad: []netip.Addr{siteAbroad}}
				c.site.abroad, c.site.home, c.site.direct = []netip.Addr{siteAbroad}, []netip.Addr{siteFromNode}, []netip.Addr{siteAtHome}
				w.sites[c.name] = c.site
				for zone, primary := range c.zones {
					w.zones[zone] = primary
				}
				asks := []string{"node: " + c.name + " A", "node: " + c.name + " A from home"}
				if c.zones != nil {
					asks = append(asks, zoneQuestions(c.name, c.site.alias)...)
				}
				test(t, e, w, c.name, asks)
			})
		})
	}
}

func TestDomesticSiteWithServersAbroad(t *testing.T) {
	inShops(t, nil, func(t *testing.T, e *Engine, w *homeWorld, name string, asks []string) {
		began := time.Now()
		w.expect(t, e, name, siteAtHome, append(asks, "direct: "+name+" A")...)
		want := 2 * moment // the first answer, with the second one, and the direct resolver's
		if len(asks) > 2 {
			want += moment // the zones all at once
		}
		if took := time.Since(began); took != want {
			t.Errorf("it took %v, want %v", took, want)
		}
		if n := w.resolver; n != 1 {
			t.Errorf("%d connections to the node's resolver", n)
		}
		if named, unnamed := w.way(t, e, name, siteAtHome); named != "direct" || unnamed != "direct" {
			t.Errorf("connections go %s, and without a name %s", named, unnamed)
		}
		w.expect(t, e, name, siteAtHome) // from memory
		// Known from now on, on any network.
		expired()
		w.expect(t, e, name, siteAtHome, "direct: "+name+" A")
		if err := e.UpdateNetwork("cellular", true); err != nil {
			t.Fatal(err)
		}
		w.expect(t, e, name, siteAtHome, "direct: "+name+" A")
		// After a week it is found out again.
		time.Sleep(8 * 24 * time.Hour)
		w.expect(t, e, name, siteAtHome, append(asks, "direct: "+name+" A")...)
	})
}

// Nothing changes for whoever does not ask for it, nor where a rule decides by port: DNS cannot know that.
func TestServersAbroadWithoutAView(t *testing.T) {
	for what, change := range map[string]func(*Config){
		"no subnet":        func(c *Config) { c.HomeSubnet = netip.Prefix{} },
		"no domestic list": func(c *Config) { c.HomeDomains = nil },
		"no second look":   func(c *Config) { c.RequeryDomesticAnswers = false },
		"rules for ports": func(c *Config) {
			c.Rules = append(c.Rules, policy.Rule{Action: policy.Direct, Ports: []uint16{123}})
		},
	} {
		t.Run(what, func(t *testing.T) {
			inShops(t, change, func(t *testing.T, e *Engine, w *homeWorld, name string, _ []string) {
				w.expect(t, e, name, siteAbroad, "node: "+name+" A")
			})
		})
	}
}

// The ECS answer and zone would otherwise qualify. The direct resolver
// must never see the name, even if it would return a domestic address.
func TestHomeViewCannotOverrideConflictingAnswers(t *testing.T) {
	const name = "www.shop.example"
	for what, c := range map[string]struct {
		alias   string
		addrs   []netip.Addr
		service []byte
	}{
		"proxied alias":          {alias: "cdn.chatgpt.com"},
		"blocked alias":          {alias: "blocked.example"},
		"local alias":            {alias: "cdn.lan"},
		"mixed":                  {addrs: []netip.Addr{siteAbroad, siteFromNode}},
		"private":                {addrs: []netip.Addr{netip.MustParseAddr("10.0.1.9")}},
		"explicit proxy address": {addrs: []netip.Addr{netip.MustParseAddr("192.0.2.7")}},
		"proxied service alias":  {alias: "cdn.chatgpt.com", service: dnService(60)[12:]},
		"service target":         {service: append([]byte{0, 1}, nameWire("cdn.chatgpt.com")...)},
		"broken service hint":    {service: []byte{0, 1, 0, 0, 4, 0, 4, 1}},
		"mixed service hints":    {service: append(append([]byte{0, 1, 0, 0, 4, 0, 8}, siteAbroad.AsSlice()...), siteFromNode.AsSlice()...)},
	} {
		t.Run(what, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				e, w := homeEngine(t, func(c *Config) {
					c.Rules = append(c.Rules, policy.Rule{Action: policy.Block, Domains: []string{"blocked.example"}},
						policy.Rule{Action: policy.Proxy, CIDRs: []string{"192.0.2.7/32"}})
				})
				w.zones["shop.example"] = "ns.dns-cn.example"
				if c.addrs == nil {
					c.addrs = []netip.Addr{siteAbroad}
				}
				w.sites[name] = worldSite{alias: c.alias, abroad: c.addrs, service: c.service,
					home: []netip.Addr{siteFromNode}, direct: []netip.Addr{siteAtHome}}
				kind := uint16(siteA)
				if c.service != nil {
					kind = siteHTTPS
				}
				got, asked, reply := w.look(t, e, name, kind)
				if e.sites.Known(name, time.Now()) || slices.ContainsFunc(asked, func(s string) bool {
					return strings.HasPrefix(s, "direct:") || strings.HasSuffix(s, " SOA")
				}) {
					t.Fatalf("unexpected disclosure or site classification: %v", asked)
				}
				want := slices.SortedFunc(slices.Values(c.addrs), netip.Addr.Compare)
				if kind == siteA && !slices.Equal(got, want) || kind == siteHTTPS && !dnswire.Found(reply) {
					t.Fatalf("lost the proxy answer: %x", reply)
				}
			})
		})
	}
}

func TestRegionalLoopbackNeedsIndependentEvidence(t *testing.T) {
	const name = "www.shop.example"
	loop := netip.MustParseAddr("127.0.0.1")
	for _, c := range []struct {
		label      string
		route      policy.Action
		zone       string
		alias      string
		ips        []netip.Addr
		wantDirect bool
	}{
		{"single placeholder", policy.Direct, "ns.dns-cn.example", "", []netip.Addr{loop}, true},
		{"no proof", policy.Direct, "unlisted.example", "", []netip.Addr{loop}, false},
		{"proxy address", policy.Proxy, "ns.dns-cn.example", "", []netip.Addr{loop}, false},
		{"blocked address", policy.Block, "ns.dns-cn.example", "", []netip.Addr{loop}, false},
		{"mixed", policy.Direct, "ns.dns-cn.example", "", []netip.Addr{loop, siteAbroad}, false},
		{"alias", policy.Direct, "ns.dns-cn.example", "img.cdn-cn.example", []netip.Addr{loop}, false},
		{"another loopback", policy.Direct, "ns.dns-cn.example", "", []netip.Addr{netip.MustParseAddr("127.0.0.2")}, false},
	} {
		t.Run(c.label, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				e, w := homeEngine(t, func(cfg *Config) {
					cfg.Rules = append(cfg.Rules, policy.Rule{Action: c.route, CIDRs: []string{"127.0.0.0/8"}})
				})
				w.zones["shop.example"] = c.zone
				w.sites[name] = worldSite{alias: c.alias, abroad: c.ips, home: []netip.Addr{siteFromNode}, direct: []netip.Addr{siteAtHome}}
				got, asked, _ := w.look(t, e, name, siteA)
				usedDirect := slices.ContainsFunc(asked, func(s string) bool { return strings.HasPrefix(s, "direct:") })
				if usedDirect != c.wantDirect || e.sites.Known(name, time.Now()) != c.wantDirect {
					t.Fatalf("wrong resolver or cache decision: %q", asked)
				}
				if c.wantDirect && !slices.Equal(got, []netip.Addr{siteAtHome}) {
					t.Fatalf("expected public home reply, got %v", got)
				}
			})
		})
	}
}

func TestUserDirectNamesDoNotProveSiteOwnership(t *testing.T) {
	const name = "www.shop.example"
	for _, alias := range []string{"", "edge.custom.example"} {
		t.Run("alias="+alias, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				e, w := homeEngine(t, func(c *Config) {
					c.Rules = append(c.Rules, policy.Rule{Action: policy.Direct, Suffixes: []string{"custom.example"}})
				})
				w.zones["shop.example"] = "ns.custom.example"
				w.sites[name] = worldSite{alias: alias, abroad: []netip.Addr{siteAbroad},
					home: []netip.Addr{siteFromNode}, direct: []netip.Addr{siteAtHome}}
				w.expect(t, e, name, siteAbroad, append(zoneQuestions(name, alias), "node: "+name+" A", "node: "+name+" A from home")...)
			})
		})
	}
}

func TestOpenChecksTheHomeSubnet(t *testing.T) {
	for subnet, want := range map[string]error{
		"202.96.209.0/24": nil, "2400:3200::/48": nil,
		"0.0.0.0/0": ErrConfig, "10.1.2.0/24": ErrConfig, "127.0.0.0/8": ErrConfig, "192.168.0.0/16": ErrConfig, "224.0.0.0/24": ErrConfig, "fc00::/48": ErrConfig,
	} {
		e, err := Open(Config{Default: policy.Proxy, HomeSubnet: netip.MustParsePrefix(subnet)}, Outbounds{})
		if !errors.Is(err, want) || (e != nil) != (want == nil) {
			t.Errorf("%s: %v", subnet, err)
		}
	}
}

// Foreign companies have servers in China, too, some behind a Chinese CDN. Their sites stay on the node, and the direct
// resolver never hears of them. This is found out once.
func TestForeignSitesStayOnTheNode(t *testing.T) {
	home, both := []netip.Addr{siteFromNode}, []netip.Addr{siteFromNode, siteAbroad}
	const name = "www.search.example"
	for what, c := range map[string]struct {
		site    worldSite
		zones   map[string]string
		inZones bool // the zone had to tell
	}{
		"no servers at home": {site: worldSite{home: []netip.Addr{siteAbroad}}},
		"some abroad for visitors from home": {
			site: worldSite{home: both}, zones: map[string]string{"search.example": "ns.dns-cn.example"},
		},
		"no address for visitors from home": {zones: map[string]string{"search.example": "ns.dns-cn.example"}},
		"no such name for visitors from home": {
			site: worldSite{codeHome: 3}, zones: map[string]string{"search.example": "ns.dns-cn.example"},
		},
		"with name servers of its own": {
			site: worldSite{home: home}, zones: map[string]string{"search.example": "ns1.search.example"}, inZones: true,
		},
		"behind a Chinese CDN at home": {
			site:    worldSite{home: home, alias: "www.search.cdn.example", aliasAtHome: "www.search.example.w.cdn-cn.example"},
			zones:   map[string]string{"search.example": "ns1.search.example", "cdn.example": "ns.cdn.example"},
			inZones: true,
		},
		"at home it leads to a chosen service": {
			site: worldSite{home: home, aliasAtHome: "cdn.chatgpt.com"}, zones: map[string]string{"search.example": "ns.dns-cn.example"},
		},
		"it leads to a domestic company of nearly the same name": {
			site:  worldSite{home: home, alias: "lb.arch.example"},
			zones: map[string]string{"search.example": "ns1.search.example", "arch.example": "ns.dns-cn.example"}, inZones: true,
		},
		"its name server has a local name": {
			site: worldSite{home: home}, zones: map[string]string{"search.example": "ns.lan"}, inZones: true,
		},
		"its name server is nowhere": {
			site: worldSite{home: home}, zones: map[string]string{"search.example": "localhost"}, inZones: true,
		},
		"only the zone of everybody is at home": {site: worldSite{home: home}, inZones: true},
		"the name server at home is that of the CDN": {
			site:  worldSite{home: home, alias: "search.cdn.example"},
			zones: map[string]string{"search.example": "ns1.search.example", "cdn.example": "ns.dns-cn.example"}, inZones: true,
		},
	} {
		t.Run(what, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				e, w := homeEngine(t, nil)
				c.site.abroad, c.site.direct = []netip.Addr{siteAbroad}, home
				w.sites[name] = c.site
				for zone, primary := range c.zones {
					w.zones[zone] = primary
				}
				all := []string{"node: " + name + " A", "node: " + name + " A from home"}
				if c.inZones {
					if len(c.zones) == 0 { // the single-label root is inconclusive
						all = append(all, "node: "+name+" SOA", "node: search.example SOA")
					} else {
						all = append(all, zoneQuestions(name, c.site.alias)...)
					}
				}
				w.expect(t, e, name, siteAbroad, all...)
				if named, unnamed := w.way(t, e, name, siteAbroad); named != "node" || unnamed != "node" {
					t.Errorf("connections go %s, and without a name %s", named, unnamed)
				}
				for range 3 {
					expired()
					w.expect(t, e, name, siteAbroad, "node: "+name+" A")
				}
				time.Sleep(25 * time.Hour)
				w.expect(t, e, name, siteAbroad, all...)
			})
		})
	}
}

// What needs no second look gets none: a rule decides, or the address is a domestic one for everybody.
func TestListedSitesAreNotLookedAtFromHome(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		e, w := homeEngine(t, nil)
		for _, name := range []string{"api.chatgpt.com", "www.bilibili.com", "plain"} {
			w.sites[name] = worldSite{abroad: []netip.Addr{siteAbroad}, home: []netip.Addr{siteFromNode}, direct: []netip.Addr{siteAtHome}}
		}
		w.expect(t, e, "api.chatgpt.com", siteAbroad, "node: api.chatgpt.com A")
		w.expect(t, e, "www.bilibili.com", siteAtHome, "direct: www.bilibili.com A")
		w.expect(t, e, "plain", siteAbroad, "node: plain A")
	})
}

// One verdict for all that is asked about a site at the same time, and one question to find out.
func TestOneViewForAllRecords(t *testing.T) {
	hint := func(a netip.Addr) []byte { return append([]byte{0, 1, 0, 0, 4, 0, 4}, a.AsSlice()...) }
	for what, c := range map[string]struct {
		direct  []byte // the record that the direct resolver has
		silent  bool
		service bool // is delivered
	}{
		"none at home":          {nil, false, false},
		"one at home":           {hint(siteAtHome), false, true},
		"one that leads abroad": {hint(siteAbroad), false, false},
		"none that is known of": {hint(siteAtHome), true, false},
	} {
		t.Run(what, func(t *testing.T) {
			inShops(t, func(c *Config) { c.IPv4Only = false }, func(t *testing.T, e *Engine, w *homeWorld, name string, asks []string) {
				site := w.sites[name]
				site.service, site.serviceHome = hint(siteAbroad), c.direct
				site.abroad = append(site.abroad, netip.MustParseAddr("2001:db8::9"))
				w.sites[name] = site
				w.late = func(asked string) time.Duration {
					if c.silent && asked == "direct: "+name+" HTTPS" {
						return -1
					}
					return moment
				}
				replies := map[uint16][]byte{}
				var mu sync.Mutex
				var all sync.WaitGroup
				for _, kind := range []uint16{siteA, siteAAAA, siteHTTPS} {
					all.Go(func() {
						reply, err := e.ExchangeDNS(t.Context(), domesticQuery(name, kind))
						if err != nil {
							t.Errorf("kind %d: %v", kind, err)
							return
						}
						mu.Lock()
						defer mu.Unlock()
						replies[kind] = reply
					})
				}
				all.Wait()
				asked := w.askedNow()
				for _, once := range asks {
					if n := len(slices.DeleteFunc(slices.Clone(asked), func(s string) bool { return s != once })); n != 1 {
						t.Errorf("%q was asked %d times", once, n)
					}
				}
				if got := domesticAnswerAddrs(t, replies[siteA]); !slices.Equal(got, []netip.Addr{siteAtHome}) {
					t.Errorf("the address is %v", got)
				}
				if got := domesticAnswerAddrs(t, replies[siteAAAA]); len(got) != 0 {
					t.Errorf("the IPv6 address is %v, and there is none at home", got)
				}
				if reply := replies[siteHTTPS]; reply[3]&0x0f != 0 || dnswire.Found(reply) != c.service {
					t.Errorf("the record of the service is %x", reply)
				}
				// The same later, when the site is known.
				expired()
				if _, asked, reply := w.look(t, e, name, siteHTTPS); reply[3]&0x0f != 0 || dnswire.Found(reply) != c.service {
					t.Errorf("later the record of the service is %x", reply)
				} else if c.service && !slices.Equal(asked, []string{"direct: " + name + " HTTPS"}) {
					t.Errorf("later %q was asked", asked)
				}
			})
		})
	}
}

// Whichever record is asked for first finds out for all of them.
func TestAnyRecordMakesTheSiteKnown(t *testing.T) {
	for _, kind := range []uint16{siteAAAA, siteHTTPS} {
		t.Run(fmt.Sprint(kind), func(t *testing.T) {
			inShops(t, func(c *Config) { c.IPv4Only = false }, func(t *testing.T, e *Engine, w *homeWorld, name string, _ []string) {
				site := w.sites[name]
				site.service, site.abroad = dnService(60)[12:], append(site.abroad, netip.MustParseAddr("2001:db8::9"))
				w.sites[name] = site
				w.look(t, e, name, kind)
				w.expect(t, e, name, siteAtHome, "direct: "+name+" A")
			})
		})
	}
}

// The IPv6 address at home of a domestic site may be a foreign one. Then it stays with the node, and says nothing about the
// rest of the site.
func TestForeignIPv6AddressAtHome(t *testing.T) {
	inShops(t, func(c *Config) { c.IPv4Only = false }, func(t *testing.T, e *Engine, w *homeWorld, name string, _ []string) {
		site, abroad := w.sites[name], netip.MustParseAddr("2001:db8::9")
		site.abroad, site.direct = append(site.abroad, abroad), append(site.direct, netip.MustParseAddr("2001:db8::77"))
		w.sites[name] = site
		for range 2 {
			if got, _, _ := w.look(t, e, name, siteAAAA); !slices.Equal(got, []netip.Addr{abroad}) {
				t.Errorf("the IPv6 address is %v", got)
			}
			if got, _, _ := w.look(t, e, name, siteA); !slices.Equal(got, []netip.Addr{siteAtHome}) {
				t.Errorf("the address is %v", got)
			}
			expired()
		}
	})
}

// A browser that asks for the record of the service alone gets the same verdict. Where the node finds none, nobody waits.
func TestServiceRecordAlone(t *testing.T) {
	inShops(t, nil, func(t *testing.T, e *Engine, w *homeWorld, name string, asks []string) {
		w.late = func(asked string) time.Duration {
			if strings.HasSuffix(asked, "from home") {
				return 200 * time.Millisecond
			}
			return 0
		}
		began := time.Now()
		if _, _, reply := w.look(t, e, name, siteHTTPS); dnswire.Found(reply) || time.Since(began) != 0 {
			t.Fatalf("got %x after %v", reply, time.Since(began))
		}
		site := w.sites[name]
		site.service, site.serviceHome = dnService(60)[12:], dnService(60)[12:]
		w.set(func() { w.sites[name] = site })
		_, asked, reply := w.look(t, e, name, siteHTTPS)
		if !dnswire.Found(reply) || !slices.Contains(asked, "direct: "+name+" HTTPS") {
			t.Fatalf("got %x and asked %q", reply, asked)
		}
	})
}

// Nobody waits long for the second look, and what was not found out is not remembered.
func TestViewFromHomeThatFails(t *testing.T) {
	const name = "shop.example"
	never := func(which string) func(string) time.Duration {
		return func(asked string) time.Duration {
			if strings.HasSuffix(asked, which) {
				return -1
			}
			return moment
		}
	}
	all := []string{"node: shop.example A", "node: shop.example A from home", "node: shop.example SOA", "direct: shop.example A"}
	for what, c := range map[string]struct {
		break_ func(w *homeWorld, site *worldSite)
		took   time.Duration
		asked  []string
		abroad bool // is remembered
	}{
		"no answer for a visitor from home": {
			func(w *homeWorld, _ *worldSite) { w.late = never("from home") }, 400 * time.Millisecond, all[:2], false},
		"a failure for a visitor from home": {
			func(_ *homeWorld, s *worldSite) { s.codeHome = 2 }, 0, all[:2], false},
		"no answer about the zone": {
			func(w *homeWorld, _ *worldSite) { w.late = never("SOA") }, 1500 * time.Millisecond, all[:3], false},
		"the direct resolver is out of reach": {
			func(w *homeWorld, _ *worldSite) { w.noDirect = true }, 2 * time.Second, all[:3], false},
		"the direct resolver is silent": {
			func(w *homeWorld, _ *worldSite) { w.late = never("direct: shop.example A") }, 2 * time.Second, nil, false},
		"the direct resolver leads abroad": {
			func(_ *homeWorld, s *worldSite) { s.direct = []netip.Addr{netip.MustParseAddr("203.0.113.66")} }, 0, all, true},
		"the direct resolver leads nowhere": {
			func(_ *homeWorld, s *worldSite) { s.direct = nil }, 0, all, true},
	} {
		t.Run(what, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				e, w := homeEngine(t, nil)
				w.zones[name] = "dns9.dns-cn.example"
				good := worldSite{abroad: []netip.Addr{siteAbroad}, home: []netip.Addr{siteFromNode}, direct: []netip.Addr{siteAtHome}}
				site := good
				c.break_(w, &site)
				w.sites[name] = site
				began := time.Now()
				got, asked, _ := w.look(t, e, name, siteA)
				if took := time.Since(began); !slices.Equal(got, []netip.Addr{siteAbroad}) || took > c.took+4*moment {
					t.Fatalf("got %v after %v", got, took)
				}
				want := slices.Sorted(slices.Values(c.asked))
				if c.asked != nil && !slices.Equal(asked, want) {
					t.Fatalf("asked %q, want %q", asked, want)
				}
				if named, unnamed := w.way(t, e, name, siteAbroad); named != "node" || unnamed != "node" {
					t.Errorf("connections go %s, and without a name %s", named, unnamed)
				}
				w.set(func() { w.sites[name], w.late, w.noDirect = good, soon, false })
				expired()
				if c.abroad {
					w.expect(t, e, name, siteAbroad, "node: shop.example A")
				} else {
					w.expect(t, e, name, siteAtHome, all...)
				}
			})
		})
	}
}

// A view belongs to the network that it began on. After a change the name is looked at anew, whoever still waits for the old
// one.
func TestViewEndsWithItsNetwork(t *testing.T) {
	inShops(t, nil, func(t *testing.T, e *Engine, w *homeWorld, name string, asks []string) {
		epoch := e.dnsEpoch
		old := e.viewFromHome(name, epoch)
		synctest.Wait()
		if asked := w.askedNow(); old == nil || !slices.Equal(asked, []string{"node: " + name + " A from home"}) {
			t.Fatalf("asked %q", asked)
		}
		if err := e.UpdateNetwork("cellular", true); err != nil {
			t.Fatal(err)
		}
		if e.viewFromHome(name, epoch) != nil {
			t.Error("a view of a network that is gone")
		}
		w.expect(t, e, name, siteAtHome, append(asks, "direct: "+name+" A")...)
		next := e.viewFromHome(name, epoch+1)
		if e.leaveView(name, old); next == nil || e.dnsViews[name] != next {
			t.Error("the end of the old view has ended the new one")
		}
		if e.leaveView(name, next); len(e.dnsViews) != 0 {
			t.Error("a view is left")
		}
	})
}

// The answer for a visitor from home may take longer than the first one, within limits.
func TestViewFromHomeMayTakeAMoment(t *testing.T) {
	inShops(t, nil, func(t *testing.T, e *Engine, w *homeWorld, name string, asks []string) {
		w.late = func(asked string) time.Duration {
			switch {
			case strings.HasSuffix(asked, "from home"):
				return 450 * time.Millisecond
			case strings.HasSuffix(asked, "SOA"):
				return 300 * time.Millisecond
			}
			return 100 * time.Millisecond
		}
		began := time.Now()
		w.expect(t, e, name, siteAtHome, append(asks, "direct: "+name+" A")...)
		want := 450*time.Millisecond + 100*time.Millisecond
		if len(asks) > 2 {
			want += 300 * time.Millisecond // all at once
		}
		if took := time.Since(began); took != want {
			t.Errorf("it took %v, want %v", took, want)
		}
	})
}

// A foreign site is not held up by a question that was answered before the first one.
func TestForeignSiteIsNotHeldUp(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		e, w := homeEngine(t, nil)
		w.sites["news.example"] = worldSite{abroad: []netip.Addr{siteAbroad}, home: []netip.Addr{siteAbroad}}
		w.late = func(asked string) time.Duration {
			if strings.HasSuffix(asked, "from home") {
				return 100 * time.Millisecond
			}
			return 160 * time.Millisecond
		}
		began := time.Now()
		w.expect(t, e, "news.example", siteAbroad, "node: news.example A", "node: news.example A from home")
		if took := time.Since(began); took != 160*time.Millisecond {
			t.Errorf("it took %v", took)
		}
	})
}

// What is no address leads nowhere, and is delivered as it came.
func TestNoAnswerIsNotLookedAt(t *testing.T) {
	for what, c := range map[string]struct {
		site worldSite
		code byte
	}{
		"no such name":  {worldSite{code: 3}, 3},
		"a failure":     {worldSite{code: 2}, 2},
		"no address":    {worldSite{}, 0},
		"only an alias": {worldSite{alias: "shop.w.cdn-cn.example"}, 0},
	} {
		t.Run(what, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				e, w := homeEngine(t, nil)
				c.site.home, c.site.direct = []netip.Addr{siteFromNode}, []netip.Addr{siteAtHome}
				w.sites["shop.example"] = c.site
				w.late = func(asked string) time.Duration {
					if strings.HasSuffix(asked, "from home") {
						return time.Second
					}
					return moment
				}
				began := time.Now()
				got, asked, reply := w.look(t, e, "shop.example", siteA)
				if len(got) != 0 || reply[3]&0x0f != c.code || time.Since(began) != moment {
					t.Fatalf("got %v, code %d, after %v", got, reply[3]&0x0f, time.Since(began))
				}
				if want := []string{"node: shop.example A", "node: shop.example A from home"}; !slices.Equal(asked, want) {
					t.Fatalf("asked %q", asked)
				}
				if e.sites.Abroad("shop.example", time.Now()) || e.sites.Known("shop.example", time.Now()) || len(e.dnsViews) != 0 {
					t.Error("something is left of it")
				}
				time.Sleep(2 * time.Second) // the late answer comes to nobody
			})
		})
	}
}

// The second look never costs a connection: a resolver that answers one question on each gets only the first one.
func TestViewFromHomeNeedsTheSharedConnection(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		e, w := homeEngine(t, nil)
		w.single = true
		for i := range 12 {
			w.sites[fmt.Sprintf("news%d.example", i)] = worldSite{abroad: []netip.Addr{siteAbroad}, home: []netip.Addr{siteAbroad}}
		}
		for i := range 12 {
			before := w.resolver
			if got, _, _ := w.look(t, e, fmt.Sprintf("news%d.example", i), siteA); !slices.Equal(got, []netip.Addr{siteAbroad}) {
				t.Fatalf("lookup %d got %v", i, got)
			}
			if n := w.resolver - before; i >= dnsShareRefusals && n != 1 {
				t.Errorf("lookup %d took %d connections", i, n)
			}
		}
	})
}

// Google's resolver answers 1,000 on each and ends it then, in the middle of its work. The sites that come later are looked
// at from home as well: after three such ends none was, until the network changed.
func TestViewFromHomeOutlivesItsConnections(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		e, w := homeEngine(t, nil)
		w.most = 23
		const pages, names = 12, 10
		for i := range pages * names {
			name := fmt.Sprintf("shop%d.example", i)
			w.zones[name] = "dns9.dns-cn.example"
			w.sites[name] = worldSite{abroad: []netip.Addr{siteAbroad}, home: []netip.Addr{siteFromNode}, direct: []netip.Addr{siteAtHome}}
		}
		for page := range pages {
			var all sync.WaitGroup
			for i := range names {
				all.Go(func() {
					name := fmt.Sprintf("shop%d.example", page*names+i)
					reply, err := e.ExchangeDNS(t.Context(), dnswire.Ask(name, 1, netip.Prefix{}))
					if err != nil {
						t.Error(name, err)
						return
					}
					found := map[netip.Addr]uint32{}
					collectAnswerAddrs(reply, found)
					if _, ok := found[siteAtHome]; !ok || len(found) != 1 {
						t.Errorf("%s got %v", name, found)
					}
				})
			}
			all.Wait()
		}
		if want := 3*pages*names/w.most + 1; w.resolver > want+pages { // some questions are asked twice
			t.Errorf("%d connections to the resolver, want about %d", w.resolver, want)
		}
	})
}

// A network that is gone ends the second look, and what it would have found out.
func TestNetworkChangeEndsAView(t *testing.T) {
	for _, stuck := range []string{"from home", "SOA", "direct: shop.example A"} {
		t.Run(stuck, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				e, w := homeEngine(t, nil)
				w.zones["shop.example"] = "dns9.dns-cn.example"
				w.sites["shop.example"] = worldSite{abroad: []netip.Addr{siteAbroad}, home: []netip.Addr{siteFromNode}, direct: []netip.Addr{siteAtHome}}
				w.late = func(asked string) time.Duration {
					if strings.HasSuffix(asked, stuck) {
						return -1
					}
					return 0
				}
				done := make(chan error, 1)
				go func() {
					_, err := e.ExchangeDNS(t.Context(), domesticQuery("shop.example", siteA))
					done <- err
				}()
				synctest.Wait()
				began := time.Now()
				if err := e.UpdateNetwork("cellular", true); err != nil {
					t.Fatal(err)
				}
				if err := <-done; !errors.Is(err, ErrChanged) || time.Since(began) != 0 {
					t.Fatalf("it ended with %v after %v", err, time.Since(began))
				}
				synctest.Wait()
				if e.sites.Abroad("shop.example", time.Now()) || e.sites.Known("shop.example", time.Now()) || len(e.dnsViews) != 0 {
					t.Error("something is left of it")
				}
				w.set(func() { w.late = soon })
				if got, _, _ := w.look(t, e, "shop.example", siteA); !slices.Equal(got, []netip.Addr{siteAtHome}) {
					t.Fatalf("then it got %v", got)
				}
			})
		})
	}
}

// The one who asked first gives up. The others still get the verdict.
func TestViewOutlivesWhoBeganIt(t *testing.T) {
	inShops(t, nil, func(t *testing.T, e *Engine, w *homeWorld, name string, _ []string) {
		site := w.sites[name]
		site.service = dnService(60)[12:]
		w.sites[name] = site
		w.late = func(asked string) time.Duration {
			if strings.HasSuffix(asked, "from home") {
				return 300 * time.Millisecond
			}
			return 200 * time.Millisecond
		}
		first, giveUp := context.WithCancel(t.Context())
		gone := make(chan error, 1)
		go func() {
			_, err := e.ExchangeDNS(first, domesticQuery(name, siteHTTPS))
			gone <- err
		}()
		time.Sleep(100 * time.Millisecond)
		var got []netip.Addr
		done := make(chan struct{})
		go func() {
			defer close(done)
			got, _, _ = w.look(t, e, name, siteA)
		}()
		time.Sleep(150 * time.Millisecond)
		giveUp()
		if err := <-gone; !errors.Is(err, context.Canceled) {
			t.Fatalf("the first one got %v", err)
		}
		if <-done; !slices.Equal(got, []netip.Addr{siteAtHome}) {
			t.Fatalf("the other one got %v", got)
		}
		if len(e.dnsViews) != 0 {
			t.Error("the view is still there")
		}
	})
}

// The core that takes the place of another goes on with what that one found out, either way.
func TestViewsPassToTheNextEngine(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		kept := new(Addresses)
		for round, asks := range [][]string{{" A", " A from home", " SOA"}, {" A"}} {
			e, w := homeEngine(t, func(c *Config) { c.Addresses = kept })
			w.zones["shop.example"], w.zones["search.example"] = "dns9.dns-cn.example", "ns1.search.example"
			site := worldSite{abroad: []netip.Addr{siteAbroad}, home: []netip.Addr{siteFromNode}, direct: []netip.Addr{siteAtHome}}
			w.sites["shop.example"], w.sites["search.example"] = site, site
			shop, search := []string{"direct: shop.example A"}, []string{}
			for _, a := range asks {
				search = append(search, "node: search.example"+a)
				if round == 0 {
					shop = append(shop, "node: shop.example"+a)
				}
			}
			w.expect(t, e, "shop.example", siteAtHome, shop...)
			w.expect(t, e, "search.example", siteAbroad, search...)
			_ = e.Close()
		}
	})
}

// Hundreds of names at once: each is asked for once from home, no more are looked at than there is room for, and nothing is
// left behind.
func TestManyViewsAtOnce(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		e, w := homeEngine(t, nil)
		w.late = func(string) time.Duration { return 50 * time.Millisecond }
		const names, askers = 200, 4
		for i := range names {
			site := worldSite{abroad: []netip.Addr{siteAbroad}, home: []netip.Addr{siteFromNode}, direct: []netip.Addr{siteAtHome}}
			if i%2 == 0 {
				site.alias = "x.w.cdn-cn.example"
			}
			w.sites[fmt.Sprintf("site%d.example", i)] = site
		}
		var all sync.WaitGroup
		for i := range names {
			for j := range askers {
				all.Go(func() {
					q := domesticQuery(fmt.Sprintf("site%d.example", i), siteA)
					q[1], q[3] = byte(j), byte(j%2)<<4 // two of them ask for checked answers
					reply, err := e.ExchangeDNS(t.Context(), q)
					if err != nil {
						t.Errorf("site %d: %v", i, err)
						return
					}
					got := domesticAnswerAddrs(t, reply)
					if len(got) != 1 || got[0] != siteAbroad && (got[0] != siteAtHome || i%2 != 0) {
						t.Errorf("site %d: %v", i, got)
					}
				})
			}
		}
		all.Wait()
		synctest.Wait()
		seen := map[string]int{}
		for _, asked := range w.askedNow() {
			if strings.HasSuffix(asked, "from home") {
				seen[asked]++
			}
		}
		if len(seen) != maxHomeViews {
			t.Errorf("%d names were looked at, want %d", len(seen), maxHomeViews)
		}
		for asked, n := range seen {
			if n != 1 {
				t.Errorf("%q was asked %d times", asked, n)
			}
		}
		if len(e.dnsViews) != 0 {
			t.Errorf("%d views are left", len(e.dnsViews))
		}
	})
}

func TestReviewedHomeCandidate(t *testing.T) {
	const host = "shop.example"
	for _, tc := range []string{"verified", "subdomain", "proxy", "blocked", "no pack", "mixed direct", "private direct", "alias conflict", "loopback", "resolver down", "known foreign"} {
		t.Run(tc, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				hints := []string{host}
				e, w := homeEngine(t, func(c *Config) {
					c.HomeCandidates = hints
					switch tc {
					case "no pack":
						c.HomeDomains = nil
					case "proxy", "blocked":
						a := policy.Proxy
						if tc == "blocked" {
							a = policy.Block
						}
						c.Rules = append(c.Rules, policy.Rule{Domains: []string{host}, Action: a})
					case "loopback":
						c.Rules = append(c.Rules, policy.Rule{CIDRs: []string{"127.0.0.0/8"}, Action: policy.Direct})
					}
				})
				hints[0] = "modified.example"
				name := host
				s := worldSite{abroad: []netip.Addr{siteAbroad}, home: []netip.Addr{siteAbroad}, direct: []netip.Addr{siteAtHome}}
				want := siteAbroad
				if tc == "subdomain" {
					name = "cdn." + name
				}
				ask := []string{"node: " + name + " A"}
				switch tc {
				case "verified":
					want = siteAtHome
					ask = append(ask, "direct: "+name+" A")
				case "subdomain":
					ask = append(ask, "node: "+name+" A from home")
				case "mixed direct":
					s.direct = append(s.direct, siteAbroad)
					ask = append(ask, "direct: "+name+" A")
				case "private direct":
					s.direct = []netip.Addr{netip.MustParseAddr("10.0.0.1")}
					ask = append(ask, "direct: "+name+" A")
				case "alias conflict":
					s.alias = "cdn.chatgpt.com"
				case "loopback":
					want = netip.MustParseAddr("127.0.0.1")
					s.abroad = []netip.Addr{want}
				case "resolver down":
					w.noDirect = true
				case "known foreign":
					e.sites.AddAbroad(name, time.Now())
				case "blocked":
					if _, err := e.ExchangeDNS(t.Context(), domesticQuery(name, siteA)); !errors.Is(err, ErrBlocked) || len(w.askedNow()) != 0 {
						t.Fatalf("block: %v %v", err, w.askedNow())
					}
					return
				}
				w.sites[name] = s
				w.expect(t, e, name, want, ask...)
				if (tc == "verified") != e.sites.Known(name, time.Now()) {
					t.Fatal("unexpected domestic cache entry")
				}
				if tc == "verified" {
					if n, u := w.way(t, e, name, want); n != "direct" || u != "direct" {
						t.Fatalf("named=%s unnamed=%s", n, u)
					}
				}
			})
		})
	}
}

// A reviewed hostname alone does not prove a local route. Keep a useful
// node reply until a matching public address has actually been verified.
func TestCandidateWithoutAddressEvidence(t *testing.T) {
	for _, kind := range []uint16{siteAAAA, siteHTTPS} {
		for _, offline := range []bool{false, true} {
			t.Run(fmt.Sprintf("kind%d/offline%v", kind, offline), func(t *testing.T) {
				synctest.Test(t, func(t *testing.T) {
					const host = "shop.example"
					e, w := homeEngine(t, func(c *Config) { c.HomeCandidates = []string{host}; c.IPv4Only = false })
					foreign := netip.MustParseAddr("2001:db8::123")
					w.sites[host] = worldSite{abroad: []netip.Addr{foreign}, service: []byte{0, 1, 0}}
					w.noDirect = offline
					got, _, reply := w.look(t, e, host, kind)
					if kind == siteAAAA && !slices.Equal(got, []netip.Addr{foreign}) || kind == siteHTTPS && !dnswire.Found(reply) || e.sites.Known(host, time.Now()) {
						t.Fatal("unconfirmed candidate lost the node reply or was remembered")
					}
				})
			})
		}
	}
}

// A page may use many aliases under the same two parents. Each name still
// needs its own answer, including any more specific zone that rules out home.
func TestHomeZoneSiblingBurst(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		e, w := homeEngine(t, nil)
		const count = 16
		var names [count]string
		site := worldSite{alias: "edge.cdn.example", abroad: []netip.Addr{siteAbroad},
			home: []netip.Addr{siteFromNode}, direct: []netip.Addr{siteAtHome}}
		w.zones["shop.example"] = "ns.dns-cn.example"
		w.zones["cdn.example"] = "ns.cdn.example"
		w.sites["edge.shop.example"] = site
		for i := range names {
			names[i] = fmt.Sprintf("img%d.edge.shop.example", i)
			w.sites[names[i]] = site
		}
		w.zones[names[0]] = "ns.foreign.example"
		began := time.Now()
		var replies [count]<-chan batchResult
		for i, name := range names {
			replies[i] = batchAsk(t.Context(), e, domesticQuery(name, siteA))
		}
		for i, ch := range replies {
			r := batchNext(t, ch)
			want := siteAtHome
			if i == 0 {
				want = siteAbroad
			}
			if r.err != nil || !slices.Equal(domesticAnswerAddrs(t, r.packet), []netip.Addr{want}) {
				t.Fatalf("%s: wrong reply %x, %v", names[i], r.packet, r.err)
			}
		}
		synctest.Wait()
		if elapsed := time.Since(began); elapsed != 3*moment {
			t.Fatalf("cold lookup took %v", elapsed)
		}
		counts := map[string]int{}
		queries := w.askedNow()
		for _, q := range queries {
			if strings.HasSuffix(q, " SOA") {
				counts[q]++
			}
		}
		t.Logf("%d siblings: %d total queries, parent SOA counts %d and %d", count, len(queries),
			counts["node: edge.shop.example SOA"], counts["node: shop.example SOA"])
		if len(counts) != count+2 || len(queries) != 2*count+count+2+(count-1) ||
			slices.Contains(queries, "direct: "+names[0]+" A") {
			t.Fatalf("unexpected queries: %v", queries)
		}
		// Finished questions cannot supply evidence to a later sibling.
		const late = "late.edge.shop.example"
		w.set(func() {
			w.sites[late] = site
			w.zones["shop.example"] = "ns.foreign.example"
		})
		w.expect(t, e, late, siteAbroad, "node: "+late+" A", "node: "+late+" A from home",
			"node: "+late+" SOA", "node: edge.shop.example SOA", "node: shop.example SOA")
	})
}

func TestHomeZoneWaiters(t *testing.T) {
	const first, next, parent = "a.shop.example", "b.shop.example", "shop.example"
	for _, mode := range []string{"cancel first", "reset", "timeout"} {
		t.Run(mode, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				e, w := homeEngine(t, func(c *Config) {
					c.Rules = append(c.Rules, policy.Rule{Action: policy.Direct, Domains: []string{parent}})
				})
				w.zones[parent] = "ns.dns-cn.example"
				for _, name := range []string{first, next} {
					w.sites[name] = worldSite{alias: "edge.cdn.example", abroad: []netip.Addr{siteAbroad},
						home: []netip.Addr{siteFromNode}, direct: []netip.Addr{siteAtHome}}
				}
				w.late = func(q string) time.Duration {
					if q == "node: shop.example SOA" {
						if mode == "timeout" {
							return -1
						}
						return 10 * moment
					}
					return moment
				}
				ctx, cancel := context.WithCancel(t.Context())
				defer cancel()
				began := time.Now()
				a := batchAsk(ctx, e, domesticQuery(first, siteA))
				time.Sleep(3 * moment)
				b := batchAsk(t.Context(), e, domesticQuery(next, siteA))
				time.Sleep(3 * moment)
				// An application asking the identical question has a direct rule.
				if _, err := e.ExchangeDNS(t.Context(), dnswire.Ask(parent, 6, netip.Prefix{})); err != nil {
					t.Fatal(err)
				}
				asked := w.askedNow()
				probes := 0
				for _, q := range asked {
					if q == "node: shop.example SOA" {
						probes++
					}
				}
				if !slices.Contains(asked, "direct: shop.example SOA") || probes != 1 {
					t.Fatalf("wrong resolver or repeated probe: %v", asked)
				}
				switch mode {
				case "cancel first":
					cancel()
					if r := batchNext(t, a); !errors.Is(r.err, context.Canceled) {
						t.Fatalf("first: %v", r.err)
					}
					if r := batchNext(t, b); r.err != nil || !slices.Equal(domesticAnswerAddrs(t, r.packet), []netip.Addr{siteAtHome}) {
						t.Fatalf("second: %v, %x", r.err, r.packet)
					}
				case "reset":
					e.ResetDNS()
					for _, ch := range []<-chan batchResult{a, b} {
						if r := batchNext(t, ch); !errors.Is(r.err, ErrChanged) {
							t.Fatalf("survived reset: %v", r.err)
						}
					}
					time.Sleep(10 * moment) // let the late answer reach the retired pipe
				case "timeout":
					for i, ch := range []<-chan batchResult{a, b} {
						r := batchNext(t, ch)
						if r.err != nil || !slices.Equal(domesticAnswerAddrs(t, r.packet), []netip.Addr{siteAbroad}) ||
							time.Since(began) != homeZoneLimit+time.Duration(1+3*i)*moment {
							t.Fatalf("waiter %d: %v, %x after %v", i, r.err, r.packet, time.Since(began))
						}
					}
				}
				synctest.Wait()
				if len(e.dnsParents) != 0 || len(e.dnsViews) != 0 {
					t.Fatal("left an outstanding probe")
				}
				for _, name := range []string{first, next} {
					if e.sites.Abroad(name, time.Now()) || e.sites.Known(name, time.Now()) != (name == next && mode == "cancel first") {
						t.Fatalf("incorrect verdict for %s", name)
					}
				}
			})
		})
	}
}
