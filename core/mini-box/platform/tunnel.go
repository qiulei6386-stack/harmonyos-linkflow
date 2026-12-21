package platform

import (
	"fmt"
	"net/netip"
	"strings"
)

// TunnelSpec is the tunnel the host is about to ask its OS for.
type TunnelSpec struct {
	// Interface addresses with their prefix length, at most one per address family.
	Addresses []netip.Prefix
	// Resolvers the OS uses inside the tunnel.
	DNS []netip.Addr
	MTU int
	// Destinations sent into the tunnel. At least one is required.
	Routes []netip.Prefix
	// When non-empty, only these apps use the tunnel (per-app scope).
	Apps []string
	// The host checked on this device that an IPv6 tunnel works. Needed where the profile's IPv6Tunnel
	// is DeviceDependent; ignored elsewhere.
	IPv6Confirmed bool
}

// SpecError explains why a tunnel spec is refused. Code is stable for tests and diagnostics; Detail
// never contains credentials or server names.
type SpecError struct {
	Code   string
	Detail string
}

func (e *SpecError) Error() string { return "platform: tunnel " + e.Code + ": " + e.Detail }

var sharedAddressSpace = netip.MustParsePrefix("100.64.0.0/10")

// ValidateTunnel checks a spec against a host profile. It never adjusts the spec: a value the host
// cannot honour is refused, so for example a per-app scope can never turn into a whole-device tunnel
// and an unconfirmed IPv6 address is never silently dropped.
func ValidateTunnel(p Profile, s TunnelSpec) error {
	if p.Kind == "" {
		return &SpecError{Code: "profile", Detail: "missing host profile"}
	}
	if len(s.Addresses) == 0 {
		return &SpecError{Code: "address", Detail: "no tunnel address"}
	}
	has4, has6 := false, false
	for _, a := range s.Addresses {
		if err := checkAddress(a); err != nil {
			return err
		}
		if a.Addr().Is4() {
			if has4 {
				return &SpecError{Code: "address_family", Detail: "more than one IPv4 address"}
			}
			has4 = true
		} else {
			if has6 {
				return &SpecError{Code: "address_family", Detail: "more than one IPv6 address"}
			}
			has6 = true
		}
	}
	if has6 {
		switch p.IPv6Tunnel {
		case Unsupported:
			return &SpecError{Code: "ipv6_unsupported", Detail: string(p.Kind) + " cannot carry an IPv6 tunnel"}
		case DeviceDependent:
			if !s.IPv6Confirmed {
				return &SpecError{Code: "ipv6_unconfirmed", Detail: "IPv6 tunnel not confirmed on this device"}
			}
		}
	}
	if s.MTU < p.MinMTU || s.MTU > p.MaxMTU {
		return &SpecError{Code: "mtu", Detail: fmt.Sprintf("%d outside %d..%d on %s", s.MTU, p.MinMTU, p.MaxMTU, p.Kind)}
	}
	if has6 && s.MTU < 1280 {
		return &SpecError{Code: "mtu", Detail: "IPv6 needs an MTU of at least 1280"}
	}
	for _, d := range s.DNS {
		if !d.IsValid() || d.Zone() != "" || d.IsUnspecified() || d.IsMulticast() {
			return &SpecError{Code: "dns", Detail: "invalid resolver address"}
		}
		d = d.Unmap()
		if (d.Is4() && !has4) || (d.Is6() && !has6) {
			return &SpecError{Code: "dns", Detail: "resolver family has no tunnel address"}
		}
	}
	if len(s.Routes) == 0 {
		return &SpecError{Code: "no_scope", Detail: "no route: the tunnel would carry nothing"}
	}
	for _, r := range s.Routes {
		if !r.IsValid() || r != r.Masked() || r.Addr().Zone() != "" {
			return &SpecError{Code: "route", Detail: "routes must be network prefixes"}
		}
		if (r.Addr().Is4() && !has4) || (r.Addr().Is6() && !has6) {
			return &SpecError{Code: "route", Detail: "route family has no tunnel address"}
		}
	}
	if len(s.Apps) > 0 {
		if !p.PerAppScope {
			return &SpecError{Code: "per_app_unsupported", Detail: string(p.Kind) + " cannot limit the tunnel to chosen apps"}
		}
		seen := make(map[string]bool, len(s.Apps))
		for _, app := range s.Apps {
			if app == "" || strings.ContainsAny(app, " \t\r\n/\\") || seen[app] {
				return &SpecError{Code: "apps", Detail: "invalid or repeated app identifier"}
			}
			seen[app] = true
		}
	}
	return nil
}

// checkAddress accepts a host address on a private (RFC 1918 / RFC 6598) or unique local (RFC 4193)
// network, so the tunnel can never claim a real destination.
func checkAddress(a netip.Prefix) error {
	ip := a.Addr()
	if !a.IsValid() || ip.Zone() != "" || ip.Is4In6() {
		return &SpecError{Code: "address", Detail: "invalid prefix"}
	}
	bits := a.Bits()
	if ip.Is4() {
		if bits < 8 || bits > 32 {
			return &SpecError{Code: "address", Detail: "IPv4 prefix length outside 8..32"}
		}
		if !ip.IsPrivate() && !sharedAddressSpace.Contains(ip) {
			return &SpecError{Code: "address", Detail: "not a private IPv4 address"}
		}
		if bits <= 30 && (ip == a.Masked().Addr() || ip == broadcast4(a)) {
			return &SpecError{Code: "address", Detail: "network or broadcast address"}
		}
		return nil
	}
	if bits < 64 || bits > 128 {
		return &SpecError{Code: "address", Detail: "IPv6 prefix length outside 64..128"}
	}
	if !ip.IsPrivate() {
		return &SpecError{Code: "address", Detail: "not a unique local IPv6 address"}
	}
	if bits < 128 && ip == a.Masked().Addr() {
		return &SpecError{Code: "address", Detail: "subnet-router anycast address"}
	}
	return nil
}

func broadcast4(p netip.Prefix) netip.Addr {
	b := p.Masked().Addr().As4()
	v := uint32(b[0])<<24 | uint32(b[1])<<16 | uint32(b[2])<<8 | uint32(b[3])
	v |= uint32(1)<<uint(32-p.Bits()) - 1
	return netip.AddrFrom4([4]byte{byte(v >> 24), byte(v >> 16), byte(v >> 8), byte(v)})
}
