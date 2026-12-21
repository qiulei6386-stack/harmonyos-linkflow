package platform_test

import (
	"errors"
	"reflect"
	"slices"
	"strings"
	"testing"

	"linkflow.local/mini-box/platform"
	"linkflow.local/mini-box/policy"
	"linkflow.local/mini-box/socks5"
	"linkflow.local/mini-box/trojan"
)

func TestMiniBoxRunsOnlyWhatItHas(t *testing.T) {
	mini := platform.MiniBoxSupport()
	for _, needs := range []platform.Needs{
		{Protocol: "trojan", Transport: "tcp", UDP: true, RuleKinds: []string{"domain", "suffix", "cidr", "network", "port"}},
		{Protocol: " Trojan "},
		{Protocol: "socks5", RuleKinds: []string{"suffix"}},
	} {
		if err := platform.Admit(platform.MiniBox, mini, needs); err != nil {
			t.Errorf("%+v: %v", needs, err)
		}
	}
	for _, tc := range []struct {
		needs   platform.Needs
		missing []string
	}{
		{platform.Needs{Protocol: "vless", Transport: "ws", Reality: true, UTLS: true}, []string{`protocol "vless"`, "transport ws", "reality", "utls"}},
		{platform.Needs{Protocol: "trojan", Flow: "xtls-rprx-vision"}, []string{"flow xtls-rprx-vision"}},
		{platform.Needs{Protocol: "socks5", UDP: true}, []string{"udp over socks5"}},
		{platform.Needs{Protocol: "trojan", Groups: true, RuleKinds: []string{"keyword", "rule_set", "keyword", "domain"}}, []string{"proxy groups", "rule keyword", "rule rule_set"}},
		{platform.Needs{Protocol: "trojan", Transport: "xhttp"}, []string{"transport xhttp"}},
		{platform.Needs{}, []string{`protocol ""`}},
	} {
		err := platform.Admit(platform.MiniBox, mini, tc.needs)
		var refused *platform.UnsupportedError
		if !errors.As(err, &refused) || !errors.Is(err, platform.ErrCoreUnsupported) {
			t.Fatalf("%+v: %v", tc.needs, err)
		}
		if refused.Core != platform.MiniBox || !slices.Equal(refused.Missing, tc.missing) {
			t.Errorf("%+v: %+v", tc.needs, refused)
		}
		// The refusal never offers the other core: switching is the user's call.
		if strings.Contains(err.Error(), string(platform.SingBox)) {
			t.Errorf("the refusal names the other core: %v", err)
		}
	}
}

func TestSingBoxIsJudgedByItsOwnTable(t *testing.T) {
	sing := platform.CoreSupport{
		Core:       platform.SingBox,
		Protocols:  []string{"trojan", "vless", "vmess", "shadowsocks", "hysteria2"},
		UDP:        []string{"trojan", "vless", "vmess", "shadowsocks", "hysteria2"},
		Transports: []string{"tcp", "ws", "grpc", "h2", "httpupgrade"},
		Flows:      []string{"xtls-rprx-vision"},
		RuleKinds:  []string{"domain", "suffix", "keyword", "cidr", "network", "port", "rule_set"},
		Reality:    true,
		UTLS:       true,
		Groups:     true,
	}
	needs := platform.Needs{Protocol: "vless", Flow: "xtls-rprx-vision", Reality: true, UTLS: true, UDP: true, Groups: true}
	if err := platform.Admit(platform.SingBox, sing, needs); err != nil {
		t.Fatal(err)
	}
	err := platform.Admit(platform.SingBox, sing, platform.Needs{Protocol: "vless", Transport: "xhttp"})
	var refused *platform.UnsupportedError
	if !errors.As(err, &refused) || refused.Core != platform.SingBox || !slices.Equal(refused.Missing, []string{"transport xhttp"}) {
		t.Fatalf("%v", err)
	}
	if strings.Contains(err.Error(), string(platform.MiniBox)) {
		t.Fatalf("the refusal names the other core: %v", err)
	}
	// One core's table never vouches for the other, and there is no automatic core.
	if err := platform.Admit(platform.SingBox, platform.MiniBoxSupport(), platform.Needs{Protocol: "trojan"}); !errors.Is(err, platform.ErrUnknownCore) {
		t.Fatalf("mixed tables: %v", err)
	}
	if err := platform.Admit("auto", sing, platform.Needs{Protocol: "trojan"}); !errors.Is(err, platform.ErrUnknownCore) {
		t.Fatalf("automatic core: %v", err)
	}
}

// MiniBoxSupport must follow the code in this module: an adapter for each protocol and a policy.Rule
// field for each rule kind. A new field in policy.Rule fails here until the table is decided.
func TestMiniBoxTableFollowsTheModule(t *testing.T) {
	adapters := map[string]any{"trojan": trojan.New, "socks5": socks5.New}
	mini := platform.MiniBoxSupport()
	for _, p := range mini.Protocols {
		if adapters[p] == nil {
			t.Errorf("no adapter for %s", p)
		}
	}
	if len(mini.Protocols) != len(adapters) {
		t.Errorf("adapters %d, protocols %v", len(adapters), mini.Protocols)
	}
	kinds := map[string]string{"Domains": "domain", "Suffixes": "suffix", "CIDRs": "cidr", "Network": "network", "Ports": "port"}
	var fromRule []string
	rule := reflect.TypeOf(policy.Rule{})
	for i := range rule.NumField() {
		name := rule.Field(i).Name
		// Action and Outbound describe the result, not a predicate. Check the
		// field separately so adding a new match type still fails this test.
		if name == "Outbound" {
			if rule.Field(i).Type.Kind() != reflect.String || rule.Field(i).Tag.Get("json") != "outbound,omitempty" {
				t.Error("expected a named exit on the route action")
			}
			continue
		}
		if name == "Action" {
			continue
		}
		kind, ok := kinds[name]
		if !ok {
			t.Errorf("policy.Rule has a new field %s: decide whether MiniBoxSupport lists it", name)
			continue
		}
		fromRule = append(fromRule, kind)
	}
	got := slices.Clone(mini.RuleKinds)
	slices.Sort(got)
	slices.Sort(fromRule)
	if !slices.Equal(got, fromRule) {
		t.Errorf("rule kinds %v, policy.Rule has %v", got, fromRule)
	}
}
