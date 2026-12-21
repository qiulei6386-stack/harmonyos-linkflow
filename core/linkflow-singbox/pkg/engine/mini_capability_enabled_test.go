//go:build singbox && with_utls

package engine

import (
	"strings"
	"testing"
)

func TestMiniRealityCapabilityWithLibrary(t *testing.T) {
	c := NewController(&fakeBackend{linked: true})
	defer c.Stop()
	for _, flow := range []string{miniVisionFlow, ""} {
		input := strings.Replace(testVLESSDocument(), miniVisionFlow, flow, 1)
		report, parsed := runtimeConfig(input)
		if flow == miniVisionFlow && !miniVisionLinked {
			if report.Valid || parsed != nil || c.CheckConfig(input).Valid {
				t.Fatal("race build advertised Vision")
			}
			if res := c.Start(StartParams{TunFd: 123456, ConfigJSON: input}); res.OK || res.ErrorCode != ErrConfigInvalid {
				t.Fatal("expected pre-start refusal")
			}
			if raw, ok := parseMini(input); !ok {
				t.Fatal("invalid fixture")
			} else if dial, err := miniProxyOutbound(raw, nil); err == nil || dial != nil {
				t.Fatal("adapter ignored build capability")
			}
			continue
		}
		if !report.Valid || parsed == nil || parsed.Protocol != "vless" || !c.CheckConfig(input).Valid {
			t.Fatal("linked client incorrectly refused")
		}
		if dial, err := miniProxyOutbound(*parsed, nil); err != nil || dial == nil {
			t.Fatal("linked library disagrees with preflight")
		}
	}
}
