//go:build singbox

package engine

import (
	"context"
	"encoding/binary"
	"encoding/json"
	"io"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"testing"

	minibox "linkflow.local/mini-box"
	"linkflow.local/mini-box/dnswire"
	"linkflow.local/mini-box/policy"
)

// Domestic sites with servers abroad (mini-box, dns_from_home.go), with the App's own plan and the rule pack it ships. The
// sample is what public resolvers said on 2026-12-25 about public sites that look foreign from abroad and domestic to a
// visitor from miniHomeSubnet: "chinese" are 45 of 150 names of domestic sites that were on no list, "foreign" and "other"
// come from about 1,070 names of foreign companies, news sites and overseas editions.

type homeSample struct {
	Names map[string]struct {
		Kind         string
		Abroad, Home []string // where it leads to, and the addresses
	}
	Zones map[string][2]string // of the name: the zone it is in, and that zone's primary name server
}

func readHomeSample(t *testing.T) (s homeSample) {
	t.Helper()
	raw, err := os.ReadFile(filepath.Join("testdata", "home_sites.json"))
	if err == nil {
		err = json.Unmarshal(raw, &s)
	}
	if err != nil || len(s.Names) != 89 {
		t.Fatalf("%d names, %v", len(s.Names), err)
	}
	return s
}

func shippedPlan(t *testing.T) miniSpec {
	t.Helper()
	raw, err := os.ReadFile(filepath.Join("testdata", "mini_routing", "overseas_files.json"))
	if err != nil {
		t.Fatal(err)
	}
	r, err := parseMiniRouting(raw, bundledRuleFiles)
	if err != nil {
		t.Fatal(err)
	}
	spec := testMiniBackendSpec()
	spec.Routing = &r
	spec.LocalDNS = netip.MustParseAddrPort("192.0.2.3:53")
	return spec
}

func sampleName(name string) (out []byte) {
	for _, label := range strings.Split(name, ".") {
		out = append(append(out, byte(len(label))), label...)
	}
	return append(out, 0)
}

func sampleRecord(owner string, typ byte, data []byte) []byte {
	out := append(sampleName(owner), 0, typ, 0, 1, 0, 0, 1, 44, byte(len(data)>>8), byte(len(data)))
	return append(out, data...)
}

// answer is what the resolver says: forHome to a visitor from the subnet, and that is what the direct resolver says as well.
func (s homeSample) answer(query []byte, forHome bool) []byte {
	name, _ := dnswire.Question(query)
	end := 12 + len(sampleName(name)) + 4
	reply := slices.Clone(query[:end])
	reply[2], reply[3], reply[11] = 0x81, 0x80, 0
	if query[end-3] == 6 {
		if zone, ok := s.Zones[name]; ok {
			reply[9] = 1
			return append(reply, sampleRecord(zone[0], 6, append(append(sampleName(zone[1]), 0), make([]byte, 20)...))...)
		}
		return reply
	}
	leads := s.Names[name].Abroad
	if forHome {
		leads = s.Names[name].Home
	}
	for _, to := range leads {
		reply[7]++
		if ip, err := netip.ParseAddr(to); err == nil {
			reply = append(reply, sampleRecord(name, 1, ip.AsSlice())...)
		} else {
			reply = append(reply, sampleRecord(name, 5, sampleName(to))...)
			name = to
		}
	}
	return reply
}

type sampleResolvers struct {
	homeSample
	mu     sync.Mutex
	direct []string // the names that the direct resolver has heard
	subnet map[string]int
}

func (r *sampleResolvers) dial(via string) minibox.DialFunc {
	return func(_ context.Context, network, _ string) (net.Conn, error) {
		near, far := net.Pipe()
		go func() {
			defer far.Close()
			for {
				query := make([]byte, 1500)
				if network == "tcp" {
					var size [2]byte
					if _, err := io.ReadFull(far, size[:]); err != nil {
						return
					}
					query = query[:binary.BigEndian.Uint16(size[:])]
					if _, err := io.ReadFull(far, query); err != nil {
						return
					}
				} else if n, err := far.Read(query); err != nil {
					return
				} else {
					query = query[:n]
				}
				name, _ := dnswire.Question(query)
				r.mu.Lock()
				forHome := via == "direct"
				if forHome {
					r.direct = append(r.direct, name)
				} else if at := 12 + len(sampleName(name)) + 4 + 15; len(query) > at {
					forHome = true
					r.subnet[string(query[at:])]++
				}
				r.mu.Unlock()
				reply := r.answer(query, forHome)
				if network == "tcp" {
					reply = append(binary.BigEndian.AppendUint16(nil, uint16(len(reply))), reply...)
				}
				if _, err := far.Write(reply); err != nil {
					return
				}
			}
		}()
		return near, nil
	}
}

func TestRealSitesSeenFromHome(t *testing.T) {
	sample := readHomeSample(t)
	r := &sampleResolvers{homeSample: sample, subnet: map[string]int{}}
	cfg := miniConfig(shippedPlan(t))
	cfg.ProxyDNSTLS = false
	e, err := minibox.Open(cfg, minibox.Outbounds{Proxy: r.dial("node"), Direct: r.dial("direct"), Extra: map[string]minibox.DialFunc{}})
	if err != nil {
		t.Fatal(err)
	}
	defer e.Close()
	recognised := map[string][]string{}
	missed := []string{}
	for name, site := range sample.Names {
		reply, err := e.ExchangeDNS(t.Context(), append(append([]byte{1, 2, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0}, sampleName(name)...), 0, 1, 0, 1))
		if err != nil {
			t.Fatalf("%s: %v", name, err)
		}
		var got []string
		dnswire.EachAddress(reply, func(a netip.Addr, _ uint32) { got = append(got, a.String()) })
		addresses := func(leads []string) (out []string) {
			for _, l := range leads {
				if _, err := netip.ParseAddr(l); err == nil {
					out = append(out, l)
				}
			}
			return out
		}
		r.mu.Lock()
		asked := slices.Contains(r.direct, name)
		r.mu.Unlock()
		want := addresses(site.Abroad)
		if asked {
			recognised[site.Kind] = append(recognised[site.Kind], name)
			want = addresses(site.Home)
		} else if site.Kind == "chinese" {
			missed = append(missed, name)
		}
		if !slices.Equal(got, want) {
			t.Errorf("%s: got %v, want %v (asked at home: %v)", name, got, want, asked)
		}
	}
	slices.Sort(missed)
	slices.Sort(recognised["other"])
	// Those name servers of their own that are on no list. They stay on the node, as all 45 did before.
	if want := []string{"mobvista.com", "ones.ai", "seebug.org", "www.didiglobal.com", "www.mobvista.com", "www.seebug.org"}; !slices.Equal(missed, want) || len(recognised["chinese"]) != 39 {
		t.Errorf("%d Chinese sites recognised, missed %q", len(recognised["chinese"]), missed)
	}
	if want := []string{"news.cgtn.com", "www.cgtn.com"}; !slices.Equal(recognised["other"], want) { // a Chinese broadcaster
		t.Errorf("other sites that go direct: %q", recognised["other"])
	}
	if len(recognised["foreign"]) != 0 {
		t.Errorf("foreign sites were asked for at home: %q", recognised["foreign"])
	}
	if len(r.subnet) != 1 || r.subnet["\x00\x01\x18\x00\xca\x60\xd1"] == 0 { // family, /24, scope, 202.96.209
		t.Errorf("the visitors were %x", r.subnet)
	}
}

// The editions for people abroad stay on the node, unless the user has a rule for them, and only under this policy.
func TestOverseasEditionsStayOnTheNode(t *testing.T) {
	spec := shippedPlan(t)
	decide := func(spec miniSpec, name string) (policy.Action, bool) {
		t.Helper()
		cfg := miniConfig(spec)
		table, err := policy.Compile(cfg.Rules, cfg.Default)
		if err != nil {
			t.Fatal(err)
		}
		return table.DecideFallback(name, netip.Addr{}, "udp", 53)
	}
	for _, name := range []string{"wetv.vip", "www.wetv.vip", "pbaccess.wetv.vip", "voovmeeting.com", "www.voovmeeting.com", "www.aliexpress.us"} {
		if action, unlisted := decide(spec, name); action != policy.Proxy || unlisted {
			t.Errorf("%s: %s, on no list: %v", name, action, unlisted)
		}
	}
	own := spec
	r := *spec.Routing
	r.Rules = append([]miniRoute{{Action: "direct", Suffixes: []string{"wetv.vip"}}}, r.Rules...)
	own.Routing = &r
	if action, _ := decide(own, "www.wetv.vip"); action != policy.Direct {
		t.Errorf("the user's own rule does not count: %s", action)
	}
	if len(spec.Routing.Rules) != len(miniConfig(spec).Rules)-1 {
		t.Error("the plan itself was changed")
	}
	for policyName, fallback := range map[string]string{"designated_only": "direct", "global_proxy": "proxy"} {
		other := spec
		r := *spec.Routing
		r.Policy, r.Fallback = policyName, fallback
		other.Routing = &r
		if cfg := miniConfig(other); cfg.HomeSubnet.IsValid() || cfg.RequeryDomesticAnswers || len(cfg.Rules) != len(r.Rules) {
			t.Errorf("%s: it is looked at from home: %+v", policyName, cfg.HomeSubnet)
		}
	}
	if cfg := miniConfig(testMiniBackendSpec()); cfg.HomeSubnet.IsValid() {
		t.Error("without a plan it is looked at from home")
	}
}

// What proves a domestic site is on the list that the App ships, and what foreign companies use is not.
func TestShippedListKnowsWhoServesDomesticSites(t *testing.T) {
	cfg := miniConfig(shippedPlan(t))
	table, err := policy.Compile(cfg.Rules, cfg.Default)
	if err != nil {
		t.Fatal(err)
	}
	for name, want := range map[string]bool{
		"vip3.alidns.com": true, "ns1.alidns.com": true, "ns3.dnsv2.com": true, "ns3.dnsv3.com": true, "ns3.dnsv4.com": true, "ns3.dnsv5.com": true,
		"ns1.qq.com": true, "x.w.cdngslb.com": true, "x.w.kunlungr.com": true, "x.eo.dnse3.com": true, "x.wswebcdn.com": true, "x.tencent-cloud.net": true,
		"ns1.google.com": false, "ns-1.awsdns-47.org": false, "ns1-01.azure-dns.com": false, "dns1.p05.nsone.net": false, "a.ns.apple.com": false,
		"kate.ns.cloudflare.com": false, "a1-1.akam.net": false, "dns1.registrar-servers.com": false, "ns1.dnsimple.com": false, "x.edgekey.net": false,
		"x.cloudfront.net": false, "x.fastly.net": false, "x.azureedge.net": false,
	} {
		action, unlisted := table.DecideFallback(name, netip.Addr{}, "udp", 53)
		if got := action == policy.Direct && !unlisted; got != want {
			t.Errorf("%s is on the domestic list: %v", name, got)
		}
	}
}
