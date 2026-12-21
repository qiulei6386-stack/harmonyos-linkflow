package engine

import (
	"encoding/json"
	"errors"
	"fmt"
	"os"
	"path/filepath"
	"strings"
	"testing"
)

// Synthetic plans and rule sets only. The plans the ArkTS compiler really writes are in
// testdata/mini_routing and checked against mini-box's policy engine in mini_routing_policy_test.go.

const (
	testCNDomains = "/rules/cn_domains.json"
	testCNIP      = "/rules/cn_ip.json"
)

var testRuleSets = map[string]string{
	testCNDomains: `{"version":3,"rules":[{"domain":["www.example.cn"],"domain_suffix":["cn","bilibili.com"]}]}`,
	testCNIP:      `{"version":3,"rules":[{"ip_cidr":["114.114.0.0/16","2400:3200::/32"]}]}`,
}

func testRuleFiles(files map[string]string) func(string) ([]byte, error) {
	return func(path string) ([]byte, error) {
		data, ok := files[path]
		if !ok {
			return nil, os.ErrNotExist
		}
		return []byte(data), nil
	}
}

// testPlan is a valid plan, as a JSON object for a test to change.
func testPlan() map[string]any {
	return map[string]any{
		"policy":   "overseas_proxy",
		"fallback": "proxy",
		"rules": []any{
			map[string]any{"action": "direct", "domains": []any{"translate.google.com"}},
			map[string]any{"action": "direct", "cidrs": []any{"10.0.0.0/8", "fc00::/7"}},
			map[string]any{"action": "proxy", "domains": []any{"chatgpt.com"}, "suffixes": []any{"google.com", "youtube.com"}},
			map[string]any{"action": "direct", "rule_set": "cn_domains"},
			map[string]any{"action": "direct", "rule_set": "cn_ip"},
		},
		"cn_domains_file":           testCNDomains,
		"cn_ip_file":                testCNIP,
		"block_unnamed_direct_quic": false,
	}
}

func testRule(p map[string]any, i int) map[string]any { return p["rules"].([]any)[i].(map[string]any) }

func mustJSON(t *testing.T, v any) []byte {
	t.Helper()
	b, err := json.Marshal(v)
	if err != nil {
		t.Fatal(err)
	}
	return b
}

func TestMiniRoutingExpandsRuleSetsInPlace(t *testing.T) {
	r, err := parseMiniRouting(mustJSON(t, testPlan()), testRuleFiles(testRuleSets))
	if err != nil {
		t.Fatal(err)
	}
	if r.Policy != "overseas_proxy" || r.Fallback != "proxy" || r.BlockUnnamedDirectQUIC || len(r.Rules) != 5 {
		t.Fatalf("%+v", r)
	}
	services, names, addrs := r.Rules[2], r.Rules[3], r.Rules[4]
	if services.Action != "proxy" || strings.Join(services.Domains, ",") != "chatgpt.com" || strings.Join(services.Suffixes, ",") != "google.com,youtube.com" {
		t.Fatalf("services %+v", services)
	}
	if names.Action != "direct" || strings.Join(names.Domains, ",") != "www.example.cn" || strings.Join(names.Suffixes, ",") != "cn,bilibili.com" || len(names.CIDRs) != 0 {
		t.Fatalf("domestic names %+v", names)
	}
	if addrs.Action != "direct" || strings.Join(addrs.CIDRs, ",") != "114.114.0.0/16,2400:3200::/32" || len(addrs.Domains)+len(addrs.Suffixes) != 0 {
		t.Fatalf("domestic addresses %+v", addrs)
	}

	// The designated-only plan with its QUIC guard, and a global plan without domestic rule sets.
	designated := testPlan()
	designated["policy"], designated["fallback"], designated["block_unnamed_direct_quic"] = "designated_only", "direct", true
	if r, err := parseMiniRouting(mustJSON(t, designated), testRuleFiles(testRuleSets)); err != nil || !r.BlockUnnamedDirectQUIC || r.Fallback != "direct" {
		t.Fatalf("designated: %+v %v", r, err)
	}
	global := testPlan()
	global["policy"], global["cn_domains_file"], global["cn_ip_file"] = "global_proxy", "", ""
	global["rules"] = global["rules"].([]any)[:3]
	if r, err := parseMiniRouting(mustJSON(t, global), testRuleFiles(nil)); err != nil || len(r.Rules) != 3 {
		t.Fatalf("global: %+v %v", r, err)
	}
}

func TestMiniRoutingRefusesInsteadOfGuessing(t *testing.T) {
	big := `{"version":3,"rules":[{"domain_suffix":[` + strings.Repeat(`"a.example",`, maxMiniRoutePatterns) + `"b.example"]}]}`
	withNames := func(cnDomains string) map[string]string {
		return map[string]string{testCNDomains: cnDomains, testCNIP: testRuleSets[testCNIP]}
	}
	for _, tc := range []struct {
		name   string
		change func(p map[string]any)
		files  map[string]string
		want   string
	}{
		{"unknown field", func(p map[string]any) { p["insecure"] = true }, nil, "unknown field"},
		{"unknown rule field", func(p map[string]any) { testRule(p, 0)["network"] = "tcp" }, nil, "unknown field"},
		{"block action", func(p map[string]any) { testRule(p, 0)["action"] = "block" }, nil, "action"},
		{"unknown policy", func(p map[string]any) { p["policy"] = "auto" }, nil, "unknown policy"},
		{"fallback of another policy", func(p map[string]any) { p["fallback"] = "direct" }, nil, "fallback"},
		{"designated without the QUIC guard", func(p map[string]any) { p["policy"], p["fallback"] = "designated_only", "direct" }, nil, "QUIC"},
		{"global with domestic files", func(p map[string]any) { p["policy"] = "global_proxy" }, nil, "global_proxy"},
		{"no rules", func(p map[string]any) { p["rules"] = []any{} }, nil, "rule count"},
		{"too many rules", func(p map[string]any) {
			rules := p["rules"].([]any)
			for i := 0; len(rules) <= maxMiniRouteRules; i++ {
				rules = append(rules, map[string]any{"action": "proxy", "suffixes": []any{fmt.Sprintf("s%d.example", i)}})
			}
			p["rules"] = rules
		}, nil, "rule count"},
		{"rule without patterns", func(p map[string]any) { p["rules"] = append(p["rules"].([]any), map[string]any{"action": "proxy"}) }, nil, "no patterns"},
		{"placeholder with patterns", func(p map[string]any) { testRule(p, 3)["suffixes"] = []any{"x.example"} }, nil, "stands alone"},
		{"placeholder twice", func(p map[string]any) { testRule(p, 4)["rule_set"] = "cn_domains" }, nil, "stands alone"},
		{"unknown rule set", func(p map[string]any) { testRule(p, 4)["rule_set"] = "geoip" }, nil, "unknown rule set"},
		{"placeholder without its file", func(p map[string]any) { p["cn_ip_file"] = "" }, nil, "without its file"},
		{"file without its placeholder", func(p map[string]any) { p["rules"] = p["rules"].([]any)[:4] }, nil, "without its placeholder"},
		{"name mini-box cannot match", func(p map[string]any) { testRule(p, 0)["domains"] = []any{"bad_name.example"} }, nil, "names mini-box cannot match"},
		{"unmasked range", func(p map[string]any) { testRule(p, 1)["cidrs"] = []any{"10.1.2.3/8"} }, nil, "address ranges mini-box cannot match"},
		{"relative rule-set path", func(p map[string]any) { p["cn_ip_file"] = "rules/cn_ip.json" }, nil, "rule-set path"},
		{"unclean rule-set path", func(p map[string]any) { p["cn_ip_file"] = "/rules/../cn_ip.json" }, nil, "rule-set path"},
		{"binary rule set", func(p map[string]any) { p["cn_ip_file"] = "/rules/cn_ip.srs" }, nil, "rule-set path"},
		{"unreadable rule set", nil, map[string]string{testCNDomains: testRuleSets[testCNDomains]}, "unreadable"},
		{"rule set with a keyword rule", nil, withNames(`{"version":3,"rules":[{"domain_keyword":["google"]}]}`), "unknown field"},
		{"rule-set version 4", nil, withNames(`{"version":4,"rules":[{"domain":["a.cn"]}]}`), "version"},
		{"rule set without entries", nil, withNames(`{"version":3,"rules":[{}]}`), "no patterns"},
		{"addresses in the name set", nil, withNames(`{"version":3,"rules":[{"ip_cidr":["1.0.0.0/8"]}]}`), "wrong kind"},
		{"names in the address set", nil, map[string]string{testCNDomains: testRuleSets[testCNDomains], testCNIP: `{"version":3,"rules":[{"domain":["a.cn"]}]}`}, "wrong kind"},
		{"two JSON values in a rule set", nil, withNames(testRuleSets[testCNDomains] + testRuleSets[testCNDomains]), "single JSON value"},
		{"one bad entry in a rule set", nil, withNames(`{"version":3,"rules":[{"domain_suffix":["ok.cn","bad_name.cn"]}]}`), "names mini-box cannot match"},
		{"too many patterns", nil, withNames(big), "too many patterns"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			p := testPlan()
			if tc.change != nil {
				tc.change(p)
			}
			files := tc.files
			if files == nil {
				files = testRuleSets
			}
			_, err := parseMiniRouting(mustJSON(t, p), testRuleFiles(files))
			if !errors.Is(err, errMiniRouting) || !strings.Contains(err.Error(), tc.want) {
				t.Fatalf("got %v, want a refusal for %q", err, tc.want)
			}
		})
	}
	if _, err := parseMiniRouting([]byte(`{"policy":"overseas_proxy"}{}`), testRuleFiles(testRuleSets)); !errors.Is(err, errMiniRouting) {
		t.Fatalf("two plans in one document: %v", err)
	}
}

func TestMiniRuleFileReaderIsBounded(t *testing.T) {
	dir := t.TempDir()
	small := filepath.Join(dir, "cn_ip.json")
	if err := os.WriteFile(small, []byte(testRuleSets[testCNIP]), 0o600); err != nil {
		t.Fatal(err)
	}
	if data, err := readMiniRuleFile(small); err != nil || string(data) != testRuleSets[testCNIP] {
		t.Fatalf("%q %v", data, err)
	}
	large := filepath.Join(dir, "large.json")
	if err := os.WriteFile(large, make([]byte, maxMiniRuleFileBytes+1), 0o600); err != nil {
		t.Fatal(err)
	}
	if _, err := readMiniRuleFile(large); err == nil {
		t.Fatal("read a rule set larger than mini-box holds")
	}
	if _, err := readMiniRuleFile(filepath.Join(dir, "missing.json")); err == nil {
		t.Fatal("read a missing file")
	}
}

func TestMiniValidNameBasics(t *testing.T) {
	for _, tc := range []struct {
		name   string
		suffix bool
		want   bool
	}{
		{"example.com", false, true}, {"Example.COM.", false, true}, {".suffix.example", true, true},
		{".suffix.example", false, false}, {"xn--fiqs8s", true, true}, {"163.com", true, true},
		{"a_b.example", false, false}, {"-a.example", false, false}, {"a-.example", false, false},
		{"123.456", true, false}, {"a..example", false, false}, {strings.Repeat("a", 64) + ".example", false, false},
		{strings.Repeat("a.", 126) + "ab", false, false}, {"", true, false}, {"*.example", true, false}, {"中文.example", false, false},
	} {
		if got := miniValidName(tc.name, tc.suffix); got != tc.want {
			t.Errorf("miniValidName(%q, %v) = %v", tc.name, tc.suffix, got)
		}
	}
}

// testRuleSetDir writes the synthetic rule sets to fixed-version files, as the rule pack keeps them, and
// returns a plan for the policy that names them.
func testRuleSetDir(t *testing.T, policy string) map[string]any {
	t.Helper()
	dir := t.TempDir()
	domains, ip := filepath.Join(dir, "rules_v7_cn_domains.json"), filepath.Join(dir, "rules_v7_cn_ip.json")
	for path, content := range map[string]string{domains: testRuleSets[testCNDomains], ip: testRuleSets[testCNIP]} {
		if err := os.WriteFile(path, []byte(content), 0o600); err != nil {
			t.Fatal(err)
		}
	}
	p := testPlan()
	p["policy"], p["cn_domains_file"], p["cn_ip_file"] = policy, domains, ip
	if policy == "designated_only" {
		p["fallback"], p["block_unnamed_direct_quic"] = "direct", true
	}
	return p
}

const testMiniDocument = `{"linkflow_core":"mini-box","protocol":"trojan","policy":"%s","server":"192.0.2.1","server_port":443,"server_name":"proxy.invalid","password":"fixture","dns_ip":"192.0.2.2","local_dns_ip":"192.0.2.3","bypass_private":true,%s"inbounds":[{"type":"tun","mtu":1400,"address":["10.88.0.2/24"]}]}`

// The two smart policies run only with their checked plan, whose rule-set files are read when the
// document is parsed; global proxy runs without one. Nothing else opens the entry.
func TestMiniDocumentCarriesItsRoutingPlan(t *testing.T) {
	for _, policy := range []string{"overseas_proxy", "designated_only"} {
		plan := testRuleSetDir(t, policy)
		spec, ok := parseMini(fmt.Sprintf(testMiniDocument, policy, `"routing":`+string(mustJSON(t, plan))+`,`))
		if !ok || spec.Routing == nil || spec.Routing.Policy != policy || len(spec.Routing.Rules) != 5 {
			t.Fatalf("%s: %+v %v", policy, spec.Routing, ok)
		}
		if names := spec.Routing.Rules[3]; strings.Join(names.Suffixes, ",") != "cn,bilibili.com" {
			t.Fatalf("%s: the domestic rule set was not read from its file: %+v", policy, names)
		}
		if spec.Routing.BlockUnnamedDirectQUIC != (policy == "designated_only") {
			t.Fatalf("%s: QUIC guard", policy)
		}
		vless := strings.Replace(testVLESSDocument(), `"global_proxy"`, `"`+policy+`"`, 1)
		vless = strings.Replace(vless, `"inbounds":`, `"routing":`+string(mustJSON(t, plan))+`,"inbounds":`, 1)
		if spec, ok := parseMini(vless); !ok || spec.Protocol != "vless" || spec.Routing == nil {
			t.Fatalf("%s: VLESS REALITY with smart routing refused", policy)
		}
	}
	overseas := testRuleSetDir(t, "overseas_proxy")
	missing := testRuleSetDir(t, "overseas_proxy")
	missing["cn_ip_file"] = "/nonexistent/rules_v9_cn_ip.json"
	unknown := testRuleSetDir(t, "overseas_proxy")
	unknown["insecure"] = true
	for name, doc := range map[string]string{
		"global proxy with a plan":  fmt.Sprintf(testMiniDocument, "global_proxy", `"routing":`+string(mustJSON(t, overseas))+`,`),
		"smart policy without plan": fmt.Sprintf(testMiniDocument, "overseas_proxy", ``),
		"plan of another policy":    fmt.Sprintf(testMiniDocument, "designated_only", `"routing":`+string(mustJSON(t, overseas))+`,`),
		"missing rule-set file":     fmt.Sprintf(testMiniDocument, "overseas_proxy", `"routing":`+string(mustJSON(t, missing))+`,`),
		"unknown plan field":        fmt.Sprintf(testMiniDocument, "overseas_proxy", `"routing":`+string(mustJSON(t, unknown))+`,`),
		"null plan":                 fmt.Sprintf(testMiniDocument, "overseas_proxy", `"routing":null,`),
		"unknown policy":            fmt.Sprintf(testMiniDocument, "auto", `"routing":`+string(mustJSON(t, overseas))+`,`),
	} {
		if _, ok := parseMini(doc); ok {
			t.Fatalf("%s: accepted", name)
		}
	}
	if spec, ok := parseMini(fmt.Sprintf(testMiniDocument, "global_proxy", ``)); !ok || spec.Routing != nil {
		t.Fatal("global proxy without a plan changed")
	}
}
