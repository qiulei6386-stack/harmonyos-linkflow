package engine

import (
	"encoding/json"
	"maps"
	"os"
	"path/filepath"
	"strings"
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

// The same nodes as backups, in whole documents of the App: all of them are read, in its order and under its names.
func TestMiniReadsTheBackupsTheAppWrites(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("testdata", "mini_nodes.json"))
	if err != nil {
		t.Fatal(err)
	}
	var f struct {
		Backups []struct {
			Names    []string
			Document json.RawMessage
		}
	}
	if err := json.Unmarshal(raw, &f); err != nil {
		t.Fatal(err)
	}
	read := 0
	for _, d := range f.Backups {
		var written struct {
			Tag     string
			Backups []struct{ Tag, Protocol, Server string }
		}
		if err := json.Unmarshal(d.Document, &written); err != nil {
			t.Fatal(err)
		}
		spec, ok := parseMini(string(d.Document))
		if !ok {
			t.Errorf("refused: %v", d.Names)
			continue
		}
		if spec.Tag != written.Tag || spec.Tag == "" || len(spec.Backups) != len(d.Names) || len(written.Backups) != len(d.Names) {
			t.Errorf("%q with %d of %d backups", spec.Tag, len(spec.Backups), len(d.Names))
			continue
		}
		for i, b := range spec.Backups {
			read++
			w := written.Backups[i]
			if b.Tag != w.Tag || b.Protocol != w.Protocol || !strings.EqualFold(b.Host, w.Server) && b.Endpoint.Addr().String() != w.Server {
				t.Errorf("%s: %q %q at %q %v instead of %q %q at %q", d.Names[i], b.Tag, b.Protocol, b.Host, b.Endpoint, w.Tag, w.Protocol, w.Server)
			}
		}
	}
	if read < 20 {
		t.Fatalf("%d backups", read)
	}
}
