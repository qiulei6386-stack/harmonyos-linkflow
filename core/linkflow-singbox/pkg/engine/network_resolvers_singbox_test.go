//go:build singbox

package engine

import (
	"cmp"
	"context"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	mdns "github.com/miekg/dns"
	"github.com/sagernet/sing-box/adapter"

	minibox "linkflow.local/mini-box"
	"linkflow.local/mini-box/directdns"
	"linkflow.local/mini-box/policy"
)

// toldResolver answers over in-memory connections, 20 ms after each question it does not lose. Names it does not have do
// not exist. Over a stream, which is what a truncated answer leads to, it is never asked here.
type toldResolver struct {
	mu    sync.Mutex
	lose  int           // so many questions; -1: all
	after time.Duration // instead of 20 ms
	names map[string]string
	asked []string
}

func (r *toldResolver) serve(c net.Conn) {
	defer c.Close()
	b := make([]byte, 4096)
	for {
		n, err := c.Read(b)
		if err != nil {
			return
		}
		var q mdns.Msg
		if q.Unpack(b[:n]) != nil {
			return
		}
		name := q.Question[0].Name
		r.mu.Lock()
		r.asked = append(r.asked, name)
		lost := r.lose != 0
		if r.lose > 0 {
			r.lose--
		}
		ip, ok := r.names[name]
		r.mu.Unlock()
		if lost {
			continue
		}
		reply := new(mdns.Msg).SetReply(&q)
		if !ok {
			reply.Rcode = mdns.RcodeNameError
		} else if rr, err := mdns.NewRR(name + " 300 IN A " + ip); err == nil && q.Question[0].Qtype == mdns.TypeA {
			reply.Answer = []mdns.RR{rr}
		}
		raw, _ := reply.Pack()
		time.Sleep(cmp.Or(r.after, 20*time.Millisecond))
		if _, err := c.Write(raw); err != nil {
			return
		}
	}
}

func (r *toldResolver) questions() []string {
	r.mu.Lock()
	defer r.mu.Unlock()
	return slices.Clone(r.asked)
}

// toldDial reaches resolvers by address; everything else accepts and says nothing.
func toldDial(resolvers map[string]*toldResolver) minibox.DialFunc {
	return func(_ context.Context, _, address string) (net.Conn, error) {
		a, b := net.Pipe()
		if r := resolvers[address]; r != nil {
			go r.serve(b)
		} else {
			go func() { _, _ = io.Copy(io.Discard, b); _ = b.Close() }()
		}
		return a, nil
	}
}

const routerDNS = "192.168.1.1:53"

func onNetwork(t *testing.T, resolvers ...string) {
	t.Helper()
	var own []netip.AddrPort
	for _, r := range resolvers {
		own = append(own, netip.MustParseAddrPort(r))
	}
	useNetworkResolvers(own)
	t.Cleanup(func() { useNetworkResolvers(nil) })
}

// answered is what an application on the tunnel gets, and when.
func answered(reply *mdns.Msg, err error, begin time.Time) string {
	took := time.Since(begin)
	if err != nil {
		return fmt.Sprintf("%v failed", took)
	}
	if reply.Rcode != mdns.RcodeSuccess {
		return fmt.Sprintf("%v %s", took, mdns.RcodeToString[reply.Rcode])
	}
	var a []string
	for _, r := range reply.Answer {
		if r, ok := r.(*mdns.A); ok {
			a = append(a, r.A.String())
		}
	}
	return fmt.Sprintf("%v %s", took, strings.Join(a, ","))
}

// Both cores, with the App's own rules in sing-box: what an application gets for a name that goes directly.
func TestDirectNamesAndTheNetworksResolver(t *testing.T) {
	const site = "www.bilibili.com."
	for _, c := range []struct {
		what, name string
		lose       int               // of the public resolver's questions
		public     map[string]string // what each knows
		own        map[string]string
		none       bool // the network has no resolver of its own
		want       string
		asked      string // public and own
	}{
		{what: "all is well", name: site, public: map[string]string{site: "203.0.113.5"}, want: "20ms 203.0.113.5", asked: "1 0"},
		{what: "public resolver silent", name: site, lose: -1, own: map[string]string{site: "203.0.113.5"}, want: "1.02s 203.0.113.5", asked: "2 1"},
		{what: "one question lost", name: site, lose: 1, none: true, public: map[string]string{site: "203.0.113.5"}, want: "1.02s 203.0.113.5", asked: "2 0"},
		{what: "a device of the LAN", name: "nas.lan.", own: map[string]string{"nas.lan.": "192.168.1.9"}, want: "20ms 192.168.1.9", asked: "0 1"},
		{what: "the router", name: "tplogin.cn.", public: map[string]string{"tplogin.cn.": "203.0.113.5"}, own: map[string]string{"tplogin.cn.": "192.168.1.1"}, want: "20ms 192.168.1.1", asked: "0 1"},
		{what: "a company's own name", name: "wiki.bilibili.com.", own: map[string]string{"wiki.bilibili.com.": "10.1.2.3"}, want: "40ms 10.1.2.3", asked: "1 1"},
		{what: "a provider's advertisement", name: "typo.bilibili.com.", own: map[string]string{"typo.bilibili.com.": "203.0.113.66"}, want: "40ms NXDOMAIN", asked: "1 1"},
	} {
		check := func(t *testing.T, core, got string, public, own *toldResolver) {
			t.Helper()
			if asked := fmt.Sprint(len(public.questions()), len(own.questions())); got != c.want || asked != c.asked {
				t.Errorf("%s: got %q after asking %s, want %q after %s", core, got, asked, c.want, c.asked)
			}
		}
		network := func(t *testing.T) (public, own *toldResolver) {
			onNetwork(t)
			if !c.none {
				onNetwork(t, routerDNS)
			}
			return &toldResolver{lose: c.lose, names: c.public}, &toldResolver{names: c.own}
		}
		t.Run("mini-box/"+c.what, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				public, own := network(t)
				plan := testPlan()
				var lan []any
				for _, name := range directdns.LocalNames() {
					lan = append(lan, name)
				}
				plan["rules"] = append([]any{map[string]any{"action": "direct", "suffixes": lan}}, plan["rules"].([]any)...)
				spec := routedMiniSpec(t, plan)
				e, err := minibox.Open(miniConfig(spec), minibox.Outbounds{
					Direct: toldDial(map[string]*toldResolver{spec.LocalDNS.String(): public, routerDNS: own}), Proxy: toldDial(nil)})
				if err != nil {
					t.Fatal(err)
				}
				defer e.Close()
				raw, err := new(mdns.Msg).SetQuestion(c.name, mdns.TypeA).Pack()
				if err != nil {
					t.Fatal(err)
				}
				begin := time.Now()
				raw, err = e.ExchangeDNS(t.Context(), raw)
				reply := new(mdns.Msg)
				if err == nil {
					err = reply.Unpack(raw)
				}
				check(t, "mini-box", answered(reply, err, begin), public, own)
			})
		})
		t.Run("sing-box/"+c.what, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				public, own := network(t)
				core := openRecorded(t, "smart routing with another exit")
				core.rec.resolvers = map[string]func(net.Conn){"223.5.5.5:53": public.serve, routerDNS: own.serve}
				begin := time.Now()
				reply, err := core.dns.Exchange(tunContext(t), new(mdns.Msg).SetQuestion(c.name, mdns.TypeA), adapter.DNSQueryOptions{})
				check(t, "sing-box", answered(reply, err, begin), public, own)
			})
		})
	}
}

func tunContext(t *testing.T) context.Context {
	return adapter.WithContext(t.Context(), &adapter.InboundContext{Inbound: "tun-in", InboundType: "tun"})
}

// A name that belongs to the node's side is never told to the network's resolver, however silent the others are.
func TestNodeSideNamesStayFromTheNetworksResolver(t *testing.T) {
	const name = "www.youtube.com."
	synctest.Test(t, func(t *testing.T) {
		onNetwork(t, routerDNS)
		public, own := &toldResolver{lose: -1}, &toldResolver{names: map[string]string{name: "203.0.113.5"}}
		core := openRecorded(t, "smart routing with another exit")
		silent := &toldResolver{lose: -1}
		core.rec.resolvers = map[string]func(net.Conn){"223.5.5.5:53": public.serve, "8.8.8.8:53": silent.serve, routerDNS: own.serve}
		_, err := core.dns.Exchange(tunContext(t), new(mdns.Msg).SetQuestion(name, mdns.TypeA), adapter.DNSQueryOptions{})
		if err == nil || len(silent.questions()) == 0 || len(public.questions())+len(own.questions()) != 0 {
			t.Errorf("sing-box: %v, asked %v %v %v", err, silent.questions(), public.questions(), own.questions())
		}
	})
	synctest.Test(t, func(t *testing.T) {
		onNetwork(t, routerDNS)
		public, own := &toldResolver{lose: -1}, &toldResolver{names: map[string]string{name: "203.0.113.5"}}
		spec := routedMiniSpec(t, testPlan())
		e, err := minibox.Open(miniConfig(spec), minibox.Outbounds{
			Direct: toldDial(map[string]*toldResolver{spec.LocalDNS.String(): public, routerDNS: own}), Proxy: toldDial(nil)})
		if err != nil {
			t.Fatal(err)
		}
		defer e.Close()
		raw, _ := new(mdns.Msg).SetQuestion(name, mdns.TypeA).Pack()
		if _, err = e.ExchangeDNS(t.Context(), raw); err == nil || len(public.questions())+len(own.questions()) != 0 {
			t.Errorf("mini-box: %v, asked %v %v", err, public.questions(), own.questions())
		}
	})
}

// A node given by name is found although the public resolver is silent, but not at a login page's address.
func TestNodeNameAndTheNetworksResolver(t *testing.T) {
	const name = "node.example."
	for _, c := range []struct {
		what, own, want string
		lose            int
	}{
		{"found", "203.0.113.6", "1.005s 203.0.113.6", -1},
		{"a login page", "192.168.1.1", "failed", -1},
		{"a login page, and a question lost", "192.168.1.1", "1.02s 203.0.113.7", 1},
	} {
		t.Run("sing-box/"+c.what, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				onNetwork(t, routerDNS)
				core := openRecorded(t, "smart routing with another exit")
				public := &toldResolver{lose: c.lose, names: map[string]string{name: "203.0.113.7"}}
				own := &toldResolver{names: map[string]string{name: c.own}, after: 5 * time.Millisecond}
				core.rec.resolvers = map[string]func(net.Conn){"223.5.5.5:53": public.serve, routerDNS: own.serve}
				bootstrap, ok := core.transports.Transport(nodeResolver)
				if !ok {
					t.Fatal("the document has no such resolver")
				}
				begin := time.Now()
				reply, err := core.dns.Exchange(t.Context(), new(mdns.Msg).SetQuestion(name, mdns.TypeA), adapter.DNSQueryOptions{Transport: bootstrap})
				if got := answered(reply, err, begin); !strings.HasSuffix(got, c.want) {
					t.Errorf("got %q, want %q", got, c.want)
				}
			})
		})
		t.Run("mini-box/"+c.what, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				onNetwork(t, routerDNS)
				public := &toldResolver{lose: c.lose, names: map[string]string{name: "203.0.113.7"}}
				own := &toldResolver{names: map[string]string{name: c.own}, after: 5 * time.Millisecond}
				resolvers := toldDial(map[string]*toldResolver{"223.5.5.5:53": public, routerDNS: own})
				var reached string
				names, err := miniNodeNames(netip.MustParseAddrPort("223.5.5.5:53"), func(ctx context.Context, network, address string) (net.Conn, error) {
					if strings.HasSuffix(address, ":443") {
						reached = address
					}
					return resolvers(ctx, network, address)
				})
				if err != nil {
					t.Fatal(err)
				}
				begin := time.Now()
				conn, err := names.DialContext(t.Context(), "tcp", "node.example:443")
				got := "failed"
				if err == nil {
					got = fmt.Sprintf("%v %s", time.Since(begin), strings.TrimSuffix(reached, ":443"))
					_ = conn.Close()
				}
				if got != c.want {
					t.Errorf("got %q, want %q", got, c.want)
				}
			})
		})
	}
}

// The App sends exactly the names directly that the cores ask the network's resolver for, and finds nodes through the
// resolver the cores take for that.
func TestLocalNamesMatchTheApp(t *testing.T) {
	want := directdns.LocalNames()
	raw, err := os.ReadFile(filepath.Join("testdata", "app_documents.json"))
	if err != nil {
		t.Fatal(err)
	}
	type rule struct {
		Suffixes []string `json:"domain_suffix"`
		Server   string
		Outbound string
	}
	var documents []struct {
		Name     string
		Document struct {
			DNS struct {
				Servers []struct{ Tag, Type string }
				Rules   []rule
			}
			Route struct {
				Rules    []rule
				Resolver string `json:"default_domain_resolver"`
			}
		}
	}
	if err := json.Unmarshal(raw, &documents); err != nil || len(documents) == 0 {
		t.Fatal(err, len(documents))
	}
	same := func(r rule) bool { return slices.Equal(r.Suffixes, want) }
	for _, d := range documents {
		if d.Name == "dry run" {
			continue // carries nothing
		}
		if d.Document.Route.Resolver != nodeResolver || !slices.ContainsFunc(d.Document.DNS.Servers, func(s struct{ Tag, Type string }) bool { return s.Tag == nodeResolver && s.Type == "udp" }) {
			t.Errorf("%s: nodes are found through %q", d.Name, d.Document.Route.Resolver)
		}
		if i := slices.IndexFunc(d.Document.DNS.Rules, same); i < 0 || d.Document.DNS.Rules[i].Server != "dns-direct" {
			t.Errorf("%s: local names are not looked up directly", d.Name)
		}
		if i := slices.IndexFunc(d.Document.Route.Rules, same); i < 0 || d.Document.Route.Rules[i].Outbound != "direct" {
			t.Errorf("%s: local names do not go directly", d.Name)
		}
	}
	for _, plan := range []string{"overseas_files.json", "global.json", "designated_inline.json"} {
		raw, err := os.ReadFile(filepath.Join("testdata", "mini_routing", plan))
		if err != nil {
			t.Fatal(err)
		}
		var p struct {
			Rules []struct {
				Action   string
				Suffixes []string
			}
		}
		if err := json.Unmarshal(raw, &p); err != nil {
			t.Fatal(err)
		}
		if !slices.ContainsFunc(p.Rules, func(r struct {
			Action   string
			Suffixes []string
		}) bool {
			return r.Action == "direct" && slices.Equal(r.Suffixes, want)
		}) {
			t.Errorf("%s: local names do not go directly", plan)
		}
	}
	if cfg := miniConfig(miniSpec{LocalDNS: netip.MustParseAddrPort("223.5.5.5:53")}); !slices.ContainsFunc(cfg.Rules, func(r policy.Rule) bool {
		return r.Action == policy.Direct && slices.Equal(r.Suffixes, want)
	}) || cfg.NetworkDNS != &networkResolvers {
		t.Error("mini-box without a plan: local names do not go directly")
	}
}

// Both resolvers are reached past the tunnel: over sockets the VPN process has protected, and over no other.
func TestNetworksResolverIsAskedOutsideTheTunnel(t *testing.T) {
	const name = "www.example.cn."
	listen := func(t *testing.T, ip string) (string, *atomic.Int32) {
		pc, err := net.ListenPacket("udp", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { _ = pc.Close() })
		asked := new(atomic.Int32)
		go func() {
			b := make([]byte, 4096)
			for {
				n, from, err := pc.ReadFrom(b)
				if err != nil {
					return
				}
				asked.Add(1)
				var q mdns.Msg
				if ip == "" || q.Unpack(b[:n]) != nil {
					continue // silent
				}
				rr, _ := mdns.NewRR(name + " 300 IN A " + ip)
				reply := new(mdns.Msg).SetReply(&q)
				reply.Answer = []mdns.RR{rr}
				raw, _ := reply.Pack()
				_, _ = pc.WriteTo(raw, from)
			}
		}()
		return pc.LocalAddr().String(), asked
	}
	for _, refuse := range []bool{false, true} {
		for _, core := range []string{"sing-box", "mini-box"} {
			t.Run(fmt.Sprintf("%s/refused %v", core, refuse), func(t *testing.T) {
				var sockets atomic.Int32
				miniTestProtector(t, func(int) int32 {
					sockets.Add(1)
					if refuse {
						return -1
					}
					return 0
				})
				public, publicAsked := listen(t, "")
				own, ownAsked := listen(t, "203.0.113.5")
				onNetwork(t, own)
				ctx, cancel := context.WithTimeout(t.Context(), 3*time.Second)
				defer cancel()
				question, reply := new(mdns.Msg).SetQuestion(name, mdns.TypeA), new(mdns.Msg)
				var err error
				begin := time.Now()
				if core == "sing-box" {
					at := netip.MustParseAddrPort(public)
					c := openSleeping(t, fmt.Sprintf(`{"log":{"disabled":true},"dns":{"servers":[{"tag":"dns-direct","type":"udp","server":%q,"server_port":%d}]},
						"outbounds":[{"type":"direct","tag":"direct"}],"route":{"auto_detect_interface":true}}`, at.Addr(), at.Port()), nil)
					reply, err = c.dns.Exchange(ctx, question, adapter.DNSQueryOptions{})
				} else {
					spec := routedMiniSpec(t, testPlan())
					spec.LocalDNS = netip.MustParseAddrPort(public)
					e, openErr := minibox.Open(miniConfig(spec), minibox.Outbounds{Direct: miniProtectedDial, Proxy: toldDial(nil)})
					if openErr != nil {
						t.Fatal(openErr)
					}
					defer e.Close()
					var raw []byte
					if raw, err = question.Pack(); err == nil {
						if raw, err = e.ExchangeDNS(ctx, raw); err == nil {
							err = reply.Unpack(raw)
						}
					}
				}
				if refuse {
					if err == nil || sockets.Load() == 0 || publicAsked.Load()+ownAsked.Load() != 0 {
						t.Fatalf("got %v after %d refused sockets; %d and %d questions left", err, sockets.Load(), publicAsked.Load(), ownAsked.Load())
					}
					return
				}
				if got := answered(reply, err, begin); !strings.HasSuffix(got, " 203.0.113.5") || time.Since(begin) < time.Second || publicAsked.Load() == 0 || ownAsked.Load() != 1 {
					t.Fatalf("got %q, asked %d and %d", got, publicAsked.Load(), ownAsked.Load())
				}
			})
		}
	}
}
