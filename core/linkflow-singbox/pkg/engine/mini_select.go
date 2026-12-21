package engine

import (
	"encoding/json"
	"net/netip"
	"slices"
	"strings"
)

// A mini-box document has no sing-box outbounds. Legacy bridges cannot
// accidentally start it as a sing-box profile.
type miniSpec struct {
	// "trojan" (Password) or "vless" (VLESS: REALITY over TCP, optional Vision). Empty means Trojan.
	Protocol             string
	Endpoint             netip.AddrPort
	ServerName, Password string
	VLESS                miniVLESSOptions
	DNS, LocalDNS        netip.AddrPort
	MTU                  int
	BypassPrivate, IPv6  bool
	// The checked smart-routing plan (parseMiniRouting) of an overseas_proxy or designated_only document;
	// nil for global_proxy.
	Routing *miniRouting
	// The other exits the plan's rules name (services assigned to another node), in the plan's order.
	Exits []miniExit
}

// miniExit is another node of a smart-routing document, under the tag the plan's rules use. Same protocols,
// fields and checks as the primary node.
type miniExit struct {
	Tag                  string
	Protocol             string
	Endpoint             netip.AddrPort
	ServerName, Password string
	VLESS                miniVLESSOptions
}

// At most this many other exits in one document.
const maxMiniExits = 8

type miniExitRequest struct {
	Tag         string `json:"tag"`
	Protocol    string `json:"protocol"`
	Server      string `json:"server"`
	Port        uint16 `json:"server_port"`
	Name        string `json:"server_name"`
	Password    string `json:"password"`
	UUID        string `json:"uuid"`
	Flow        string `json:"flow"`
	PublicKey   string `json:"reality_public_key"`
	ShortID     string `json:"reality_short_id"`
	Fingerprint string `json:"utls_fingerprint"`
}

type miniRequest struct {
	Engine        string `json:"linkflow_core"`
	Protocol      string `json:"protocol"`
	Policy        string `json:"policy"`
	Server        string `json:"server"`
	Port          uint16 `json:"server_port"`
	Name          string `json:"server_name"`
	Password      string `json:"password"`
	UUID          string `json:"uuid"`
	Flow          string `json:"flow"`
	PublicKey     string `json:"reality_public_key"`
	ShortID       string `json:"reality_short_id"`
	Fingerprint   string `json:"utls_fingerprint"`
	DNS           string `json:"dns_ip"`
	LocalDNS      string `json:"local_dns_ip"`
	BypassPrivate bool   `json:"bypass_private"`
	// The smart-routing plan MiniBoxRoutingCompiler.ets wrote for the two smart policies.
	Routing json.RawMessage `json:"routing"`
	// The other exits that plan names (ProfileConfigManager.planMiniBoxRun); none without a plan.
	Outbounds []miniExitRequest `json:"outbounds"`
	Inbounds  []struct {
		Type    string   `json:"type"`
		MTU     int      `json:"mtu"`
		Address []string `json:"address"`
	} `json:"inbounds"`
}

func miniAddr(s string, port uint16) netip.AddrPort {
	ip, err := netip.ParseAddr(s)
	if err != nil || ip.Zone() != "" || !ip.IsGlobalUnicast() || port == 0 {
		return netip.AddrPort{}
	}
	return netip.AddrPortFrom(ip.Unmap(), port)
}

func parseMini(text string) (miniSpec, bool) {
	var r miniRequest
	d := json.NewDecoder(strings.NewReader(text))
	d.DisallowUnknownFields()
	if !json.Valid([]byte(text)) || d.Decode(&r) != nil || r.Engine != "mini-box" || !miniPolicyFits(r) || !miniCredentialsFit(r) || r.Name == "" || strings.ContainsAny(r.Name, " /@?#\r\n\t\x00") || len(r.Inbounds) != 1 {
		return miniSpec{}, false
	}
	tun := r.Inbounds[0]
	if tun.Type != "tun" || tun.MTU < 1280 || tun.MTU > 1500 || len(tun.Address) < 1 || len(tun.Address) > 2 {
		return miniSpec{}, false
	}
	for idx, s := range tun.Address {
		p, err := netip.ParsePrefix(s)
		if err != nil || p.Addr().Is4In6() || p.Addr().Is6() != (idx == 1) {
			return miniSpec{}, false
		}
	}
	spec := miniSpec{Protocol: r.Protocol, Endpoint: miniAddr(r.Server, r.Port), ServerName: r.Name, Password: r.Password, DNS: miniAddr(r.DNS, 853),
		LocalDNS: miniAddr(r.LocalDNS, 53), MTU: tun.MTU, BypassPrivate: r.BypassPrivate, IPv6: len(tun.Address) == 2}
	if r.Protocol == "vless" {
		spec.VLESS = miniVLESSOptions{Endpoint: spec.Endpoint, UUID: r.UUID, Flow: r.Flow, ServerName: r.Name,
			PublicKey: r.PublicKey, ShortID: r.ShortID, Fingerprint: r.Fingerprint}
		if checkMiniVLESS(spec.VLESS) != nil {
			return miniSpec{}, false
		}
	}
	if len(r.Routing) != 0 {
		// The rule-set files are read now, from the fixed-version paths the plan names (8 MiB each).
		plan, err := parseMiniRouting(r.Routing, readMiniRuleFile)
		if err != nil || plan.Policy != r.Policy {
			return miniSpec{}, false
		}
		spec.Routing = &plan
	}
	if len(r.Outbounds) != 0 || (spec.Routing != nil && len(spec.Routing.Exits) != 0) {
		if spec.Routing == nil {
			return miniSpec{}, false // other exits only for a plan that names them
		}
		exits, ok := parseMiniExits(r.Outbounds, spec.Routing.Exits)
		if !ok {
			return miniSpec{}, false
		}
		spec.Exits = exits
	}
	return spec, spec.Endpoint.IsValid() && spec.DNS.IsValid() && spec.LocalDNS.IsValid()
}

// parseMiniExits checks the document's other exits against the tags the plan's rules name: each named tag
// exactly once, nothing the rules do not use, each node checked like the primary one. Anything else refuses
// the document; no exit is dropped, guessed or replaced by the primary node.
func parseMiniExits(list []miniExitRequest, named []string) ([]miniExit, bool) {
	if len(list) != len(named) || len(list) > maxMiniExits {
		return nil, false
	}
	exits := make([]miniExit, 0, len(list))
	seen := make(map[string]bool, len(list))
	for _, e := range list {
		if !miniExitTag(e.Tag) || seen[e.Tag] || !slices.Contains(named, e.Tag) {
			return nil, false
		}
		seen[e.Tag] = true
		credentials := miniRequest{Protocol: e.Protocol, Password: e.Password, UUID: e.UUID, Flow: e.Flow,
			PublicKey: e.PublicKey, ShortID: e.ShortID, Fingerprint: e.Fingerprint}
		if !miniCredentialsFit(credentials) || e.Name == "" || strings.ContainsAny(e.Name, " /@?#\r\n\t\x00") {
			return nil, false
		}
		x := miniExit{Tag: e.Tag, Protocol: e.Protocol, Endpoint: miniAddr(e.Server, e.Port), ServerName: e.Name, Password: e.Password}
		// Named secondary exits must be public. miniAddr also serves local DNS,
		// where private addresses can be intentional.
		if !x.Endpoint.IsValid() || x.Endpoint.Addr().IsPrivate() {
			return nil, false
		}
		if e.Protocol == "vless" {
			x.VLESS = miniVLESSOptions{Endpoint: x.Endpoint, UUID: e.UUID, Flow: e.Flow, ServerName: e.Name,
				PublicKey: e.PublicKey, ShortID: e.ShortID, Fingerprint: e.Fingerprint}
			if checkMiniVLESS(x.VLESS) != nil {
				return nil, false
			}
		}
		exits = append(exits, x)
	}
	return exits, true
}

// miniPolicyFits: global_proxy runs without a plan; overseas_proxy and designated_only only with theirs.
func miniPolicyFits(r miniRequest) bool {
	switch r.Policy {
	case "global_proxy":
		return len(r.Routing) == 0
	case "overseas_proxy", "designated_only":
		return len(r.Routing) != 0
	}
	return false
}

// miniCredentialsFit keeps each protocol to its own credentials: a Trojan password, or a VLESS UUID with its
// REALITY keys (checked by checkMiniVLESS). A document mixing them, or naming another protocol, is refused.
func miniCredentialsFit(r miniRequest) bool {
	vless := r.UUID != "" || r.Flow != "" || r.PublicKey != "" || r.ShortID != "" || r.Fingerprint != ""
	switch r.Protocol {
	case "trojan":
		return r.Password != "" && strings.TrimSpace(r.Password) == r.Password && !vless
	case "vless":
		return r.Password == ""
	}
	return false
}

func selectedConfig(text string) (ConfigValidationReport, *miniSpec) {
	var h struct {
		Core json.RawMessage `json:"linkflow_core"`
	}
	if json.Unmarshal([]byte(text), &h) != nil || h.Core == nil {
		return ValidateSingBoxConfig(text), nil
	}
	spec, ok := parseMini(text)
	if !ok || !miniLinked {
		return ConfigValidationReport{Errors: []string{"unsupported mini-box configuration"}}, nil
	}
	return ConfigValidationReport{Valid: true}, &spec
}
