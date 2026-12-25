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
	// "trojan" (Password), "vless" (VLESS: REALITY or plain TLS, optional Vision, gRPC or WebSocket), "shadowsocks", "vmess",
	// "hysteria2", "tuic" or "anytls". Empty means Trojan.
	Protocol             string
	Host                 string // the server's name, when it has one; Endpoint then holds only the port
	Endpoint             netip.AddrPort
	ServerName, Password string
	VLESS                miniVLESSOptions
	Shadowsocks          miniShadowsocksOptions
	VMess                miniVMessOptions
	Hysteria2            miniHysteria2Options
	TUIC                 miniTUICOptions
	AnyTLS               miniAnyTLSOptions
	Trojan               miniTrojanOptions // set only when the node asks for more than a plain Trojan has
	DNS, LocalDNS        netip.AddrPort
	MTU                  int
	BypassPrivate, IPv6  bool
	// The checked smart-routing plan (parseMiniRouting) of an overseas_proxy or designated_only document;
	// nil for global_proxy.
	Routing *miniRouting
	// The other exits the plan's rules name (services assigned to another node), in the plan's order.
	Exits []miniExit
	// What the primary node is called where it has Backups: the nodes that may take its place, in the user's order.
	Tag     string
	Backups []miniExit
}

func (s miniSpec) primary() miniExit {
	return miniExit{Protocol: s.Protocol, Host: s.Host, Endpoint: s.Endpoint, ServerName: s.ServerName,
		Password: s.Password, VLESS: s.VLESS, Shadowsocks: s.Shadowsocks, VMess: s.VMess, Hysteria2: s.Hysteria2, TUIC: s.TUIC, AnyTLS: s.AnyTLS, Trojan: s.Trojan}
}

// miniExit is another node of a smart-routing document, under the tag the plan's rules use. Same protocols,
// fields and checks as the primary node.
type miniExit struct {
	Tag                  string
	Protocol             string
	Host                 string
	Endpoint             netip.AddrPort
	ServerName, Password string
	VLESS                miniVLESSOptions
	Shadowsocks          miniShadowsocksOptions
	VMess                miniVMessOptions
	Hysteria2            miniHysteria2Options
	TUIC                 miniTUICOptions
	AnyTLS               miniAnyTLSOptions
	Trojan               miniTrojanOptions
}

// At most this many other exits in one document.
const maxMiniExits = 8

// miniNodeRequest is one node as the App writes it. Each protocol has its own fields; a document that sets
// another protocol's field is refused (miniNode).
type miniNodeRequest struct {
	Protocol      string `json:"protocol"`
	Server        string `json:"server"`
	Port          uint16 `json:"server_port"`
	Name          string `json:"server_name"`
	Password      string `json:"password"`
	UUID          string `json:"uuid"`
	Flow          string `json:"flow"`
	PublicKey     string `json:"reality_public_key"`
	ShortID       string `json:"reality_short_id"`
	Fingerprint   string `json:"utls_fingerprint"`
	Method        string `json:"method"`             // shadowsocks
	Security      string `json:"security"`           // vmess
	TLS           bool   `json:"tls"`                // vmess; vless: plain TLS, not REALITY; the others are always or never inside TLS
	Obfs          string `json:"obfs_password"`      // hysteria2
	Up            int    `json:"up_mbps"`            // hysteria2
	Down          int    `json:"down_mbps"`          // hysteria2
	ALPN          string `json:"alpn"`               // tuic, anytls, trojan, vmess, vless
	Congestion    string `json:"congestion_control"` // tuic
	UDPRelay      string `json:"udp_relay_mode"`     // tuic
	miniWebsocket        // trojan, vmess, vless
	miniGRPC             // vless
}

type miniExitRequest struct {
	Tag string `json:"tag"`
	miniNodeRequest
}

type miniRequest struct {
	Engine string `json:"linkflow_core"`
	Policy string `json:"policy"`
	miniNodeRequest
	DNS           string `json:"dns_ip"`
	LocalDNS      string `json:"local_dns_ip"`
	BypassPrivate bool   `json:"bypass_private"`
	// The smart-routing plan MiniBoxRoutingCompiler.ets wrote for the two smart policies.
	Routing json.RawMessage `json:"routing"`
	// The other exits that plan names (ProfileConfigManager.planMiniBoxRun); none without a plan.
	Outbounds []miniExitRequest `json:"outbounds"`
	// The nodes the user named to take the primary one's place when it fails, and its own name beside them.
	Tag      string            `json:"tag"`
	Backups  []miniExitRequest `json:"backups"`
	Inbounds []struct {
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
	if !json.Valid([]byte(text)) || d.Decode(&r) != nil || r.Engine != "mini-box" || !miniPolicyFits(r) || len(r.Inbounds) != 1 {
		return miniSpec{}, false
	}
	node, ok := miniNode(r.miniNodeRequest)
	if !ok {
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
	spec := miniSpec{Protocol: node.Protocol, Host: node.Host, Endpoint: node.Endpoint, ServerName: node.ServerName, Password: node.Password,
		VLESS: node.VLESS, Shadowsocks: node.Shadowsocks, VMess: node.VMess, Hysteria2: node.Hysteria2, TUIC: node.TUIC, AnyTLS: node.AnyTLS, Trojan: node.Trojan,
		DNS:      miniAddr(r.DNS, 853),
		LocalDNS: miniAddr(r.LocalDNS, 53), MTU: tun.MTU, BypassPrivate: r.BypassPrivate, IPv6: len(tun.Address) == 2}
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
	if spec.Tag, spec.Backups, ok = parseMiniBackups(r); !ok {
		return miniSpec{}, false
	}
	return spec, spec.DNS.IsValid() && spec.LocalDNS.IsValid()
}

// parseMiniBackups checks the backups like other exits. Every node has a name of its own then, the primary one included.
func parseMiniBackups(r miniRequest) (tag string, backups []miniExit, ok bool) {
	if len(r.Backups) == 0 {
		return "", nil, r.Tag == ""
	}
	seen := map[string]bool{r.Tag: true}
	if len(r.Backups) >= maxFailoverNodes || !nodeTag(r.Tag) {
		return "", nil, false
	}
	for _, b := range r.Backups {
		x, ok := miniNode(b.miniNodeRequest)
		if !ok || x.Endpoint.Addr().IsPrivate() || !nodeTag(b.Tag) || seen[b.Tag] {
			return "", nil, false
		}
		seen[b.Tag], x.Tag = true, b.Tag
		backups = append(backups, x)
	}
	return r.Tag, backups, true
}

// nodeTag: the App makes these from its own names for the nodes, and never from a server's.
func nodeTag(tag string) bool {
	return tag != "" && len(tag) <= 64 && strings.Trim(tag, "abcdefghijklmnopqrstuvwxyz0123456789_-") == ""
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
		x, ok := miniNode(e.miniNodeRequest)
		// Named secondary exits must be public. miniAddr also serves local DNS,
		// where private addresses can be intentional. A name resolves to public addresses only (nodedial).
		if !ok || x.Endpoint.Addr().IsPrivate() {
			return nil, false
		}
		x.Tag = e.Tag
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

// miniNode checks one node of a document, the primary or another exit, and keeps each protocol to its own
// fields: anything a protocol does not use, or a protocol mini-box does not run, refuses the document.
func miniNode(q miniNodeRequest) (miniExit, bool) {
	server, ok := parseMiniServer(q.Server, q.Port)
	if !ok {
		return miniExit{}, false
	}
	x := miniExit{Protocol: q.Protocol, Host: server.Host, Endpoint: server.Endpoint, ServerName: q.Name}
	named := q.Name != "" && !strings.ContainsAny(q.Name, " /@?#\r\n\t\x00")
	used := miniNodeRequest{Protocol: q.Protocol, Server: q.Server, Port: q.Port, Name: q.Name}
	switch q.Protocol {
	case "trojan":
		used.Password, used.ALPN, used.Fingerprint, used.miniWebsocket = q.Password, q.ALPN, q.Fingerprint, q.miniWebsocket
		x.Password = q.Password
		ok = named && q.Password != "" && strings.TrimSpace(q.Password) == q.Password
		if q.ALPN != "" || q.Fingerprint != "" || q.miniWebsocket != (miniWebsocket{}) {
			x.Trojan = miniTrojanOptions{Server: server, ServerName: q.Name, Password: q.Password, ALPN: q.ALPN, Fingerprint: q.Fingerprint, WS: q.miniWebsocket}
			ok = ok && x.Trojan.valid()
		}
	case "vless":
		used.UUID, used.Flow, used.PublicKey, used.ShortID, used.Fingerprint = q.UUID, q.Flow, q.PublicKey, q.ShortID, q.Fingerprint
		used.TLS, used.ALPN, used.miniWebsocket, used.miniGRPC = q.TLS, q.ALPN, q.miniWebsocket, q.miniGRPC
		x.VLESS = miniVLESSOptions{Host: server.Host, Endpoint: server.Endpoint, UUID: q.UUID, Flow: q.Flow, ServerName: q.Name, TLS: q.TLS,
			PublicKey: q.PublicKey, ShortID: q.ShortID, Fingerprint: q.Fingerprint, ALPN: q.ALPN, WS: q.miniWebsocket, GRPC: q.miniGRPC}
		ok = named && checkMiniVLESS(x.VLESS) == nil
	case "shadowsocks":
		used.Method, used.Password = q.Method, q.Password
		x.Shadowsocks = miniShadowsocksOptions{Server: server, Method: q.Method, Password: q.Password}
		ok = q.Name == "" && x.Shadowsocks.valid()
	case "vmess":
		used.UUID, used.Security, used.TLS = q.UUID, q.Security, q.TLS
		used.ALPN, used.Fingerprint, used.miniWebsocket = q.ALPN, q.Fingerprint, q.miniWebsocket
		x.VMess = miniVMessOptions{Server: server, UUID: q.UUID, Security: q.Security, TLS: q.TLS, ServerName: q.Name,
			ALPN: q.ALPN, Fingerprint: q.Fingerprint, WS: q.miniWebsocket}
		ok = x.VMess.valid()
	case "hysteria2":
		used.Password, used.Obfs, used.Up, used.Down = q.Password, q.Obfs, q.Up, q.Down
		x.Hysteria2 = miniHysteria2Options{Server: server, ServerName: q.Name, Password: q.Password, ObfsPassword: q.Obfs,
			UpMbps: q.Up, DownMbps: q.Down}
		ok = x.Hysteria2.valid()
	case "tuic":
		used.UUID, used.Password, used.ALPN, used.Congestion, used.UDPRelay = q.UUID, q.Password, q.ALPN, q.Congestion, q.UDPRelay
		x.TUIC = miniTUICOptions{Server: server, ServerName: q.Name, UUID: q.UUID, Password: q.Password, ALPN: q.ALPN,
			Congestion: q.Congestion, UDPRelay: q.UDPRelay}
		ok = x.TUIC.valid()
	case "anytls":
		used.Password, used.ALPN, used.Fingerprint = q.Password, q.ALPN, q.Fingerprint
		x.AnyTLS = miniAnyTLSOptions{Server: server, ServerName: q.Name, Password: q.Password, ALPN: q.ALPN, Fingerprint: q.Fingerprint}
		ok = x.AnyTLS.valid()
	default:
		ok = false
	}
	return x, ok && used == q
}

// usesQUIC reports whether any node of the document runs over QUIC.
func (s *miniSpec) usesQUIC() bool {
	quic := func(protocol string) bool { return protocol == "hysteria2" || protocol == "tuic" }
	return s.anyNode(func(x miniExit) bool { return quic(x.Protocol) })
}

// wantsBrowserTLS reports whether any AnyTLS, Trojan, VMess or VLESS node of the document names a browser's TLS
// fingerprint, as every REALITY node does.
func (s *miniSpec) wantsBrowserTLS() bool {
	return s.anyNode(func(x miniExit) bool {
		return x.AnyTLS.Fingerprint != "" || x.Trojan.Fingerprint != "" || x.VMess.Fingerprint != "" || x.VLESS.Fingerprint != ""
	})
}

func (s *miniSpec) wantsVision() bool {
	return s.anyNode(func(x miniExit) bool { return x.VLESS.Flow == miniVisionFlow })
}

func (s *miniSpec) anyNode(is func(miniExit) bool) bool {
	return is(s.primary()) || slices.ContainsFunc(s.Exits, is) || slices.ContainsFunc(s.Backups, is)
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
