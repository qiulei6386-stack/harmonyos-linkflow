package engine

import (
	"encoding/base64"
	"net"
	"net/netip"
	"slices"
	"strconv"
	"strings"
)

// What a node needs beyond plain Trojan and VLESS REALITY: a server given by name, Shadowsocks, VMess, Hysteria2, TUIC
// and AnyTLS, for Trojan, VMess and VLESS a browser's TLS client hello, an ALPN list or a WebSocket, and for VLESS gRPC. Checks only; the
// protocols are sing-box's own clients (the mini_*_singbox.go files). Must match ProfileConfigManager.miniBoxNodeCompatible. A node outside these limits stays with sing-box.

// miniServer is a node's server: a literal address, or a name that nodedial resolves for each network.
type miniServer struct {
	Host     string         // set only for a name
	Endpoint netip.AddrPort // the literal address; for a name, only its port is set
}

func (s miniServer) String() string {
	if s.Host != "" {
		return net.JoinHostPort(s.Host, strconv.Itoa(int(s.Endpoint.Port())))
	}
	return s.Endpoint.String()
}

func parseMiniServer(server string, port uint16) (miniServer, bool) {
	if port == 0 {
		return miniServer{}, false
	}
	if miniNodeName(server) {
		return miniServer{Host: strings.ToLower(server), Endpoint: netip.AddrPortFrom(netip.Addr{}, port)}, true
	}
	e := miniAddr(server, port)
	return miniServer{Endpoint: e}, e.IsValid()
}

// miniNodeName: a DNS name of at least two labels that cannot be mistaken for an address.
func miniNodeName(s string) bool {
	last := strings.LastIndexByte(s, '.')
	return last > 0 && miniVLESSServerName(s) && strings.Trim(s[last+1:], "0123456789") != ""
}

func (s miniServer) valid() bool {
	if s.Host != "" {
		return miniNodeName(s.Host) && s.Endpoint.Port() != 0 && !s.Endpoint.Addr().IsValid()
	}
	ip := s.Endpoint.Addr()
	return s.Endpoint.IsValid() && s.Endpoint.Port() != 0 && ip.Zone() == "" && !ip.Is4In6() && ip.IsGlobalUnicast()
}

// The authenticated ciphers. Stream ciphers and "none" carry no integrity and stay with sing-box.
var miniShadowsocksMethods = []string{
	"aes-128-gcm", "aes-192-gcm", "aes-256-gcm", "chacha20-ietf-poly1305", "xchacha20-ietf-poly1305",
	"2022-blake3-aes-128-gcm", "2022-blake3-aes-256-gcm", "2022-blake3-chacha20-poly1305",
}

type miniShadowsocksOptions struct {
	Server           miniServer
	Method, Password string
}

func (o miniShadowsocksOptions) valid() bool {
	if !o.Server.valid() || !slices.Contains(miniShadowsocksMethods, o.Method) ||
		o.Password == "" || strings.TrimSpace(o.Password) != o.Password {
		return false
	}
	if !strings.HasPrefix(o.Method, "2022-") {
		return true
	}
	// Shadowsocks 2022 takes keys, not passwords: one per relay, the user's last.
	size := 32
	if o.Method == "2022-blake3-aes-128-gcm" {
		size = 16
	}
	keys := strings.Split(o.Password, ":")
	if len(keys) > 8 || len(keys) > 1 && o.Method == "2022-blake3-chacha20-poly1305" {
		return false
	}
	for _, key := range keys {
		if raw, err := base64.StdEncoding.DecodeString(key); err != nil || len(raw) != size {
			return false
		}
	}
	return true
}

type miniVMessOptions struct {
	Server     miniServer
	UUID       string
	Security   string // auto, aes-128-gcm, chacha20-poly1305; none and zero only inside TLS
	TLS        bool
	ServerName string // set exactly when TLS is
	// Only inside TLS, as for AnyTLS.
	ALPN, Fingerprint string
	WS                miniWebsocket
}

func (o miniVMessOptions) valid() bool {
	if !o.Server.valid() || !miniVLESSUUID(o.UUID) || o.TLS != (o.ServerName != "") || o.TLS && !miniVLESSServerName(o.ServerName) {
		return false
	}
	if !o.TLS && (o.ALPN != "" || o.Fingerprint != "") || !miniTLSFits(o.ALPN, o.Fingerprint, o.WS, miniGRPC{}) {
		return false
	}
	switch o.Security {
	case "auto", "aes-128-gcm", "chacha20-poly1305":
		return true
	case "none", "zero":
		return o.TLS // without TLS the traffic would cross the network in the clear
	}
	return false
}

type miniHysteria2Options struct {
	Server       miniServer
	ServerName   string
	Password     string
	ObfsPassword string // Salamander obfuscation, when set
	UpMbps       int    // the node's stated bandwidth; 0 when it states none
	DownMbps     int
}

const miniMaxMbps = 100_000

func (o miniHysteria2Options) valid() bool {
	return o.Server.valid() && miniVLESSServerName(o.ServerName) &&
		o.Password != "" && strings.TrimSpace(o.Password) == o.Password && strings.TrimSpace(o.ObfsPassword) == o.ObfsPassword &&
		o.UpMbps >= 0 && o.UpMbps <= miniMaxMbps && o.DownMbps >= 0 && o.DownMbps <= miniMaxMbps
}

type miniTUICOptions struct {
	Server     miniServer
	ServerName string
	UUID       string
	Password   string // may be empty, like any other password a server was given
	ALPN       string // one to four protocol names, separated by commas
	Congestion string
	UDPRelay   string // native: datagrams; quic: a stream for each
}

func (o miniTUICOptions) valid() bool {
	return o.Server.valid() && miniVLESSServerName(o.ServerName) && miniVLESSUUID(o.UUID) &&
		strings.TrimSpace(o.Password) == o.Password && miniALPN(o.ALPN) &&
		(o.Congestion == "bbr" || o.Congestion == "cubic" || o.Congestion == "new_reno") &&
		(o.UDPRelay == "native" || o.UDPRelay == "quic")
}

func miniALPN(s string) bool {
	names := strings.Split(s, ",")
	for _, name := range names {
		if !miniLetters(name, 32, "./_-") {
			return false
		}
	}
	return len(names) <= 4
}

// miniLetters: one to most ASCII letters, digits or others.
func miniLetters(s string, most int, others string) bool {
	return len(s) > 0 && len(s) <= most && strings.Trim(s, "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789"+others) == ""
}

// miniTLSFits checks what AnyTLS, Trojan, VMess and VLESS may ask of TLS and of what runs inside it. A WebSocket needs
// http/1.1 and gRPC h2, which is then offered alone: a document that also lists protocols contradicts itself.
func miniTLSFits(alpn, fingerprint string, ws miniWebsocket, grpc miniGRPC) bool {
	return (alpn == "" || miniALPN(alpn) && ws.Path == "" && !grpc.On) &&
		(fingerprint == "" || slices.Contains(miniVLESSFingerprints, fingerprint)) && ws.valid()
}

// miniGRPC carries a VLESS stream inside a gRPC call.
type miniGRPC struct {
	On      bool   `json:"grpc"`
	Service string `json:"grpc_service_name"` // may be empty, as sing-box and Xray take it
}

// valid: a name that needs no escaping. Servers disagree on how the others are written in the path.
func (o miniGRPC) valid() bool {
	return o.Service == "" || o.On && miniLetters(o.Service, 255, "._-")
}

// miniWebsocket carries a Trojan, VMess or VLESS stream inside a WebSocket. An empty Path means none.
type miniWebsocket struct {
	Path        string `json:"ws_path"`
	Host        string `json:"ws_host"`              // the HTTP Host, when it is not the server itself
	EarlyData   int    `json:"ws_early_data"`        // how many first bytes the server takes in a header of the request
	EarlyHeader string `json:"ws_early_data_header"` // that header; set exactly when EarlyData is
}

func (o miniWebsocket) valid() bool {
	if o.Path == "" {
		return o == (miniWebsocket{})
	}
	return miniWebsocketPath(o.Path) && (o.Host == "" || miniLetters(o.Host, 255, "._:-")) &&
		o.EarlyData >= 0 && o.EarlyData <= 65535 && (o.EarlyData != 0) == (o.EarlyHeader != "") &&
		(o.EarlyHeader == "" || miniLetters(o.EarlyHeader, 64, "-"))
}

// miniWebsocketPath: printable ASCII from the first slash on, with whole escapes.
func miniWebsocketPath(s string) bool {
	if len(s) > 1024 || s[0] != '/' {
		return false
	}
	for i := 0; i < len(s); i++ {
		if s[i] <= ' ' || s[i] > '~' {
			return false
		}
		if s[i] == '%' && (i+2 >= len(s) || strings.Trim(s[i+1:i+3], "0123456789abcdefABCDEF") != "") {
			return false
		}
	}
	return true
}

// miniTrojanOptions is a Trojan node that asks for more than mini-box's own client (package trojan) speaks. A plain
// Trojan node has none of it and keeps that client.
type miniTrojanOptions struct {
	Server      miniServer
	ServerName  string
	Password    string
	ALPN        string
	Fingerprint string
	WS          miniWebsocket
}

func (o miniTrojanOptions) valid() bool {
	return o.Server.valid() && miniVLESSServerName(o.ServerName) && o.Password != "" && strings.TrimSpace(o.Password) == o.Password &&
		miniTLSFits(o.ALPN, o.Fingerprint, o.WS, miniGRPC{})
}

type miniAnyTLSOptions struct {
	Server      miniServer
	ServerName  string
	Password    string
	ALPN        string // none, or one to four protocol names, separated by commas
	Fingerprint string // a browser's TLS client hello (uTLS), or empty for Go's own
}

func (o miniAnyTLSOptions) valid() bool {
	return o.Server.valid() && miniVLESSServerName(o.ServerName) && o.Password != "" && strings.TrimSpace(o.Password) == o.Password &&
		miniTLSFits(o.ALPN, o.Fingerprint, miniWebsocket{}, miniGRPC{})
}
