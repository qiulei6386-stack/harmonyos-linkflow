package directdns

import (
	"context"
	"net"
	"net/netip"

	"linkflow.local/mini-box/dnswire"
)

// Wire is a question as it is on the wire. Its resolvers are reached with dial.
func Wire(query []byte, public netip.AddrPort, dial func(ctx context.Context, network string, resolver netip.AddrPort) (net.Conn, error)) Question[[]byte] {
	name, _ := dnswire.Question(query) // Exchange refuses what this does not understand
	return Question[[]byte]{Name: name, Public: public, Read: ReadWire,
		Ask: func(ctx context.Context, resolver netip.AddrPort) ([]byte, error) {
			return dnswire.Exchange(ctx, query, func(ctx context.Context, network string) (net.Conn, error) { return dial(ctx, network, resolver) })
		}}
}

// ReadWire reads a reply dnswire.Exchange has checked.
func ReadWire(reply []byte) Reply {
	said := Reply{Code: int(reply[3] & 0x0f)}
	dnswire.EachAddress(reply, func(a netip.Addr, _ uint32) { said.Addresses = append(said.Addresses, a) })
	return said
}
