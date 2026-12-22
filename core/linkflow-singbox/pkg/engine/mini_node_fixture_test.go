package engine

import (
	"encoding/json"
	"maps"
	"os"
	"path/filepath"
	"testing"
)

// The nodes in testdata/mini_nodes.json are written by ProfileConfigManager.ets itself, with its verdict on each
// (tests/stage2/minibox_named_ss_vmess.test.mjs). parseMini must agree on every one: a node only one side
// accepts would either fail after the App promised it runs, or run without the App's checks.
func TestMiniAgreesWithTheAppOnEveryNode(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("testdata", "mini_nodes.json"))
	if err != nil {
		t.Fatal(err)
	}
	var f struct {
		Document map[string]any
		Cases    []struct {
			Name, Verdict string
			Node          map[string]any
		}
	}
	if err := json.Unmarshal(raw, &f); err != nil {
		t.Fatal(err)
	}
	seen := map[string]int{}
	for _, c := range f.Cases {
		seen[c.Verdict]++
		doc := maps.Clone(f.Document)
		maps.Copy(doc, c.Node)
		text, err := json.Marshal(doc)
		if err != nil {
			t.Fatal(err)
		}
		_, ok := parseMini(string(text))
		switch c.Verdict {
		case "runs":
			if !ok {
				t.Errorf("%s: the App runs it, Go refuses it", c.Name)
			}
		case "refused":
			if ok {
				t.Errorf("%s: the App refuses it, Go runs it", c.Name)
			}
		case "app_only": // only the App refuses it, and never writes it: see the suite above
		default:
			t.Errorf("%s: verdict %q", c.Name, c.Verdict)
		}
	}
	if seen["runs"] < 20 || seen["refused"] < 20 {
		t.Fatalf("cases: %v", seen)
	}
}
