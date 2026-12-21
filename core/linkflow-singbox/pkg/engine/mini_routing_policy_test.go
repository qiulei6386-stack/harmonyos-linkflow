//go:build singbox

package engine

import (
	"encoding/json"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"testing"

	"linkflow.local/mini-box/policy"
)

// The plans in testdata/mini_routing are written by MiniBoxRoutingCompiler.ets itself (tests/stage2/
// minibox_rule_compiler.test.mjs keeps them current). The file-based ones read the rule pack the app ships.
var bundledRuleDir = filepath.Join("..", "..", "..", "..", "app", "entry", "src", "main", "resources", "rawfile", "rules")

func bundledRuleFiles(path string) ([]byte, error) {
	return readMiniRuleFile(filepath.Join(bundledRuleDir, filepath.Base(path)))
}

func TestArkTSPlansDecideInMiniBoxPolicy(t *testing.T) {
	plans, err := filepath.Glob(filepath.Join("testdata", "mini_routing", "*.json"))
	if err != nil || len(plans) != 5 {
		t.Fatalf("fixtures %v %v", plans, err)
	}
	type sample struct {
		host string
		ip   string
		// What each policy must decide: overseas_proxy, designated_only, global_proxy.
		overseas, designated, global policy.Action
	}
	P, D := policy.Proxy, policy.Direct
	samples := []sample{
		{"www.google.com", "", P, P, P},
		{"rr1.googlevideo.com", "", P, P, P},
		{"chatgpt.com", "", P, P, P},
		{"api.openai.com", "", P, P, P},
		{"forced.bilibili.com", "", P, P, P},  // the user's exact proxy exception beats the domestic list
		{"a.overseas.qq.com", "", P, P, P},    // the user's proxy suffix beats the domestic list
		{"translate.google.com", "", D, D, D}, // the user's exact direct exception beats the service
		{"www.bank.example", "", D, D, D},
		{"printer.local", "", D, D, D},
		{"www.bilibili.com", "", D, D, P},
		{"unknown-site.example", "", P, D, P},
		{"", "10.1.2.3", D, D, D},
		{"", "fd00::1", D, D, D},
		{"", "8.8.8.8", P, P, P}, // a service address range
		{"", "2001:4860:4860::8888", P, P, P},
		{"", "114.114.114.114", D, D, P},
		{"", "2400:3200::1", D, D, P},
		{"", "203.0.113.9", P, D, P},
	}
	for _, file := range plans {
		raw, err := os.ReadFile(file)
		if err != nil {
			t.Fatal(err)
		}
		r, err := parseMiniRouting(raw, bundledRuleFiles)
		if err != nil {
			t.Fatalf("%s: %v", file, err)
		}
		table, err := policy.Compile(r.policyRules(), policy.Action(r.Fallback))
		if err != nil {
			t.Fatalf("%s: mini-box policy refused the plan: %v", file, err)
		}
		if r.BlockUnnamedDirectQUIC != (r.Policy == "designated_only") {
			t.Errorf("%s: QUIC guard %v for %s", file, r.BlockUnnamedDirectQUIC, r.Policy)
		}
		for _, s := range samples {
			want := map[string]policy.Action{"overseas_proxy": s.overseas, "designated_only": s.designated, "global_proxy": s.global}[r.Policy]
			var ip netip.Addr
			if s.ip != "" {
				ip = netip.MustParseAddr(s.ip)
			}
			if got := table.Decide(s.host, ip, "tcp", 443); got != want {
				t.Errorf("%s: %q %s -> %s, want %s", filepath.Base(file), s.host, s.ip, got, want)
			}
		}
	}
}

// The shipped rule pack is taken whole: every entry is kept, none is dropped or rewritten.
func TestBundledRulePackExpandsWhole(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("testdata", "mini_routing", "overseas_files.json"))
	if err != nil {
		t.Fatal(err)
	}
	r, err := parseMiniRouting(raw, bundledRuleFiles)
	if err != nil {
		t.Fatal(err)
	}
	var names, addrs miniRuleSetJSON
	for path, v := range map[string]*miniRuleSetJSON{"cn_domains.json": &names, "cn_ip.json": &addrs} {
		data, err := readMiniRuleFile(filepath.Join(bundledRuleDir, path))
		if err != nil || json.Unmarshal(data, v) != nil || len(v.Rules) == 0 {
			t.Fatalf("%s: %v", path, err)
		}
	}
	last := r.Rules[len(r.Rules)-2:]
	if len(last[0].Domains) != len(names.Rules[0].Domain) || len(last[0].Suffixes) != len(names.Rules[0].DomainSuffix) ||
		len(last[1].CIDRs) != len(addrs.Rules[0].IPCIDR) || len(last[1].CIDRs) == 0 || len(last[0].Suffixes) == 0 {
		t.Fatalf("domestic rules %d/%d/%d", len(last[0].Domains), len(last[0].Suffixes), len(last[1].CIDRs))
	}
}

// miniValidName must refuse exactly what mini-box's policy refuses.
func TestMiniValidNameMatchesPolicy(t *testing.T) {
	for _, name := range []string{
		"example.com", "Example.COM.", ".suffix.example", "xn--fiqs8s", "163.com", "a.b-c.d", "a_b.example",
		"-a.example", "a-.example", "123.456", "a..example", strings.Repeat("a", 63) + ".example",
		strings.Repeat("a", 64) + ".example", strings.Repeat("a.", 126) + "ab", "", ".", "..", "*.example", "中文.example",
	} {
		for _, suffix := range []bool{false, true} {
			rule := policy.Rule{Action: policy.Direct, Domains: []string{name}}
			if suffix {
				rule = policy.Rule{Action: policy.Direct, Suffixes: []string{name}}
			}
			_, err := policy.Compile([]policy.Rule{rule}, policy.Proxy)
			if accepted := err == nil; miniValidName(name, suffix) != accepted {
				t.Errorf("%q (suffix %v): mirror %v, policy %v", name, suffix, !accepted, accepted)
			}
		}
	}
}
