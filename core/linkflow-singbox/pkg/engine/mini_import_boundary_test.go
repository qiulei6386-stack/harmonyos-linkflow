package engine

import (
	"errors"
	"testing"
)

func TestMiniImportMixedRows(t *testing.T) {
	for _, tc := range []struct {
		name, tail string
		valid      bool
	}{
		{"empty row", "{}", false},
		{"empty list", `{"domain_suffix":[]}`, false},
		{"null row", "null", false},
		{"no condition", `{"type":"default","invert":false}`, false},
		{"inverted", `{"domain":["extra.cn"],"invert":true}`, false},
		{"logical", `{"type":"logical","domain":["extra.cn"]}`, false},
		{"plain defaults", `{"domain":["extra.cn"],"type":"default","invert":false}`, true},
		{"null invert", `{"domain":["extra.cn"],"invert":null}`, false},
		{"null condition", `{"domain":["extra.cn"],"domain_suffix":null}`, false},
		{"valid second", `{"domain":["extra.cn"]}`, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			data := `{"version":3,"rules":[{"domain_suffix":["demo.cn"]},` + tc.tail + `]}`
			r, err := parseMiniRouting(mustJSON(t, testPlan()), testRuleFiles(map[string]string{testCNDomains: data, testCNIP: testRuleSets[testCNIP]}))
			if tc.valid {
				if err != nil || len(r.Rules) != 5 || len(r.Rules[3].Domains) != 1 || len(r.Rules[3].Suffixes) != 1 {
					t.Fatalf("expected both conditions, got %v", err)
				}
			} else if !errors.Is(err, errMiniRouting) || len(r.Rules) > 0 {
				t.Fatal("accepted an invalid row or leaked partial rules")
			}
		})
	}
}
