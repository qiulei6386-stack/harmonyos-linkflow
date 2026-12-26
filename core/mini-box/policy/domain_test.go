package policy

import (
	"encoding/json"
	"math/rand/v2"
	"net/netip"
	"os"
	"strings"
	"testing"
)

// Independent label-by-label reference. In particular an internal hyphen
// makes an otherwise decimal string a name, and Unicode must never fold
// to a matching ASCII rule.
func referenceDomain(s string) (string, bool) {
	s = strings.TrimSuffix(s, ".")
	if len(s) == 0 || len(s) > 253 {
		return "", false
	}
	numeric := true
	for _, label := range strings.Split(s, ".") {
		if len(label) == 0 || len(label) > 63 || label[0] == '-' || label[len(label)-1] == '-' {
			return "", false
		}
		for _, c := range label {
			if '0' <= c && c <= '9' {
				continue
			}
			if c != '-' && !(c >= 'a' && c <= 'z') && !(c >= 'A' && c <= 'Z') {
				return "", false
			}
			numeric = false
		}
	}
	if numeric {
		return "", false
	}
	return strings.ToLower(s), true
}

func appNames(t testing.TB) (*Table, []string) {
	t.Helper()
	data, err := os.ReadFile("../../../app/entry/src/main/resources/rawfile/rules/cn_domains.json")
	if os.IsNotExist(err) {
		t.Skip("application domain pack not present")
	}
	if err != nil {
		t.Fatal(err)
	}
	var doc struct {
		Rules []struct {
			Exact  []string `json:"domain"`
			Suffix []string `json:"domain_suffix"`
		}
	}
	if err := json.Unmarshal(data, &doc); err != nil {
		t.Fatal(err)
	}
	var r Rule
	r.Action = Direct
	var names []string
	for _, pack := range doc.Rules {
		r.Domains = append(r.Domains, pack.Exact...)
		r.Suffixes = append(r.Suffixes, pack.Suffix...)
		names = append(names, pack.Exact...)
		for _, suffix := range pack.Suffix {
			names = append(names, "cdn."+strings.TrimPrefix(suffix, "."))
		}
	}
	return mustCompile(t, Proxy, r), names
}

func TestAppNames(t *testing.T) {
	table, names := appNames(t)
	for _, name := range names {
		for _, s := range []string{name, strings.ToUpper(name) + "."} {
			if got, fb := table.DecideRoute(s, netip.Addr{}, "tcp", 443); got != (Route{Action: Direct}) || fb {
				t.Fatalf("missed %q: %+v fallback=%t", s, got, fb)
			}
		}
	}
	t.Logf("%d exact names and suffixes, lowercase and uppercase with root dot", len(names))
}

func BenchmarkAppNames(b *testing.B) {
	table, names := appNames(b)
	i := 0
	b.ReportAllocs()
	for b.Loop() {
		if got, fb := table.DecideRoute(names[i], netip.Addr{}, "tcp", 443); got.Action != Direct || fb {
			b.Fatal(got, fb)
		}
		i++
		if i == len(names) {
			i = 0
		}
	}
}

func TestDomainDifferential(t *testing.T) {
	n := 0
	check := func(input string) {
		t.Helper()
		want, valid := referenceDomain(input)
		if got, ok := domain(input); got != want || ok != valid {
			t.Fatalf("domain(%q) = %q, %t, want %q, %t", input, got, ok, want, valid)
		}
		n++
	}
	long := strings.Repeat("x", 63)
	maxName := strings.Repeat(long+".", 3) + strings.Repeat("A", 61)
	for _, s := range []string{"", ".", "..", "a..", "a-", "-a", "1-2", "0.1.0.1", "0.1.0-1", "0.1.-0.1",
		"K.test", "xn--bcher-kva.DE", long, long + "x", maxName, maxName + "a", maxName + ".", maxName + ".."} {
		check(s)
	}
	for i := 0; i < 256; i++ {
		for _, pair := range [][2]string{{"", "a"}, {"A", ".com"}, {"a.", ".test"}, {"1", "0"}, {"a", ""}} {
			check(pair[0] + string([]byte{byte(i)}) + pair[1])
		}
	}
	rng := rand.New(rand.NewPCG(98, 42))
	const chars = "abcde09FGH-.."
	var b [256]byte
	for range 20000 {
		w := b[:rng.IntN(len(b)+1)]
		for i := range w {
			w[i] = chars[rng.IntN(len(chars))]
		}
		check(string(w))
	}
	t.Logf("matched %d host name reference decisions", n)
}

func BenchmarkNamedPolicy(b *testing.B) {
	tab := mustCompile(b, Proxy,
		Rule{Action: Block, Network: "udp", Ports: []uint16{53}, Suffixes: []string{"service.example"}},
		Rule{Action: Proxy, Outbound: "primary", Ports: []uint16{443}, Domains: []string{"api.service.example"}},
		Rule{Action: Direct, Suffixes: []string{"service.example"}},
	)
	for _, tc := range []struct {
		key, host string
		want      Route
		fallback  bool
	}{
		{"exact", "api.service.example", Route{Proxy, "primary"}, false},
		{"mixed", "API.Service.Example.", Route{Proxy, "primary"}, false},
		{"suffix", "static.cdn.service.example", Route{Action: Direct}, false},
		{"miss", "unlisted.cdn.media.example", Route{Action: Proxy}, true},
	} {
		b.Run(tc.key, func(b *testing.B) {
			b.ReportAllocs()
			for b.Loop() {
				if route, fb := tab.DecideRoute(tc.host, netip.Addr{}, "tcp", 443); route != tc.want || fb != tc.fallback {
					b.Fatal(route, fb)
				}
			}
		})
	}
}
