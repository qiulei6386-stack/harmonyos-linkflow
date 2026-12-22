package engine

import (
	"fmt"
	"strings"
	"testing"
)

// A smart-routing document with services on another node: the plan's rules name the exit by tag and the
// document lists that node under the tag, with the same fields and checks as the primary node. Anything
// that does not match exactly refuses the document. Synthetic values only.

const exitsPlan = `{"policy":"overseas_proxy","fallback":"proxy","rules":[` +
	`{"action":"direct","suffixes":["bilibili.com"]},` +
	`{"action":"proxy","suffixes":["google.com"]},` +
	`{"action":"proxy","outbound":"proxy-x1","suffixes":["youtube.com","googlevideo.com"]}],` +
	`"cn_domains_file":"","cn_ip_file":"","block_unnamed_direct_quic":false}`

const exitsTrojanX1 = `{"tag":"proxy-x1","protocol":"trojan","server":"198.51.100.5","server_port":443,` +
	`"server_name":"x1.example.test","password":"synthetic-x1"}`

func exitsVLESSX1() string {
	return fmt.Sprintf(`{"tag":"proxy-x1","protocol":"vless","server":"203.0.113.7","server_port":443,`+
		`"server_name":"reality.example.test","uuid":%q,"flow":"xtls-rprx-vision","reality_public_key":%q,`+
		`"reality_short_id":"0123456789abcdef","utls_fingerprint":"chrome"}`, testVLESSUUID, testVLESSKey())
}

// exitsDocument is a Trojan primary node with the given plan and exits ("" leaves the field out).
func exitsDocument(policy, plan, outbounds string) string {
	doc := `{"linkflow_core":"mini-box","protocol":"trojan","policy":"` + policy + `","server":"203.0.113.5",` +
		`"server_port":443,"server_name":"node.example.test","password":"synthetic-password","dns_ip":"1.1.1.1",` +
		`"local_dns_ip":"223.5.5.5","bypass_private":true,`
	if plan != "" {
		doc += `"routing":` + plan + `,`
	}
	if outbounds != "" {
		doc += `"outbounds":` + outbounds + `,`
	}
	return doc + `"inbounds":[{"type":"tun","mtu":1400,"address":["10.88.0.2/24"]}]}`
}

func TestMiniDocumentCarriesItsOtherExits(t *testing.T) {
	for _, exit := range []string{exitsTrojanX1, exitsVLESSX1()} {
		spec, ok := parseMini(exitsDocument("overseas_proxy", exitsPlan, "["+exit+"]"))
		if !ok || spec.Routing == nil || len(spec.Exits) != 1 {
			t.Fatalf("refused: %v %+v", ok, spec.Exits)
		}
		x := spec.Exits[0]
		if x.Tag != "proxy-x1" || x.Endpoint.Port() != 443 {
			t.Fatalf("exit %+v", x)
		}
		if x.Protocol == "vless" && (x.VLESS.Flow != miniVisionFlow || x.VLESS.ServerName != "reality.example.test") {
			t.Fatalf("VLESS exit %+v", x.VLESS)
		}
		if x.Protocol == "trojan" && (x.Password != "synthetic-x1" || x.ServerName != "x1.example.test") {
			t.Fatalf("Trojan exit %+v", x)
		}
		var rule miniRoute
		for _, r := range spec.Routing.Rules {
			if r.Outbound != "" {
				rule = r
			}
		}
		if rule.Outbound != "proxy-x1" || rule.Action != "proxy" || strings.Join(rule.Suffixes, ",") != "youtube.com,googlevideo.com" {
			t.Fatalf("exit rule %+v", rule)
		}
	}
	// A plan without exits still parses as before, and carries none.
	plain := strings.Replace(exitsPlan, `"outbound":"proxy-x1",`, "", 1)
	if spec, ok := parseMini(exitsDocument("overseas_proxy", plain, "")); !ok || len(spec.Exits) != 0 || len(spec.Routing.Exits) != 0 {
		t.Fatal("a plan without exits")
	}
}

func TestMiniDocumentRefusesExitsThatDoNotMatch(t *testing.T) {
	plain := strings.Replace(exitsPlan, `"outbound":"proxy-x1",`, "", 1)
	twoExits := strings.Replace(exitsPlan, `]}],`, `]},{"action":"proxy","outbound":"proxy-x2","suffixes":["openai.com"]}],`, 1)
	x2 := strings.Replace(exitsTrojanX1, "proxy-x1", "proxy-x2", 1)
	many := make([]string, 0, maxMiniExits+1)
	rules := make([]string, 0, maxMiniExits+1)
	for i := 0; i <= maxMiniExits; i++ {
		many = append(many, strings.Replace(exitsTrojanX1, "proxy-x1", fmt.Sprintf("proxy-x%d", i+1), 1))
		rules = append(rules, fmt.Sprintf(`{"action":"proxy","outbound":"proxy-x%d","suffixes":["s%d.example.test"]}`, i+1, i+1))
	}
	manyPlan := `{"policy":"overseas_proxy","fallback":"proxy","rules":[` + strings.Join(rules, ",") +
		`],"cn_domains_file":"","cn_ip_file":"","block_unnamed_direct_quic":false}`
	cases := map[string]string{
		"exits without a plan":         exitsDocument("global_proxy", "", "["+exitsTrojanX1+"]"),
		"a plan naming a missing exit": exitsDocument("overseas_proxy", exitsPlan, ""),
		"an exit the rules do not use": exitsDocument("overseas_proxy", plain, "["+exitsTrojanX1+"]"),
		"one of two named exits":       exitsDocument("overseas_proxy", twoExits, "["+exitsTrojanX1+"]"),
		"the same exit twice":          exitsDocument("overseas_proxy", exitsPlan, "["+exitsTrojanX1+","+exitsTrojanX1+"]"),
		"a tag the rules do not name":  exitsDocument("overseas_proxy", exitsPlan, "["+x2+"]"),
		"more exits than allowed":      exitsDocument("overseas_proxy", manyPlan, "["+strings.Join(many, ",")+"]"),
		"an exit on a direct rule": exitsDocument("overseas_proxy",
			strings.Replace(exitsPlan, `{"action":"direct",`, `{"action":"direct","outbound":"proxy-x1",`, 1), "["+exitsTrojanX1+"]"),
		"an invalid tag": exitsDocument("overseas_proxy", strings.Replace(exitsPlan, "proxy-x1", "Proxy_X1", 1),
			"["+strings.Replace(exitsTrojanX1, "proxy-x1", "Proxy_X1", 1)+"]"),
		"mixed credentials": exitsDocument("overseas_proxy", exitsPlan,
			"["+strings.Replace(exitsTrojanX1, `"password"`, `"uuid":"`+testVLESSUUID+`","password"`, 1)+"]"),
		"an exit addressed by a bare name": exitsDocument("overseas_proxy", exitsPlan,
			"["+strings.Replace(exitsTrojanX1, "198.51.100.5", "localhost", 1)+"]"),
		"a private exit address": exitsDocument("overseas_proxy", exitsPlan,
			"["+strings.Replace(exitsTrojanX1, "198.51.100.5", "192.168.1.5", 1)+"]"),
		"an exit without a server name": exitsDocument("overseas_proxy", exitsPlan,
			"["+strings.Replace(exitsTrojanX1, "x1.example.test", "", 1)+"]"),
		"a VLESS exit with a bad key": exitsDocument("overseas_proxy", exitsPlan,
			"["+strings.Replace(exitsVLESSX1(), testVLESSKey(), "not-a-key", 1)+"]"),
		"an unknown exit field": exitsDocument("overseas_proxy", exitsPlan,
			"["+strings.Replace(exitsTrojanX1, `"tag"`, `"transport":"ws","tag"`, 1)+"]"),
		"another protocol": exitsDocument("overseas_proxy", exitsPlan,
			"["+strings.Replace(exitsTrojanX1, `"trojan"`, `"vmess"`, 1)+"]"),
	}
	for name, doc := range cases {
		if _, ok := parseMini(doc); ok {
			t.Errorf("%s: accepted", name)
		}
	}
	for _, tag := range []string{"", "proxy", "direct", "block", "1x", "x_1", "X1", strings.Repeat("x", 33)} {
		if miniExitTag(tag) {
			t.Errorf("tag %q accepted", tag)
		}
	}
	for _, tag := range []string{"proxy-x1", "x", "dns-x1", strings.Repeat("x", 32)} {
		if !miniExitTag(tag) {
			t.Errorf("tag %q refused", tag)
		}
	}
}
