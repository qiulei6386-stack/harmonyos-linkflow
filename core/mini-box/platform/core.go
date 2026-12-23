package platform

import (
	"errors"
	"fmt"
	"slices"
	"strings"
)

// Core is a tunnel engine the user picks by hand. Nothing in this package picks, swaps or falls back to
// the other core: a configuration the chosen core cannot run is refused, with the reasons.
type Core string

const (
	SingBox Core = "sing-box"
	MiniBox Core = "mini-box"
)

// Needs is what one configuration asks of a core. The dual-core entry fills it from the profile; names
// are compared in lower case.
type Needs struct {
	Protocol  string   // "trojan", "socks5", "vless", "vmess", "shadowsocks", "hysteria2", ...
	Transport string   // "" or "tcp" for a plain stream; "ws", "grpc", "h2", "httpupgrade", "xhttp", ...
	Flow      string   // a protocol flow such as "xtls-rprx-vision"; "" for none
	UDP       bool     // UDP is relayed through the proxy
	Reality   bool     // REALITY instead of ordinary TLS
	UTLS      bool     // a client TLS fingerprint other than Go's own
	Groups    bool     // selector / url-test / fallback groups inside the core
	RuleKinds []string // "domain", "suffix", "cidr", "network", "port", "keyword", "regex", "rule_set", ...
	// Exits: rules send some destinations through other nodes than the primary one (services assigned to
	// another node), in the same session.
	Exits bool
}

// CoreSupport is what one core build runs.
type CoreSupport struct {
	Core       Core
	Protocols  []string
	UDP        []string // protocols whose UDP relay works
	Transports []string // "tcp" stands for a plain stream
	Flows      []string
	RuleKinds  []string
	Reality    bool
	UTLS       bool
	Groups     bool
	// Exits: named proxy exits besides the primary one (policy.Rule.Outbound with Outbounds.Extra).
	Exits bool
}

var (
	ErrUnknownCore     = errors.New("platform: unknown core")
	ErrCoreUnsupported = errors.New("platform: the chosen core cannot run this configuration")
)

// UnsupportedError lists everything the chosen core lacks for a configuration. It names no
// replacement: switching cores is the user's call.
type UnsupportedError struct {
	Core    Core
	Missing []string
}

func (e *UnsupportedError) Error() string {
	return fmt.Sprintf("platform: %s cannot run this configuration (missing %s)", e.Core, strings.Join(e.Missing, ", "))
}

// Unwrap makes errors.Is(err, ErrCoreUnsupported) hold.
func (e *UnsupportedError) Unwrap() error { return ErrCoreUnsupported }

// MiniBoxSupport is what the mini-box engine in this module runs today: Trojan over TLS (TCP and UDP)
// and SOCKS5 CONNECT, plain streams, the rule kinds of package policy, and rules that name other exits
// (each exit is one of these adapters, given to the engine under its tag). Anything else is refused
// rather than approximated. Extend it only together with the code that runs the feature. VLESS over
// REALITY or TLS (RAW, Vision, WebSocket, gRPC, XUDP) is a host adapter linked from sing-box's libraries (HarmonyOS
// host, pkg/engine), not part of this module: a host offering it describes its own build.
func MiniBoxSupport() CoreSupport {
	return CoreSupport{
		Core:       MiniBox,
		Protocols:  []string{"trojan", "socks5"},
		UDP:        []string{"trojan"},
		Transports: []string{"tcp"},
		RuleKinds:  []string{"domain", "suffix", "cidr", "network", "port"},
		Exits:      true,
	}
}

// Admit checks a configuration against the core the user chose. support describes that core's build:
// MiniBoxSupport for mini-box; the host's sing-box build supplies its own. The result is nil or an
// *UnsupportedError; the caller shows the reasons and leaves the core as the user set it.
func Admit(choice Core, support CoreSupport, needs Needs) error {
	if choice != SingBox && choice != MiniBox {
		return fmt.Errorf("%w: %q", ErrUnknownCore, string(choice))
	}
	if support.Core != choice {
		return fmt.Errorf("%w: the support table of %q cannot vouch for %q", ErrUnknownCore, string(support.Core), string(choice))
	}
	var missing []string
	add := func(m string) {
		if !slices.Contains(missing, m) {
			missing = append(missing, m)
		}
	}
	protocol := normal(needs.Protocol)
	switch {
	case !slices.Contains(support.Protocols, protocol):
		add(fmt.Sprintf("protocol %q", protocol))
	case needs.UDP && !slices.Contains(support.UDP, protocol):
		add("udp over " + protocol)
	}
	transport := normal(needs.Transport)
	if transport == "" {
		transport = "tcp"
	}
	if !slices.Contains(support.Transports, transport) {
		add("transport " + transport)
	}
	if flow := normal(needs.Flow); flow != "" && !slices.Contains(support.Flows, flow) {
		add("flow " + flow)
	}
	if needs.Reality && !support.Reality {
		add("reality")
	}
	if needs.UTLS && !support.UTLS {
		add("utls")
	}
	if needs.Groups && !support.Groups {
		add("proxy groups")
	}
	if needs.Exits && !support.Exits {
		add("several exits")
	}
	for _, k := range needs.RuleKinds {
		if k = normal(k); !slices.Contains(support.RuleKinds, k) {
			add("rule " + k)
		}
	}
	if len(missing) > 0 {
		return &UnsupportedError{Core: choice, Missing: missing}
	}
	return nil
}

func normal(s string) string { return strings.ToLower(strings.TrimSpace(s)) }
