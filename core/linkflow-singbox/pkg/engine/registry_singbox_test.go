//go:build singbox

package engine

import (
	"context"
	"encoding/json"
	"errors"
	"os"
	"path/filepath"
	"strings"
	"testing"

	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/option"
	sjson "github.com/sagernet/sing/common/json"
	"github.com/sagernet/sing/service"
)

// openDocument builds everything a document names, as a start does, and starts nothing.
func openDocument(document []byte) error {
	ctx := service.ContextWith[adapter.PlatformInterface](singBoxContext(context.Background()), newOhosPlatformAdapter(-1, "", "", nil))
	options, err := sjson.UnmarshalExtendedContext[option.Options](ctx, document)
	if err != nil {
		return err
	}
	instance, err := box.New(box.Options{Options: options, Context: ctx})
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
