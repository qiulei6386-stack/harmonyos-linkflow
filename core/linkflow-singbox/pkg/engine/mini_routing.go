package engine

import (
	"bytes"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"strings"
)

// A smart-routing plan for mini-box, as MiniBoxRoutingCompiler.ets writes it. parseMini accepts it in the
// "routing" field of an overseas_proxy or designated_only document (ProfileConfigManager.planMiniBoxRun).

const (
	maxMiniRouteRules    = 64
	maxMiniRoutePatterns = 200000
	maxMiniRuleFileBytes = 8 << 20
)

var errMiniRouting = errors.New("mini-box routing plan")

// miniRouting is a checked plan with its rule-set files expanded in place.
type miniRouting struct {
	Policy                 string
	Fallback               string // what a request no rule matches gets: "direct" or "proxy"
	Rules                  []miniRoute
	BlockUnnamedDirectQUIC bool
	// The other exits the rules name, each once, in order of first use (the document's "outbounds").
	Exits []string
}

// miniRoute mirrors mini-box policy.Rule: the first rule whose names or prefixes match a request decides.
// Outbound names another exit for a proxy rule; "" is the primary node.
type miniRoute struct {
	ruleSet  string // Parser-assigned provenance. Inline and user exceptions have no rule-set identity.
	Action   string
	Outbound string
	Domains  []string
	Suffixes []string
	CIDRs    []string
}

type miniPlanJSON struct {
	Policy                 string         `json:"policy"`
	Fallback               string         `json:"fallback"`
	Rules                  []miniRuleJSON `json:"rules"`
	CNDomainsFile          string         `json:"cn_domains_file"`
	CNIPFile               string         `json:"cn_ip_file"`
	BlockUnnamedDirectQUIC bool           `json:"block_unnamed_direct_quic"`
}

type miniRuleJSON struct {
	Action   string   `json:"action"`
	Outbound string   `json:"outbound"`
	Domains  []string `json:"domains"`
	Suffixes []string `json:"suffixes"`
	CIDRs    []string `json:"cidrs"`
	RuleSet  string   `json:"rule_set"`
}

// miniExitTag mirrors mini-box policy.ValidOutbound (cross-checked in mini_exits_engine_test.go): 1 to 32
// lower-case letters, digits or hyphens, starting with a letter, other than an action name.
func miniExitTag(tag string) bool {
	if len(tag) == 0 || len(tag) > 32 || tag[0] < 'a' || tag[0] > 'z' || tag == "direct" || tag == "proxy" || tag == "block" {
		return false
	}
	for i := 0; i < len(tag); i++ {
		c := tag[i]
		if !(c >= 'a' && c <= 'z') && !(c >= '0' && c <= '9') && c != '-' {
			return false
		}
	}
	return true
}

// A sing-box source rule set, versions 1 to 3. Only the fields mini-box can express are known: any other
// field refuses the file instead of being skipped.
type miniRuleSetJSON struct {
	Version int                   `json:"version"`
	Rules   []miniRuleSetRuleJSON `json:"rules"`
}

// Absent lists are fine. Explicit null must not silently remove a condition.
type miniRuleStrings []string

func (v *miniRuleStrings) UnmarshalJSON(raw []byte) error {
	var items []string
	if err := json.Unmarshal(raw, &items); err != nil || items == nil {
		return errors.New("expected a list of patterns")
	}
	*v = items
	return nil
}

type miniRuleSetRuleJSON struct {
	Type         json.RawMessage `json:"type"`
	Invert       json.RawMessage `json:"invert"`
	Domain       miniRuleStrings `json:"domain"`
	DomainSuffix miniRuleStrings `json:"domain_suffix"`
	IPCIDR       miniRuleStrings `json:"ip_cidr"`
}

func miniRefuse(reason string) error { return fmt.Errorf("%w: %s", errMiniRouting, reason) }

// decodeMiniStrict decodes exactly one JSON value with no fields beyond those of v.
func decodeMiniStrict(data []byte, v any) error {
	if !json.Valid(data) {
		return miniRefuse("not a single JSON value")
	}
	d := json.NewDecoder(bytes.NewReader(data))
	d.DisallowUnknownFields()
	if err := d.Decode(v); err != nil {
		return miniRefuse(err.Error())
	}
	return nil
}

// parseMiniRouting checks a plan and expands its rule-set files, read with readFile. It fails closed: an
// unknown field, an action other than direct or proxy, a fallback that does not belong to the policy, a
// rule without patterns, a placeholder without its file or a file without its placeholder, a pattern
// mini-box cannot match, or a rule-set entry it cannot express refuses the whole plan. Nothing is dropped
// and nothing is guessed.
func parseMiniRouting(raw []byte, readFile func(string) ([]byte, error)) (miniRouting, error) {
	var p miniPlanJSON
	if err := decodeMiniStrict(raw, &p); err != nil {
		return miniRouting{}, err
	}
	switch p.Policy {
	case "overseas_proxy", "designated_only", "global_proxy":
	default:
		return miniRouting{}, miniRefuse("unknown policy")
	}
	fallback := "proxy"
	if p.Policy == "designated_only" {
		fallback = "direct"
	}
	if p.Fallback != fallback {
		return miniRouting{}, miniRefuse("the fallback does not belong to the policy")
	}
	if p.Policy == "designated_only" && !p.BlockUnnamedDirectQUIC {
		// Only names keep designated services on the node there; a nameless QUIC flow must fall back
		// to a stream whose name is visible.
		return miniRouting{}, miniRefuse("designated_only must refuse nameless direct QUIC")
	}
	if p.Policy == "global_proxy" && (p.CNDomainsFile != "" || p.CNIPFile != "") {
		return miniRouting{}, miniRefuse("global_proxy has no domestic rule set")
	}
	if len(p.Rules) == 0 || len(p.Rules) > maxMiniRouteRules {
		return miniRouting{}, miniRefuse("rule count")
	}
	out := miniRouting{Policy: p.Policy, Fallback: p.Fallback, BlockUnnamedDirectQUIC: p.BlockUnnamedDirectQUIC}
	used := make(map[string]bool, 2)
	total := 0
	for i, r := range p.Rules {
		if r.Action != "direct" && r.Action != "proxy" {
			return miniRouting{}, miniRefuse(fmt.Sprintf("rules[%d]: action", i))
		}
		if r.Outbound != "" {
			// Another exit only for a proxy rule of the plan's own patterns, never for a rule-set file.
			if r.Action != "proxy" || r.RuleSet != "" || !miniExitTag(r.Outbound) {
				return miniRouting{}, miniRefuse(fmt.Sprintf("rules[%d]: exit", i))
			}
			if !slices.Contains(out.Exits, r.Outbound) {
				out.Exits = append(out.Exits, r.Outbound)
			}
		}
		route := miniRoute{Action: r.Action, Outbound: r.Outbound, Domains: r.Domains, Suffixes: r.Suffixes, CIDRs: r.CIDRs}
		if r.RuleSet != "" {
			if len(r.Domains)+len(r.Suffixes)+len(r.CIDRs) != 0 || used[r.RuleSet] {
				return miniRouting{}, miniRefuse(fmt.Sprintf("rules[%d]: a rule-set placeholder stands alone and once", i))
			}
			used[r.RuleSet] = true
			var file string
			addresses := false
			switch r.RuleSet {
			case "cn_domains":
				file = p.CNDomainsFile
			case "cn_ip":
				file, addresses = p.CNIPFile, true
			default:
				return miniRouting{}, miniRefuse(fmt.Sprintf("rules[%d]: unknown rule set", i))
			}
			if file == "" {
				return miniRouting{}, miniRefuse(fmt.Sprintf("rules[%d]: rule set without its file", i))
			}
			loaded, err := loadMiniRuleSet(file, addresses, readFile)
			if err != nil {
				return miniRouting{}, err
			}
			loaded.Action, loaded.ruleSet = r.Action, r.RuleSet
			route = loaded
		}
		count := len(route.Domains) + len(route.Suffixes) + len(route.CIDRs)
		if count == 0 {
			return miniRouting{}, miniRefuse(fmt.Sprintf("rules[%d]: no patterns", i))
		}
		if total += count; total > maxMiniRoutePatterns {
			return miniRouting{}, miniRefuse("too many patterns")
		}
		if reason := checkMiniPatterns(route); reason != "" {
			return miniRouting{}, miniRefuse(fmt.Sprintf("rules[%d]: %s", i, reason))
		}
		out.Rules = append(out.Rules, route)
	}
	if (p.CNDomainsFile != "") != used["cn_domains"] || (p.CNIPFile != "") != used["cn_ip"] {
		return miniRouting{}, miniRefuse("a rule-set file without its placeholder")
	}
	return out, nil
}

// loadMiniRuleSet reads one rule-pack file: names only for cn_domains, address ranges only for cn_ip.
func loadMiniRuleSet(file string, addresses bool, readFile func(string) ([]byte, error)) (miniRoute, error) {
	if !filepath.IsAbs(file) || filepath.Clean(file) != file || !strings.HasSuffix(file, ".json") || strings.ContainsRune(file, 0) {
		return miniRoute{}, miniRefuse("rule-set path")
	}
	data, err := readFile(file)
	if err != nil {
		return miniRoute{}, miniRefuse("rule-set file unreadable")
	}
	if len(data) > maxMiniRuleFileBytes {
		return miniRoute{}, miniRefuse("rule-set file too large")
	}
	var rs miniRuleSetJSON
	if err := decodeMiniStrict(data, &rs); err != nil {
		return miniRoute{}, err
	}
	if rs.Version < 1 || rs.Version > 3 || len(rs.Rules) == 0 {
		return miniRoute{}, miniRefuse("rule-set version or rules")
	}
	// A rule set matches when any of its rules does; with one action for all of them that is one rule.
	var r miniRoute
	for _, e := range rs.Rules {
		// Match the ArkTS importer: explicit defaults are equivalent to omission.
		// Validate each row before flattening so a good row cannot mask an empty one.
		if (e.Type != nil && !bytes.Equal(e.Type, []byte(`"default"`))) || (e.Invert != nil && !bytes.Equal(e.Invert, []byte("false"))) {
			return miniRoute{}, miniRefuse("rule-set entry must be plain and non-inverted")
		}
		if len(e.Domain)+len(e.DomainSuffix)+len(e.IPCIDR) == 0 {
			return miniRoute{}, miniRefuse("rule-set entry has no patterns")
		}
		if addresses && (e.Domain != nil || e.DomainSuffix != nil) || !addresses && e.IPCIDR != nil {
			return miniRoute{}, miniRefuse("rule-set entries of the wrong kind")
		}
		r.Domains = append(r.Domains, e.Domain...)
		r.Suffixes = append(r.Suffixes, e.DomainSuffix...)
		r.CIDRs = append(r.CIDRs, e.IPCIDR...)
	}
	return r, nil
}

// readMiniRuleFile reads a rule-pack file, refusing one larger than mini-box will hold.
func readMiniRuleFile(path string) ([]byte, error) {
	f, err := os.Open(path)
	if err != nil {
		return nil, err
	}
	defer f.Close()
	data, err := io.ReadAll(io.LimitReader(f, maxMiniRuleFileBytes+1))
	if err != nil {
		return nil, err
	}
	if len(data) > maxMiniRuleFileBytes {
		return nil, miniRefuse("rule-set file too large")
	}
	return data, nil
}

// checkMiniPatterns returns why mini-box's policy would refuse a rule's patterns, or "".
func checkMiniPatterns(r miniRoute) string {
	bad := 0
	for _, s := range r.Domains {
		if !miniValidName(s, false) {
			bad++
		}
	}
	for _, s := range r.Suffixes {
		if !miniValidName(s, true) {
			bad++
		}
	}
	if bad > 0 {
		return fmt.Sprintf("%d names mini-box cannot match", bad)
	}
	for _, s := range r.CIDRs {
		if p, err := netip.ParsePrefix(s); err != nil || p != p.Masked() {
			bad++
		}
	}
	if bad > 0 {
		return fmt.Sprintf("%d address ranges mini-box cannot match", bad)
	}
	return ""
}

// miniValidName mirrors domain() in mini-box's policy package (cross-checked in mini_routing_policy_test.go):
// ASCII letters, digits and hyphens, labels of 1 to 63 bytes without a hyphen at either end, at most 253
// bytes after one trailing dot (and, for a suffix, one leading dot) is removed, not all digits.
func miniValidName(s string, suffix bool) bool {
	if suffix {
		s = strings.TrimPrefix(s, ".")
	}
	s = strings.TrimSuffix(s, ".")
	if len(s) == 0 || len(s) > 253 {
		return false
	}
	numeric := true
	for _, label := range strings.Split(s, ".") {
		if len(label) == 0 || len(label) > 63 || label[0] == '-' || label[len(label)-1] == '-' {
			return false
		}
		for i := 0; i < len(label); i++ {
			c := label[i]
			if c >= '0' && c <= '9' {
				continue
			}
			if c != '-' && !(c >= 'a' && c <= 'z') && !(c >= 'A' && c <= 'Z') {
				return false
			}
			numeric = false
		}
	}
	return !numeric
}
