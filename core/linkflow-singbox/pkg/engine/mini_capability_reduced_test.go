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
