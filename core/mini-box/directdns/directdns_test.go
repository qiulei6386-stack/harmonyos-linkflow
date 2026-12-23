//go:build go1.25

package directdns

import (
	"context"
	"errors"
	"fmt"
	"net/netip"
	"slices"
	"strings"
	"sync"
	"testing"
	"testing/synctest"
	"time"
)

var (
	public = netip.MustParseAddrPort("223.5.5.5:53")
	router = netip.MustParseAddrPort("192.168.1.1:53")
	second = netip.MustParseAddrPort("192.168.1.2:53")
)

// A script says what one resolver does with each question in turn; the last entry is for all further ones.
// "+20ms 1.2.3.4" answers after that time, "none" with no such name, "empty" with no address, "refused", "error"; "" is silence.
type script []string

type lan struct {
	mu     sync.Mutex
	says   map[netip.AddrPort]script
	asked  map[netip.AddrPort]int
	events []string
	begin  time.Time
}

func (n *lan) ask(ctx context.Context, to netip.AddrPort) (Reply, error) {
	n.mu.Lock()
	s := n.says[to]
	line := ""
	if len(s) != 0 {
		line = s[min(n.asked[to], len(s)-1)]
	}
	n.asked[to]++
	n.events = append(n.events, fmt.Sprintf("%v %v", time.Since(n.begin), to.Addr()))
	n.mu.Unlock()
	if line == "" {
		<-ctx.Done()
		return Reply{}, ctx.Err()
	}
	after, what, _ := strings.Cut(line, " ")
	d, err := time.ParseDuration(strings.TrimPrefix(after, "+"))
	if err != nil {
		panic(err)
	}
	select {
	case <-time.After(d):
	case <-ctx.Done():
		return Reply{}, ctx.Err()
	}
	switch what {
	case "none":
		return Reply{Code: codeNoName}, nil
	case "refused":
		return Reply{Code: 5}, nil
	case "error":
		return Reply{}, errors.New("unreachable")
	case "empty":
		return Reply{}, nil
	}
	r := Reply{}
	for _, a := range strings.Split(what, ",") {
		r.Addresses = append(r.Addresses, netip.MustParseAddr(a))
	}
	return r, nil
}

func (n *lan) lookup(t *testing.T, r *Resolvers, name string, node bool) string {
	t.Helper()
	synctest.Wait() // Wait for cancellations deferred by the previous lookup.
	n.asked, n.events, n.begin = map[netip.AddrPort]int{}, nil, time.Now()
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	reply, err := Ask(ctx, r, Question[Reply]{Name: name, Node: node, Public: public, Ask: n.ask, Read: func(r Reply) Reply { return r }})
	took := time.Since(n.begin)
	// Losing requests can still be recording starts. Synchronize before inspecting or reusing the fixture.
	synctest.Wait()
	switch {
	case err != nil:
		return fmt.Sprintf("%v failed", took)
	case reply.Code != 0:
		return fmt.Sprintf("%v code %d", took, reply.Code)
	}
	var a []string
	for _, ip := range reply.Addresses {
		a = append(a, ip.String())
	}
	return fmt.Sprintf("%v %s", took, strings.Join(a, ","))
}

func TestAsk(t *testing.T) {
	const site, node = "www.example.cn.", "node.example."
	for _, c := range []struct {
		what, name  string
		node        bool
		public, own script
		second      script
		want        string
		asked       string // public, first and second resolver of the network
	}{
		{what: "all is well", name: site, public: script{"+20ms 203.0.113.5"}, own: script{"+5ms 203.0.113.9"}, want: "20ms 203.0.113.5", asked: "1 0 0"},
		{what: "slow but in time", name: site, public: script{"+900ms 203.0.113.5"}, own: script{"+5ms 203.0.113.9"}, want: "900ms 203.0.113.5", asked: "1 0 0"},
		{what: "no address of this type", name: site, public: script{"+20ms empty"}, own: script{"+5ms 10.0.0.9"}, want: "20ms ", asked: "1 0 0"},
		{what: "public one silent", name: site, own: script{"+5ms 203.0.113.5"}, want: "1.005s 203.0.113.5", asked: "2 1 0"},
		{what: "public one silent, first own too", name: site, second: script{"+5ms 203.0.113.5"}, want: "1.005s 203.0.113.5", asked: "2 1 1"},
		{what: "one question lost", name: site, public: script{"", "+20ms 203.0.113.5"}, want: "1.02s 203.0.113.5", asked: "2 1 0"},
		{what: "two questions lost everywhere", name: site, public: script{"", "", "+20ms 203.0.113.5"}, want: "3.02s 203.0.113.5", asked: "3 2 0"},
		{what: "nobody answers", name: site, want: "5s failed", asked: "3 2 0"},
		{what: "public one unreachable", name: site, public: script{"+0s error"}, own: script{"+5ms 203.0.113.5"}, want: "5ms 203.0.113.5", asked: "1 1 0"},
		{what: "public one refuses", name: site, public: script{"+20ms refused"}, own: script{"+5ms 203.0.113.5"}, want: "25ms 203.0.113.5", asked: "1 1 0"},
		{what: "all refuse", name: site, public: script{"+20ms refused"}, own: script{"+5ms refused"}, want: "25ms code 5", asked: "1 1 0"},
		{what: "all unreachable", name: site, public: script{"+1ms error"}, own: script{"+1ms error"}, want: "2ms failed", asked: "1 1 0"},

		{what: "a company's own name", name: "wiki.corp.example.", public: script{"+20ms none"}, own: script{"+5ms 10.1.2.3"}, want: "25ms 10.1.2.3", asked: "1 1 0"},
		{what: "the second resolver knows it", name: "wiki.corp.example.", public: script{"+20ms none"}, own: script{"+5ms none"}, second: script{"+50ms 10.1.2.3"}, want: "70ms 10.1.2.3", asked: "1 1 1"},
		{what: "no such name", name: "typo.example.", public: script{"+20ms none"}, own: script{"+5ms none"}, want: "25ms code 3", asked: "1 1 0"},
		{what: "a provider's advertisement", name: "typo.example.", public: script{"+20ms none"}, own: script{"+5ms 203.0.113.66"}, want: "25ms code 3", asked: "1 1 0"},
		{what: "an advertisement with a private address in it", name: "typo.example.", public: script{"+20ms none"}, own: script{"+5ms 203.0.113.66,10.0.0.1"}, want: "25ms code 3", asked: "1 1 0"},
		{what: "own ones do not say", name: "typo.example.", public: script{"+20ms none"}, own: script{""}, want: "520ms code 3", asked: "1 1 0"},
		{what: "own ones have no address either", name: "typo.example.", public: script{"+20ms none"}, own: script{"+5ms empty"}, want: "25ms code 3", asked: "1 1 0"},
		{what: "a question lost, and no such name", name: "typo.example.", public: script{"", "+20ms none"}, own: script{"+5ms none"}, want: "1.02s code 3", asked: "2 1 0"},
		{what: "own one denies it, public one late", name: site, public: script{"+1100ms 203.0.113.5"}, own: script{"+5ms none"}, want: "1.1s 203.0.113.5", asked: "2 1 0"},
		{what: "own one denies it, public one silent", name: site, own: script{"+5ms none"}, want: "1.505s code 3", asked: "2 1 0"},

		{what: "a name of the local network", name: "nas.lan.", public: script{"+1ms none"}, own: script{"+5ms 192.168.1.9"}, want: "5ms 192.168.1.9", asked: "0 1 0"},
		{what: "unknown there", name: "NAS.Lan", public: script{"+1ms 203.0.113.5"}, own: script{"+5ms none"}, want: "5ms code 3", asked: "0 1 0"},
		{what: "local network without an answer", name: "nas.lan.", public: script{"+1ms none"}, want: "1.501s code 3", asked: "1 2 0"},
		{what: "a router's own page", name: "www.tplogin.cn.", public: script{"+1ms 203.0.113.5"}, own: script{"+5ms 192.168.1.1"}, want: "5ms 192.168.1.1", asked: "0 1 0"},
		{what: "another maker's router", name: "miwifi.com.", public: script{"+1ms 203.0.113.5"}, own: script{"+5ms none"}, want: "6ms 203.0.113.5", asked: "1 1 0"},
		{what: "only looks like one", name: "notplogin.cn.", public: script{"+1ms 203.0.113.5"}, own: script{"+5ms 192.168.1.1"}, want: "1ms 203.0.113.5", asked: "1 0 0"},

		{what: "a node sharing a local suffix cannot use a private address", name: "node.lan.", node: true, own: script{"+5ms 192.168.1.9"}, want: "5ms failed", asked: "0 1 0"},
		{what: "a node sharing a router suffix cannot use loopback", name: "node.tplogin.cn.", node: true, own: script{"+5ms ::1"}, want: "5ms failed", asked: "0 1 0"},
		{what: "a node with a local suffix and a public address", name: "node.lan.", node: true, own: script{"+5ms 203.0.113.9"}, want: "5ms 203.0.113.9", asked: "0 1 0"},
		{what: "a public resolver cannot send a node to a private address", name: node, node: true, public: script{"+10ms 10.0.0.1"}, want: "10ms failed", asked: "1 0 0"},
		{what: "a mixed node answer is refused as a whole", name: node, node: true, public: script{"+10ms 203.0.113.7,::ffff:127.0.0.1"}, want: "10ms failed", asked: "1 0 0"},
		{what: "the same local destination remains reachable as a site", name: "node.lan.", own: script{"+5ms 192.168.1.9"}, want: "5ms 192.168.1.9", asked: "0 1 0"},
		{what: "the node", name: node, node: true, own: script{"+5ms 203.0.113.6"}, want: "1.005s 203.0.113.6", asked: "2 1 0"},
		{what: "the node has no address of this type", name: node, node: true, own: script{"+5ms empty"}, want: "1.005s ", asked: "2 1 0"},
		{what: "the node, a login page in the way", name: node, node: true, own: script{"+5ms 192.168.1.1"}, want: "5s failed", asked: "3 2 0"},
		{what: "the node, all others gone but the login page", name: node, node: true, public: script{"+1ms error"}, own: script{"+5ms 192.168.1.1"}, want: "6ms failed", asked: "1 1 0"},
		{what: "the node does not exist", name: node, node: true, public: script{"+20ms none"}, own: script{"+5ms 10.0.0.1"}, want: "25ms code 3", asked: "1 1 0"},
		{what: "the node does not exist, an advertisement", name: node, node: true, public: script{"+20ms none"}, own: script{"+5ms 203.0.113.66"}, want: "25ms code 3", asked: "1 1 0"},
		{what: "a site, a login page in the way", name: site, own: script{"+5ms 192.168.1.1"}, want: "1.005s 192.168.1.1", asked: "2 1 0"},
	} {
		t.Run(c.what, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				var r Resolvers
				own := []netip.AddrPort{router}
				if c.second != nil {
					own = append(own, second)
				}
				r.Set(own)
				n := &lan{says: map[netip.AddrPort]script{public: c.public, router: c.own, second: c.second}}
				if got := n.lookup(t, &r, c.name, c.node); got != c.want {
					t.Errorf("got %q, want %q", got, c.want)
				}
				if got := fmt.Sprint(n.asked[public], n.asked[router], n.asked[second]); got != c.asked {
					t.Errorf("asked %s, want %s: %v", got, c.asked, n.events)
				}
			})
		})
	}
}

// Without resolvers of the network's own, only a lost question is asked again.
func TestAskWithoutOwn(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		for _, r := range []*Resolvers{nil, new(Resolvers), func() *Resolvers { r := new(Resolvers); r.Set([]netip.AddrPort{public}); return r }()} {
			for _, c := range []struct {
				name string
				says script
				want string
			}{
				{"www.example.cn.", script{"+20ms 203.0.113.5"}, "20ms 203.0.113.5"},
				{"www.example.cn.", script{"", "+20ms 203.0.113.5"}, "1.02s 203.0.113.5"},
				{"www.example.cn.", script{"+20ms none"}, "20ms code 3"},
				{"www.example.cn.", script{"+20ms refused"}, "20ms code 5"},
				{"www.example.cn.", script{"+20ms error"}, "20ms failed"},
				{"nas.lan.", script{"+20ms none"}, "20ms code 3"},
				{"miwifi.com.", script{"+20ms 203.0.113.5"}, "20ms 203.0.113.5"},
			} {
				n := &lan{says: map[netip.AddrPort]script{public: c.says}}
				if got := n.lookup(t, r, c.name, false); got != c.want || len(n.asked) != 1 {
					t.Errorf("%s with %q: got %q, want %q, asked %v", c.name, c.says, got, c.want, n.events)
				}
			}
		}
	})
}

// A public resolver that stays silent costs one second once, not with every name.
func TestSilentIsRemembered(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var r Resolvers
		r.Set([]netip.AddrPort{router})
		n := &lan{says: map[netip.AddrPort]script{router: {"+5ms 203.0.113.5"}}}
		for i, want := range []string{"1.005s 203.0.113.5", "5ms 203.0.113.5", "5ms 203.0.113.5"} {
			if got := n.lookup(t, &r, "www.example.cn.", false); got != want {
				t.Errorf("lookup %d: got %q, want %q", i, got, want)
			}
			time.Sleep(10 * time.Second)
		}
		// It answers again: the lookup that finds out is not slower, and the next needs nobody else.
		n.says[public] = script{"+20ms 203.0.113.7"}
		if got := n.lookup(t, &r, "www.example.cn.", false); got != "5ms 203.0.113.5" {
			t.Errorf("got %q", got)
		}
		time.Sleep(time.Second)
		if got := n.lookup(t, &r, "www.example.cn.", false); got != "20ms 203.0.113.7" || n.asked[router] != 0 {
			t.Errorf("got %q, asked %v", got, n.events)
		}
		// Another network, another chance, though its resolver has the same address.
		n.says[public] = nil
		n.lookup(t, &r, "www.example.cn.", false)
		r.Set([]netip.AddrPort{router})
		n.says[public] = script{"+20ms 203.0.113.7"}
		if got := n.lookup(t, &r, "www.example.cn.", false); got != "20ms 203.0.113.7" || n.asked[router] != 0 {
			t.Errorf("after a change: got %q, asked %v", got, n.events)
		}
		time.Sleep(10 * time.Second)
	})
}

// Only silence counts as silence. After anything else the next name goes to the public resolver alone.
func TestWhatIsNotSilence(t *testing.T) {
	for _, c := range []struct {
		what, name  string
		public, own script
	}{
		{"not asked at all", "nas.lan.", nil, script{"+5ms 192.168.1.9"}},
		{"asked late for a local name", "nas.lan.", script{"+20ms none"}, script{"+2s 192.168.1.9"}},
		{"asked as well for a router", "miwifi.com.", script{"+20ms none"}, script{"+5ms none"}},
		{"unreachable", "www.example.cn.", script{"+0s error"}, script{"+5ms 203.0.113.5"}},
		{"refused", "www.example.cn.", script{"+20ms refused"}, script{"+5ms 203.0.113.5"}},
		{"refused late", "www.example.cn.", script{"+1100ms refused"}, script{"+500ms 203.0.113.5"}},
		{"no such name", "wiki.corp.example.", script{"+20ms none"}, script{"+5ms 10.1.2.3"}},
	} {
		t.Run(c.what, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				var r Resolvers
				r.Set([]netip.AddrPort{router})
				n := &lan{says: map[netip.AddrPort]script{public: c.public, router: c.own}}
				n.lookup(t, &r, c.name, false)
				n.says = map[netip.AddrPort]script{public: {"+20ms 203.0.113.7"}, router: {"+5ms 203.0.113.5"}}
				if got := n.lookup(t, &r, "www.example.cn.", false); got != "20ms 203.0.113.7" || n.asked[router] != 0 {
					t.Errorf("got %q, asked %v", got, n.events)
				}
			})
		})
	}
}

func TestSetKeepsTwo(t *testing.T) {
	var r Resolvers
	list := []netip.AddrPort{router, second, netip.MustParseAddrPort("192.168.1.3:53")}
	r.Set(list)
	list[0] = public
	if got := r.get().own; !slices.Equal(got, []netip.AddrPort{router, second}) {
		t.Fatal(got)
	}
}
