package engine

import (
	"net/netip"
	"slices"
	"strings"
)

// useNetworkResolvers hands the cores the resolvers of the physical network. A build without cores has none.
var useNetworkResolvers = func([]netip.AddrPort) {}

// parseNetworkResolvers reads what the VPN process says of the network: "RESOLVERS|192.168.1.1,240e::1". It keeps those that
// can be reached from outside the tunnel by their address alone, IPv4 first.
func parseNetworkResolvers(message string) (resolvers []netip.AddrPort, ok bool) {
	kind, list, ok := strings.Cut(message, "|")
	if !ok || kind != "RESOLVERS" {
		return nil, false
	}
	for text := range strings.SplitSeq(list, ",") {
		a, err := netip.ParseAddr(strings.TrimSpace(text))
		if a = a.Unmap(); err != nil || a.Zone() != "" || !a.IsGlobalUnicast() || slices.Contains(resolvers, netip.AddrPortFrom(a, 53)) {
			continue
		}
		resolvers = append(resolvers, netip.AddrPortFrom(a, 53))
	}
	slices.SortStableFunc(resolvers, func(a, b netip.AddrPort) int { return a.Addr().BitLen() - b.Addr().BitLen() })
	return resolvers, true
}
