// Package platform adapts the mini-box engine to each host operating system: what the tunnel may look
// like there, how the engine's own sockets are kept out of the tunnel, and which OS events may reach the
// engine. It is event driven: it starts no goroutines and no timers, and its only I/O is the sockets
// its Dialer opens on demand, each protected with the host's protector. The OS calls themselves
// (Network Extension, VpnService, Wintun, VpnExtensionAbility) stay in the host app; this package
// checks that the host supplied the right capability and applies it to every socket and every event.
// See README.md in this directory.
package platform

import (
	"errors"
	"fmt"
)

// Kind is a host form factor. Phones and tablets share the tunnel rules of their OS but differ in
// windowing (split screen, rotation, resizable windows).
type Kind string

const (
	IPhone        Kind = "iphone"
	IPad          Kind = "ipad"
	AndroidPhone  Kind = "android_phone"
	AndroidTablet Kind = "android_tablet"
	Mac           Kind = "mac"
	Windows       Kind = "windows"
	HarmonyOS     Kind = "harmonyos"
)

// Kinds lists every supported host, in a stable order.
var Kinds = []Kind{IPhone, IPad, AndroidPhone, AndroidTablet, Mac, Windows, HarmonyOS}

// Protection says how the host keeps the engine's own sockets out of the tunnel.
type Protection string

const (
	// The OS excludes the tunnel provider's own process (Apple Network Extension).
	ProtectImplicit Protection = "implicit"
	// Every socket is protected before it connects (Android VpnService.protect,
	// HarmonyOS VpnConnection.protect).
	ProtectPerSocket Protection = "per_socket"
	// Every socket is bound to the physical interface before it connects (Windows
	// IP_UNICAST_IF / IPV6_UNICAST_IF), because nothing excludes it automatically.
	ProtectBindInterface Protection = "bind_interface"
)

// Support is a capability level.
type Support string

const (
	Supported   Support = "supported"
	Unsupported Support = "unsupported"
	// Only the device can tell (for example IPv6 tunnels on some HarmonyOS devices): the host must
	// confirm it at runtime before such a tunnel is accepted.
	DeviceDependent Support = "device_dependent"
)

// Profile is what one host allows. The MTU range is the app's accepted range on that host, inside what
// the OS documents; it is not a measured device limit (see the notes in this directory).
type Profile struct {
	Kind        Kind
	TunnelAPI   string
	Protection  Protection
	MinMTU      int
	MaxMTU      int
	IPv6Tunnel  Support
	PerAppScope bool // the OS can limit the tunnel to chosen apps
	SplitScreen bool // split screen / multi-window / resizable windows exist
	LidSleep    bool // closing the lid puts the machine to sleep
}

var profiles = map[Kind]Profile{
	IPhone: {Kind: IPhone, TunnelAPI: "NEPacketTunnelProvider", Protection: ProtectImplicit,
		MinMTU: 1280, MaxMTU: 1500, IPv6Tunnel: Supported, PerAppScope: false, SplitScreen: false, LidSleep: false},
	IPad: {Kind: IPad, TunnelAPI: "NEPacketTunnelProvider", Protection: ProtectImplicit,
		MinMTU: 1280, MaxMTU: 1500, IPv6Tunnel: Supported, PerAppScope: false, SplitScreen: true, LidSleep: false},
	AndroidPhone: {Kind: AndroidPhone, TunnelAPI: "VpnService", Protection: ProtectPerSocket,
		MinMTU: 1280, MaxMTU: 1500, IPv6Tunnel: Supported, PerAppScope: true, SplitScreen: true, LidSleep: false},
	AndroidTablet: {Kind: AndroidTablet, TunnelAPI: "VpnService", Protection: ProtectPerSocket,
		MinMTU: 1280, MaxMTU: 1500, IPv6Tunnel: Supported, PerAppScope: true, SplitScreen: true, LidSleep: false},
	Mac: {Kind: Mac, TunnelAPI: "NEPacketTunnelProvider (system extension)", Protection: ProtectImplicit,
		MinMTU: 1280, MaxMTU: 1500, IPv6Tunnel: Supported, PerAppScope: false, SplitScreen: true, LidSleep: true},
	Windows: {Kind: Windows, TunnelAPI: "Wintun", Protection: ProtectBindInterface,
		MinMTU: 1280, MaxMTU: 1500, IPv6Tunnel: Supported, PerAppScope: false, SplitScreen: true, LidSleep: true},
	HarmonyOS: {Kind: HarmonyOS, TunnelAPI: "VpnExtensionAbility", Protection: ProtectPerSocket,
		MinMTU: 1280, MaxMTU: 1500, IPv6Tunnel: DeviceDependent, PerAppScope: true, SplitScreen: true, LidSleep: false},
}

// ErrUnknownKind is returned for a host this package does not describe.
var ErrUnknownKind = errors.New("platform: unknown host kind")

// Lookup returns the profile of a host kind.
func Lookup(k Kind) (Profile, error) {
	p, ok := profiles[k]
	if !ok {
		return Profile{}, fmt.Errorf("%w: %q", ErrUnknownKind, string(k))
	}
	return p, nil
}
