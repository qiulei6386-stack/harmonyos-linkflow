package engine

import (
	"strings"
	"testing"
)

// A build without the QUIC library refuses these nodes before anything starts, as the primary node or as another
// exit, and says why. The grammar is the same in every build.
func TestMiniQUICNodesNeedTheLibrary(t *testing.T) {
	exit := `{"tag":"proxy-x1","server_port":443,` + "@}"
	for name, fields := range map[string]string{
		"hysteria2": `"protocol":"hysteria2","server":"node.example.test","server_name":"tls.example.test","password":"fixture"`,
		"tuic": `"protocol":"tuic","server":"203.0.113.7","server_name":"tls.example.test","uuid":"` + testVLESSUUID +
			`","alpn":"h3","congestion_control":"bbr","udp_relay_mode":"native"`,
	} {
		for where, document := range map[string]string{
			"primary": miniNodeDocument(fields),
			"exit":    exitsDocument("overseas_proxy", exitsPlan, "["+strings.Replace(exit, "@", fields, 1)+"]"),
		} {
			if _, ok := parseMini(document); !ok {
				t.Fatalf("%s as %s: invalid fixture", name, where)
			}
			report, spec := runtimeConfig(document)
			if want := miniLinked && miniQUICLinked; report.Valid != want || (spec != nil) != want {
				t.Errorf("%s as %s: valid=%t in a build with QUIC=%t", name, where, report.Valid, miniQUICLinked)
			}
			if miniLinked && !miniQUICLinked && !strings.Contains(strings.Join(report.Errors, " "), "with_quic") {
				t.Errorf("%s as %s: %v", name, where, report.Errors)
			}
		}
	}
}
