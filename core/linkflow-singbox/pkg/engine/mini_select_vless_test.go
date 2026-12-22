package engine

import (
	"strings"
	"testing"
)

// The mini-box document for a VLESS REALITY node, as ProfileConfigManager.buildMiniBoxConfig writes it.
// Smart routing stays refused (policy global_proxy only); UDP, transports and packet encodings have no
// fields and are refused as unknown. Synthetic values only.
func testVLESSDocument() string {
	return `{"linkflow_core":"mini-box","protocol":"vless","policy":"global_proxy","server":"203.0.113.7","server_port":443,` +
		`"server_name":"reality.example.test","uuid":"` + testVLESSUUID + `","flow":"xtls-rprx-vision",` +
		`"reality_public_key":"` + testVLESSKey() + `","reality_short_id":"0123456789abcdef","utls_fingerprint":"chrome",` +
		`"dns_ip":"192.0.2.2","local_dns_ip":"192.0.2.3","bypass_private":true,"inbounds":[{"type":"tun","mtu":1400,"address":["10.88.0.2/24"]}]}`
}

func TestMiniParsesVLESSRealityDocuments(t *testing.T) {
	spec, ok := parseMini(testVLESSDocument())
	if !ok {
		t.Fatal("VLESS REALITY document refused")
	}
	if spec.Protocol != "vless" || spec.Password != "" || spec.VLESS != testVLESSOptions() || spec.Routing != nil {
		t.Fatalf("spec %+v", spec)
	}
	raw := strings.Replace(strings.Replace(testVLESSDocument(), `"flow":"xtls-rprx-vision"`, `"flow":""`, 1),
		`"reality_short_id":"0123456789abcdef"`, `"reality_short_id":""`, 1)
	if spec, ok := parseMini(raw); !ok || spec.VLESS.Flow != "" || spec.VLESS.ShortID != "" {
		t.Fatal("RAW stream without a short ID refused")
	}
	trojan, ok := parseMini(syntheticMiniTrojanDocument)
	if !ok || trojan.Protocol != "trojan" || trojan.Password != "fixture" || trojan.VLESS != (miniVLESSOptions{}) {
		t.Fatalf("Trojan document changed: %+v %v", trojan, ok)
	}
}

// The Trojan document of mini_select_test.go (singbox build), repeated for the default build.
const syntheticMiniTrojanDocument = `{"linkflow_core":"mini-box","protocol":"trojan","policy":"global_proxy","server":"192.0.2.1","server_port":443,"server_name":"proxy.invalid","password":"fixture","dns_ip":"192.0.2.2","local_dns_ip":"192.0.2.3","bypass_private":true,"inbounds":[{"type":"tun","mtu":1400,"address":["10.88.0.2/24"]}]}`

func TestMiniRefusesUnsupportedVLESSDocuments(t *testing.T) {
	doc := testVLESSDocument()
	replace := func(old, new string) string {
		if !strings.Contains(doc, old) {
			t.Fatalf("fixture lacks %s", old)
		}
		return strings.Replace(doc, old, new, 1)
	}
	for name, input := range map[string]string{
		"password with VLESS":    replace(`"uuid":`, `"password":"fixture","uuid":`),
		"no UUID":                replace(`"uuid":"`+testVLESSUUID+`",`, ``),
		"name-based UUID":        replace(testVLESSUUID, "user@example.test"),
		"bad public key":         replace(testVLESSKey(), "not-a-key"),
		"odd short ID":           replace(`"0123456789abcdef"`, `"abc"`),
		"UDP flow":               replace(`"xtls-rprx-vision"`, `"xtls-rprx-vision-udp443"`),
		"unknown fingerprint":    replace(`"chrome"`, `"golang"`),
		"no fingerprint":         replace(`"utls_fingerprint":"chrome",`, ``),
		"address as server name": replace(`"reality.example.test"`, `"203.0.113.7"`),
		"server by a bare name":  replace(`"server":"203.0.113.7"`, `"server":"node"`),
		"server like an address": replace(`"server":"203.0.113.7"`, `"server":"203.0.113"`),
		"smart routing":          replace(`"global_proxy"`, `"overseas_proxy"`),
		"transport":              replace(`"flow":`, `"transport":"ws","flow":`),
		"packet encoding":        replace(`"flow":`, `"packet_encoding":"xudp","flow":`),
		"insecure":               replace(`"flow":`, `"insecure":true,"flow":`),
		"alpn":                   replace(`"flow":`, `"alpn":["h2"],"flow":`),
		"vmess":                  replace(`"protocol":"vless"`, `"protocol":"vmess"`),
		"protocol in upper case": replace(`"protocol":"vless"`, `"protocol":"VLESS"`),
		"trojan with VLESS keys": strings.Replace(syntheticMiniTrojanDocument, `"password":"fixture",`, `"password":"fixture","uuid":"`+testVLESSUUID+`",`, 1),
		"trojan with a flow":     strings.Replace(syntheticMiniTrojanDocument, `"password":"fixture",`, `"password":"fixture","flow":"xtls-rprx-vision",`, 1),
		"two documents":          doc + doc,
	} {
		if _, ok := parseMini(input); ok {
			t.Fatalf("%s: accepted", name)
		}
	}
}
