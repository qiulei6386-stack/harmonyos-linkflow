//go:build singbox

package engine

import (
	"context"
	"encoding/json"
	"errors"
	"maps"
	"os"
	"path/filepath"
	"strings"
	"testing"

	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing/service"
)

// openDocument builds everything a document names, as a start does, and starts nothing.
func openDocument(document []byte) error {
	platform := newOhosPlatformAdapter(-1, "", "", nil)
	ctx := service.ContextWith[adapter.PlatformInterface](singBoxContext(context.Background()), platform)
	options, err := readDocument(ctx, string(document))
	if err != nil {
		return err
	}
	platform.follow(options, StartParams{})
	instance, err := box.New(box.Options{Options: options, Context: withBackups(ctx, options, platform.behind)})
	if err != nil {
		return err
	}
	return instance.Close()
}

// Every sing-box document the App can write opens with the types linked here. The App's suite
// (singbox_app_documents.test.mjs) writes the file and checks that it has a document for each type.
func TestAppDocumentsOpen(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("testdata", "app_documents.json"))
	if err != nil {
		t.Fatal(err)
	}
	var documents []struct {
		Name     string
		Document json.RawMessage
	}
	if err := json.Unmarshal(raw, &documents); err != nil {
		t.Fatal(err)
	}
	if len(documents) < 20 {
		t.Fatalf("%d documents", len(documents))
	}
	for _, d := range documents {
		t.Run(d.Name, func(t *testing.T) {
			err := openDocument(d.Document)
			text := string(d.Document)
			quic := strings.Contains(text, `"hysteria2"`) || strings.Contains(text, `"tuic"`)
			switch {
			case strings.Contains(text, `"failover"`) && !strings.Contains(d.Name, "a service of its own"):
				// The node itself is a plain one. A backup this build cannot use is left out and never refuses the connection,
				// unless a service was given to it: that never goes elsewhere.
				if err != nil {
					t.Error(err)
				}
			case quic && !miniQUICLinked:
				if !errors.Is(err, C.ErrQUICNotIncluded) {
					t.Errorf("without QUIC: %v", err)
				}
			case strings.Contains(text, `"utls"`) && !miniRealityLinked:
				if err == nil {
					t.Error("opened without uTLS")
				}
			case err != nil:
				t.Error(err)
			}
		})
	}
}

// The failover finds out through the resolver behind it whether a node works. Which one that is, and on which port, is read
// from the document: over TLS and over HTTPS it differs, and a plain one says nothing about a node.
func TestResolversBehindTheExits(t *testing.T) {
	options, err := readDocument(singBoxContext(t.Context()), `{"dns":{"servers":[
		{"type":"udp","tag":"direct","server":"223.5.5.5"},
		{"type":"tls","tag":"a","server":"8.8.8.8","detour":"proxy"},
		{"type":"https","tag":"b","server":"1.1.1.1","detour":"node_b"},
		{"type":"tls","tag":"c","server":"2001:db8::53","server_port":8853,"detour":"node_c"},
		{"type":"https","tag":"d","server":"1.0.0.1","server_port":8443,"detour":"node_d"},
		{"type":"udp","tag":"e","server":"9.9.9.9","detour":"node_e"},
		{"type":"tls","tag":"f","server":"9.9.9.9"}]}}`)
	if err != nil {
		t.Fatal(err)
	}
	got := map[string]string{}
	for exit, address := range resolversBehind(options) {
		got[exit] = address.String()
	}
	want := map[string]string{"proxy": "8.8.8.8:853", "node_b": "1.1.1.1:443", "node_c": "[2001:db8::53]:8853", "node_d": "1.0.0.1:8443"}
	if !maps.Equal(got, want) {
		t.Errorf("%v instead of %v", got, want)
	}
	if behind := resolversBehind(option.Options{}); len(behind) != 0 {
		t.Errorf("without DNS: %v", behind)
	}
}

// What no document asks for is not in the library either.
func TestUnusedTypesAreNotLinked(t *testing.T) {
	for kind, types := range map[string][]string{
		"outbounds": {"ssh", "tor", "shadowtls", "snell", "naive", "hysteria", "socks", "http", "wireguard"},
		"inbounds":  {"mixed", "socks", "http", "redirect", "tproxy", "shadowsocks", "vmess"},
		"endpoints": {"wireguard", "tailscale"},
		"services":  {"resolved", "ssm-api", "derp", "api"},
	} {
		for _, name := range types {
			if err := openDocument([]byte(`{"` + kind + `":[{"type":"` + name + `","tag":"x"}]}`)); err == nil || !strings.Contains(err.Error(), "unknown") {
				t.Errorf("%s of type %s: %v", kind, name, err)
			}
		}
	}
}
