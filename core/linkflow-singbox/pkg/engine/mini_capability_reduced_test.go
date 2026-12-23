//go:build !singbox || !with_utls

package engine

import (
	"strings"
	"testing"
)

// The grammar can be checked everywhere. Runtime selection also requires the
// compiled client. Never reach backend setup for a build that cannot run it.
func TestMiniRealityUnavailableBeforeStart(t *testing.T) {
	c := NewController(&fakeBackend{linked: true})
	defer c.Stop()
	for _, flow := range []string{miniVisionFlow, ""} {
		input := strings.Replace(testVLESSDocument(), miniVisionFlow, flow, 1)
		if _, ok := parseMini(input); !ok {
			t.Fatal("synthetic grammar changed")
		}
		report, parsed := runtimeConfig(input)
		if report.Valid || parsed != nil || c.CheckConfig(input).Valid {
			t.Errorf("unavailable adapter advertised for %q", flow)
		}
		if miniLinked && !strings.Contains(strings.Join(report.Errors, " "), "with_utls") {
			t.Errorf("missing explicit build capability error")
		}
		result := c.Start(StartParams{TunFd: 123456, ConfigJSON: input})
		if result.OK || result.Running || result.ErrorCode != ErrConfigInvalid {
			t.Errorf("expected a config rejection, got %s", result.ErrorCode)
		}
	}
	if c.CheckConfig(syntheticMiniTrojanDocument).Valid != miniLinked {
		t.Fatal("independent Trojan availability changed")
	}
}

// VLESS over plain TLS needs neither REALITY nor a browser's fingerprint, and every node of a document is asked.
func TestMiniVLESSOverTLSWithoutTheLibraryClient(t *testing.T) {
	node := `"protocol":"vless","server":"203.0.113.7","server_name":"tls.example.test","uuid":"` + testVLESSUUID + `","tls":true`
	exit := func(fields string) string {
		return exitsDocument("overseas_proxy", exitsPlan, `[{"tag":"proxy-x1","server_port":443,`+fields+`}]`)
	}
	reality := `"protocol":"vless","server":"203.0.113.7","server_name":"tls.example.test","uuid":"` + testVLESSUUID +
		`","reality_public_key":"` + testVLESSKey() + `","utls_fingerprint":"chrome"`
	for text, want := range map[string]bool{
		miniNodeDocument(node):                                  miniLinked,
		miniNodeDocument(node + `,"ws_path":"/"`):               miniLinked,
		miniNodeDocument(node + `,"grpc":true`):                 miniLinked,
		exit(node):                                              miniLinked,
		miniNodeDocument(node + `,"utls_fingerprint":"chrome"`): false,
		miniNodeDocument(node + `,"flow":"xtls-rprx-vision"`):   false,
		exit(node + `,"flow":"xtls-rprx-vision"`):               false,
		exit(reality): false,
	} {
		if _, ok := parseMini(text); !ok {
			t.Fatalf("invalid fixture: %s", text)
		}
		if report, _ := runtimeConfig(text); report.Valid != want {
			t.Errorf("valid=%t, want %t: %s", report.Valid, want, text)
		}
	}
}
