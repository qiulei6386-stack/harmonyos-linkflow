package platform_test

import (
	"errors"
	"slices"
	"strings"
	"testing"

	"linkflow.local/mini-box/platform"
)

// Several exits are a core capability (policy.Rule.Outbound with Outbounds.Extra), the same on every host:
// mini-box admits them with its own adapters; a table without them refuses, naming no other core.
func TestSeveralExitsAreAdmittedOnlyWhereTheCoreHasThem(t *testing.T) {
	mini := platform.MiniBoxSupport()
	if !mini.Exits {
		t.Fatal("the mini-box table does not list several exits")
	}
	if err := platform.Admit(platform.MiniBox, mini, platform.Needs{Protocol: "trojan", UDP: true, Exits: true,
		RuleKinds: []string{"domain", "suffix", "cidr"}}); err != nil {
		t.Fatal(err)
	}
	// Exits never stand in for a protocol the module lacks: VLESS still needs its host adapter's own table.
	err := platform.Admit(platform.MiniBox, mini, platform.Needs{Protocol: "vless", Reality: true, Exits: true})
	var refused *platform.UnsupportedError
	if !errors.As(err, &refused) || !slices.Equal(refused.Missing, []string{`protocol "vless"`, "reality"}) {
		t.Fatalf("%v", err)
	}
	without := platform.CoreSupport{Core: platform.SingBox, Protocols: []string{"trojan"}, Transports: []string{"tcp"}}
	err = platform.Admit(platform.SingBox, without, platform.Needs{Protocol: "trojan", Exits: true})
	if !errors.As(err, &refused) || !slices.Equal(refused.Missing, []string{"several exits"}) {
		t.Fatalf("%v", err)
	}
	if strings.Contains(err.Error(), string(platform.MiniBox)) {
		t.Fatalf("the refusal names the other core: %v", err)
	}
}
