//go:build singbox

package engine

import (
	"context"
	"crypto/x509"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"slices"
	"strings"
	"testing"
)

func miniWithBackups(t *testing.T, change func(document map[string]any)) (miniSpec, bool) {
	t.Helper()
	var d map[string]any
	if err := json.Unmarshal([]byte(syntheticMini), &d); err != nil {
		t.Fatal(err)
	}
	d["tag"] = "proxy_node_hk_0011aabb"
	d["backups"] = []any{
		map[string]any{"tag": "proxy_node_jp_00000001", "protocol": "shadowsocks", "server": "203.0.113.8", "server_port": 8388, "method": "aes-256-gcm", "password": "fixture"},
		map[string]any{"tag": "proxy_node_us_00000002", "protocol": "trojan", "server": "node.example.test", "server_port": 443, "server_name": "node.example.test", "password": "fixture"},
	}
	if change != nil {
		change(d)
	}
	text, err := json.Marshal(d)
	if err != nil {
		t.Fatal(err)
	}
	return parseMini(string(text))
}

// The document's backups are nodes like the others: checked like them, and nothing is dropped or guessed.
func TestMiniBackupsAreChecked(t *testing.T) {
	spec, ok := miniWithBackups(t, nil)
	if !ok || spec.Tag != "proxy_node_hk_0011aabb" || len(spec.Backups) != 2 || spec.Backups[0].Protocol != "shadowsocks" || spec.Backups[1].Host != "node.example.test" {
		t.Fatalf("%v %q %+v", ok, spec.Tag, spec.Backups)
	}
	if !spec.namesNode() {
		t.Error("a backup given by name has nobody to resolve it")
	}
	backup := func(d map[string]any, i int) map[string]any { return d["backups"].([]any)[i].(map[string]any) }
	for name, change := range map[string]func(d map[string]any){
		"without a name for the selected node": func(d map[string]any) { delete(d, "tag") },
		"a name without backups":               func(d map[string]any) { delete(d, "backups") },
		"a backup without a name":              func(d map[string]any) { delete(backup(d, 0), "tag") },
		"the same name twice":                  func(d map[string]any) { backup(d, 1)["tag"] = backup(d, 0)["tag"] },
		"the selected node's name":             func(d map[string]any) { backup(d, 1)["tag"] = d["tag"] },
		"a name that is an address":            func(d map[string]any) { backup(d, 0)["tag"] = "203.0.113.8:8388" },
		"a long name":                          func(d map[string]any) { backup(d, 0)["tag"] = strings.Repeat("a", 65) },
		"a private address":                    func(d map[string]any) { backup(d, 0)["server"] = "192.168.1.8" },
		"an unknown protocol":                  func(d map[string]any) { backup(d, 0)["protocol"] = "socks" },
		"another protocol's field":             func(d map[string]any) { backup(d, 0)["uuid"] = testVLESSUUID },
		"an unknown field":                     func(d map[string]any) { backup(d, 0)["weight"] = 1 },
		"too many": func(d map[string]any) {
			var many []any
			for i := range maxFailoverNodes {
				b := map[string]any{}
				for k, v := range backup(d, 0) {
					b[k] = v
				}
				b["tag"] = fmt.Sprintf("b%d", i)
				many = append(many, b)
			}
			d["backups"] = many
		},
	} {
		if _, ok := miniWithBackups(t, change); ok {
			t.Errorf("accepted: %s", name)
		}
	}
	quic := func(d map[string]any) {
		d["backups"] = []any{map[string]any{"tag": "b", "protocol": "hysteria2", "server": "203.0.113.8", "server_port": 443, "server_name": "node.example.test", "password": "fixture"}}
	}
	if spec, ok := miniWithBackups(t, quic); !ok || !spec.usesQUIC() {
		t.Error("nobody notices that a backup needs QUIC")
	}
	browser := func(d map[string]any) { backup(d, 1)["utls_fingerprint"] = "chrome" }
	if spec, ok := miniWithBackups(t, browser); !ok || !spec.wantsBrowserTLS() {
		t.Error("nobody notices that a backup needs a browser's TLS")
	}
}

// A service the user gave a node of its own keeps it, also when that node is the selected one, or a backup: it is one node
// with one set of connections, and nobody closes them because the others have moved on.
func TestMiniServiceKeepsItsOwnNode(t *testing.T) {
	spec, ok := miniWithBackups(t, nil)
	if !ok {
		t.Fatal("refused")
	}
	own := spec.primary()
	own.Tag = "x1"
	shared := spec.Backups[0]
	shared.Tag = "x2"
	spec.Exits = []miniExit{own, shared}
	var dialed []string
	links := &miniNodeLinks{dial: func(_ context.Context, _, address string) (net.Conn, error) {
		dialed = append(dialed, address)
		return nil, errors.New("nobody there")
	}}
	_, extra, err := links.outbounds(spec, x509.NewCertPool(), StartParams{})
	if err != nil {
		t.Fatal(err)
	}
	tags := links.nodes.memory.tags
	if !slices.Equal(tags, []string{"proxy_node_hk_0011aabb", "proxy_node_jp_00000001", "proxy_node_us_00000002"}) {
		t.Errorf("nodes %v", tags)
	}
	links.nodes.memory.node = 1 // the backup has taken over
	links.nodes.turned(0, 1)
	for tag, want := range map[string]string{"x1": spec.Endpoint.String(), "x2": spec.Backups[0].Endpoint.String()} {
		dialed = nil
		_, _ = extra[tag](t.Context(), "tcp", "198.51.100.8:443")
		if !slices.Equal(dialed, []string{want}) {
			t.Errorf("%s went to %v, want %s", tag, dialed, want)
		}
	}
}
