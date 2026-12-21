package platform

import (
	"errors"
	"net/netip"
	"testing"
)

func testSpec() TunnelSpec {
	return TunnelSpec{
		Addresses: []netip.Prefix{netip.MustParsePrefix("10.88.0.2/24")},
		DNS:       []netip.Addr{netip.MustParseAddr("10.88.0.53")},
		MTU:       1400,
		Routes:    []netip.Prefix{netip.MustParsePrefix("0.0.0.0/0")},
	}
}

func mustLookup(t testing.TB, k Kind) Profile {
	t.Helper()
	p, err := Lookup(k)
	if err != nil {
		t.Fatal(err)
	}
	return p
}

func TestEveryHostHasAProfile(t *testing.T) {
	want := map[Kind]struct {
		protection  Protection
		perApp      bool
		splitScreen bool
		lidSleep    bool
	}{
		IPhone:        {ProtectImplicit, false, false, false},
		IPad:          {ProtectImplicit, false, true, false},
		AndroidPhone:  {ProtectPerSocket, true, true, false},
		AndroidTablet: {ProtectPerSocket, true, true, false},
		Mac:           {ProtectImplicit, false, true, true},
		Windows:       {ProtectBindInterface, false, true, true},
		HarmonyOS:     {ProtectPerSocket, true, true, false},
	}
	if len(Kinds) != 7 || len(want) != 7 || len(profiles) != 7 {
		t.Fatalf("hosts: %d kinds, %d profiles", len(Kinds), len(profiles))
	}
	for _, k := range Kinds {
		p := mustLookup(t, k)
		w, ok := want[k]
		if !ok || p.Kind != k || p.TunnelAPI == "" {
			t.Fatalf("%s: %+v", k, p)
		}
		if p.Protection != w.protection || p.PerAppScope != w.perApp || p.SplitScreen != w.splitScreen || p.LidSleep != w.lidSleep {
			t.Errorf("%s: %+v", k, p)
		}
		if p.MinMTU < 1280 || p.MinMTU > p.MaxMTU {
			t.Errorf("%s: MTU range %d..%d", k, p.MinMTU, p.MaxMTU)
		}
		switch p.IPv6Tunnel {
		case Supported, Unsupported, DeviceDependent:
		default:
			t.Errorf("%s: IPv6 %q", k, p.IPv6Tunnel)
		}
	}
	if _, err := Lookup("television"); !errors.Is(err, ErrUnknownKind) {
		t.Fatalf("unknown host: %v", err)
	}
}

func TestValidateTunnelAccepts(t *testing.T) {
	dual := testSpec()
	dual.Addresses = append(dual.Addresses, netip.MustParsePrefix("fd00:88::2/64"))
	dual.DNS = append(dual.DNS, netip.MustParseAddr("fd00:88::53"))
	dual.Routes = append(dual.Routes, netip.MustParsePrefix("::/0"))
	dual.IPv6Confirmed = true
	for _, k := range Kinds {
		p := mustLookup(t, k)
		if err := ValidateTunnel(p, testSpec()); err != nil {
			t.Errorf("%s IPv4: %v", k, err)
		}
		if err := ValidateTunnel(p, dual); err != nil {
			t.Errorf("%s dual stack: %v", k, err)
		}
	}
	for _, prefix := range []string{"10.88.0.2/32", "100.64.0.2/10", "172.19.0.1/30", "192.168.7.9/24"} {
		s := testSpec()
		s.Addresses = []netip.Prefix{netip.MustParsePrefix(prefix)}
		if err := ValidateTunnel(mustLookup(t, AndroidPhone), s); err != nil {
			t.Errorf("%s: %v", prefix, err)
		}
	}
	// The three-app scope stays a three-app scope on the hosts that can limit a tunnel to apps.
	apps := testSpec()
	apps.Apps = []string{"com.example.browser", "com.example.travel", "com.example.compat"}
	for _, k := range []Kind{AndroidPhone, AndroidTablet, HarmonyOS} {
		if err := ValidateTunnel(mustLookup(t, k), apps); err != nil {
			t.Errorf("%s per-app: %v", k, err)
		}
	}
}

func TestValidateTunnelRefusesInsteadOfAdjusting(t *testing.T) {
	v6 := func(s *TunnelSpec) {
		s.Addresses = append(s.Addresses, netip.MustParsePrefix("fd00:88::2/64"))
		s.Routes = append(s.Routes, netip.MustParsePrefix("::/0"))
	}
	for _, tc := range []struct {
		name   string
		kind   Kind
		change func(*TunnelSpec)
		code   string
	}{
		{"no address", AndroidPhone, func(s *TunnelSpec) { s.Addresses = nil }, "address"},
		{"public address", AndroidPhone, func(s *TunnelSpec) { s.Addresses[0] = netip.MustParsePrefix("8.8.8.8/32") }, "address"},
		{"network address", Windows, func(s *TunnelSpec) { s.Addresses[0] = netip.MustParsePrefix("10.88.0.0/24") }, "address"},
		{"broadcast address", Windows, func(s *TunnelSpec) { s.Addresses[0] = netip.MustParsePrefix("10.88.0.255/24") }, "address"},
		{"short prefix", Mac, func(s *TunnelSpec) { s.Addresses[0] = netip.MustParsePrefix("10.0.0.1/7") }, "address"},
		{"two IPv4 addresses", IPhone, func(s *TunnelSpec) {
			s.Addresses = append(s.Addresses, netip.MustParsePrefix("10.89.0.2/24"))
		}, "address_family"},
		{"global IPv6", AndroidPhone, func(s *TunnelSpec) { v6(s); s.Addresses[1] = netip.MustParsePrefix("2001:db8::2/64") }, "address"},
		{"IPv6 anycast", AndroidPhone, func(s *TunnelSpec) { v6(s); s.Addresses[1] = netip.MustParsePrefix("fd00:88::/64") }, "address"},
		{"IPv6 short prefix", AndroidPhone, func(s *TunnelSpec) { v6(s); s.Addresses[1] = netip.MustParsePrefix("fd00:88::2/48") }, "address"},
		{"IPv6 unconfirmed", HarmonyOS, v6, "ipv6_unconfirmed"},
		{"MTU too small", AndroidPhone, func(s *TunnelSpec) { s.MTU = 1200 }, "mtu"},
		{"MTU too large", Windows, func(s *TunnelSpec) { s.MTU = 9000 }, "mtu"},
		{"resolver without family", IPad, func(s *TunnelSpec) { s.DNS = []netip.Addr{netip.MustParseAddr("fd00:88::53")} }, "dns"},
		{"unspecified resolver", IPad, func(s *TunnelSpec) { s.DNS = []netip.Addr{netip.IPv4Unspecified()} }, "dns"},
		{"no route", AndroidTablet, func(s *TunnelSpec) { s.Routes = nil }, "no_scope"},
		{"route not a prefix", AndroidTablet, func(s *TunnelSpec) { s.Routes = []netip.Prefix{netip.MustParsePrefix("10.1.2.3/8")} }, "route"},
		{"route without family", AndroidTablet, func(s *TunnelSpec) { s.Routes = []netip.Prefix{netip.MustParsePrefix("::/0")} }, "route"},
		{"per-app on iPhone", IPhone, func(s *TunnelSpec) { s.Apps = []string{"com.example.chat"} }, "per_app_unsupported"},
		{"per-app on Windows", Windows, func(s *TunnelSpec) { s.Apps = []string{"chat.exe"} }, "per_app_unsupported"},
		{"bad app id", HarmonyOS, func(s *TunnelSpec) { s.Apps = []string{"com.example chat"} }, "apps"},
		{"repeated app id", AndroidPhone, func(s *TunnelSpec) { s.Apps = []string{"com.example.chat", "com.example.chat"} }, "apps"},
	} {
		t.Run(tc.name, func(t *testing.T) {
			s := testSpec()
			tc.change(&s)
			err := ValidateTunnel(mustLookup(t, tc.kind), s)
			var se *SpecError
			if !errors.As(err, &se) || se.Code != tc.code {
				t.Fatalf("got %v, want code %q", err, tc.code)
			}
		})
	}
	if err := ValidateTunnel(Profile{}, testSpec()); err == nil {
		t.Fatal("accepted a spec without a host profile")
	}
}
