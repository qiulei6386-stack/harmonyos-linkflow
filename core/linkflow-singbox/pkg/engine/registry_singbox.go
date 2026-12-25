//go:build singbox

package engine

import (
	"context"

	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter/certificate"
	"github.com/sagernet/sing-box/adapter/endpoint"
	"github.com/sagernet/sing-box/adapter/inbound"
	"github.com/sagernet/sing-box/adapter/outbound"
	sbservice "github.com/sagernet/sing-box/adapter/service"
	"github.com/sagernet/sing-box/dns"
	"github.com/sagernet/sing-box/dns/transport/local"
	"github.com/sagernet/sing-box/protocol/direct"
	"github.com/sagernet/sing-box/protocol/group"
)

// singBoxContext tells sing-box which types a document may name: exactly those ProfileConfigManager writes, and the
// local DNS sing-box opens for itself. sing-box's own list (package include) also links SSH, Tor, ShadowTLS, Snell,
// WireGuard, gRPC, protobuf and several servers. No document can ask for them, yet they made the library two thirds
// larger and kept about 10 MiB more of it resident in the VPN process, which the system ends when memory is short.
//
// A type is added here together with the code that writes it. testdata/app_documents.json holds a document for each
// type the App writes, and TestAppDocumentsOpen opens them all.
func singBoxContext(ctx context.Context) context.Context {
	in := inbound.NewRegistry()
	registerTunnel(in)

	out := outbound.NewRegistry()
	direct.RegisterOutbound(out)
	group.RegisterSelector(out)
	group.RegisterURLTest(out)
	registerTCPOutbounds(out) // Trojan, VLESS, VMess, Shadowsocks and AnyTLS
	registerQUICOutbounds(out)
	registerFailover(out) // this project's own

	resolvers := dns.NewTransportRegistry()
	registerDirectResolver(resolvers) // UDP
	registerResolvers(resolvers)      // TLS and HTTPS
	local.RegisterTransport(resolvers)

	return followDNS(box.Context(ctx, in, out, endpoint.NewRegistry(), resolvers, sbservice.NewRegistry(), certificate.NewRegistry()))
}
