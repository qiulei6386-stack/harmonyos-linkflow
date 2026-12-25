package engine

import (
	"encoding/json"
	"strings"
	"testing"
)

// What is wrong with an exit that has backups is said before anything is started, and in words that name it.
func TestFailoverDocumentIsChecked(t *testing.T) {
	document := func(change func(d map[string]any)) string {
		var d map[string]any
		if err := json.Unmarshal([]byte(validTestConfig), &d); err != nil {
			t.Fatal(err)
		}
		d["outbounds"] = []any{
			map[string]any{"type": "failover", "tag": "proxy", "outbounds": []any{"a", "b"}},
			map[string]any{"type": "trojan", "tag": "a"}, map[string]any{"type": "vmess", "tag": "b"},
			map[string]any{"type": "direct", "tag": "direct"}, map[string]any{"type": "urltest", "tag": "group"},
		}
		d["dns"] = map[string]any{"servers": []any{
			map[string]any{"type": "udp", "tag": "dns-direct"}, map[string]any{"type": "tls", "tag": "dns-remote", "detour": "proxy"},
		}}
		d["route"] = map[string]any{"final": "proxy", "rules": []any{map[string]any{"protocol": "dns", "action": "hijack-dns"}}}
		if change != nil {
			change(d)
		}
		text, err := json.Marshal(d)
		if err != nil {
			t.Fatal(err)
		}
		return string(text)
	}
	if r := ValidateSingBoxConfig(document(nil)); !r.Valid {
		t.Fatal(r.Errors)
	}
	nodes := func(list ...any) func(map[string]any) {
		return func(d map[string]any) { d["outbounds"].([]any)[0].(map[string]any)["outbounds"] = list }
	}
	resolver := func(kind string) func(map[string]any) {
		return func(d map[string]any) {
			d["dns"].(map[string]any)["servers"].([]any)[1].(map[string]any)["type"] = kind
		}
	}
	if r := ValidateSingBoxConfig(document(resolver("https"))); !r.Valid {
		t.Error(r.Errors)
	}
	for _, c := range []struct {
		name   string
		change func(map[string]any)
		want   string
	}{
		{"one node", nodes("a"), "has 1 nodes"},
		{"no list", func(d map[string]any) { delete(d["outbounds"].([]any)[0].(map[string]any), "outbounds") }, "has 0 nodes"},
		{"too many", nodes("a", "b", "c", "d", "e", "f", "g", "h", "i", "j"), "has 10 nodes"},
		{"a node that is not there", nodes("a", "gone"), "undeclared outbound 'gone'"},
		{"no name", nodes("a", ""), "undeclared outbound ''"},
		{"no text", nodes("a", map[string]any{"tag": "b"}), "undeclared outbound ''"},
		{"the same node twice", nodes("a", "a"), "names 'a' twice"},
		{"no node at all", nodes("a", "direct"), "cannot use 'direct' of type direct"},
		{"a group", nodes("a", "group"), "cannot use 'group' of type urltest"},
		{"itself", nodes("a", "proxy"), "cannot use 'proxy' of type failover"},
		{"a resolver that cannot tell", resolver("udp"), "needs a DNS server of type tls or https"},
	} {
		if r := ValidateSingBoxConfig(document(c.change)); r.Valid || !strings.Contains(strings.Join(r.Errors, "\n"), c.want) {
			t.Errorf("%s: valid %v, %q", c.name, r.Valid, r.Errors)
		}
	}
}
