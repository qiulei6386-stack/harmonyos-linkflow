//go:build singbox

package engine

import (
	"context"
	"encoding/json"
	"net"

	"github.com/sagernet/sing-box/common/tls"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-vmess/vless"
	"github.com/sagernet/sing/common/logger"
	M "github.com/sagernet/sing/common/metadata"

	minibox "linkflow.local/mini-box"
)

// newMiniVLESSOutbound is mini-box's VLESS-over-REALITY proxy adapter, also inside gRPC. The REALITY client (x25519
// authentication, short ID, verification of the server's temporary certificate, uTLS client hello) is
// sing-box's own (common/tls, build tag with_utls); the VLESS request and the Vision framing are
// sing-vmess's. This file only joins them to the protected socket and to mini-box's stream lifecycle
// (miniVLESSDialer). It starts no sing-box instance, router, DNS or inbound: mini-box keeps the TUN, DNS,
// routing and connections.
func newMiniVLESSOutbound(o miniVLESSOptions, dial miniVLESSDialFunc) (minibox.DialFunc, error) {
	if !miniRealityLinked || (o.Flow == miniVisionFlow && !miniVisionLinked) {
		return nil, errMiniVLESSConfig
	}
	d, err := newMiniVLESSLibraryDialer(o, dial)
	if err != nil {
		return nil, err
	}
	return d.connect, nil
}

// API used (sing-box v1.14.9 with with_utls, sing-vmess as required by it; checked on the Mac):
//   - tls.NewRealityClient(ctx, logger, serverAddress, options) builds the REALITY client config;
//   - tls.ClientHandshake(ctx, conn, config) runs the handshake and its verification;
//   - vless.NewClient(uuid, flow, logger) and (*vless.Client).DialConn(conn, destination), which writes
//     the request at once.
//
// If a signature differs in that release, adjust it here only.
func newMiniVLESSLibraryDialer(o miniVLESSOptions, dial miniVLESSDialFunc) (*miniVLESSDialer, error) {
	if err := checkMiniVLESS(o); err != nil {
		return nil, err
	}
	if o.TLS {
		return nil, errMiniVLESSConfig // plain TLS is newMiniVLESSTLSOutbound's
	}
	// The same TLS block the App gives sing-box for this node, read by sing-box's own option types.
	document, err := json.Marshal(miniRealityTLSDocument(o))
	if err != nil {
		return nil, errMiniVLESSConfig
	}
	var options option.OutboundTLSOptions
	if err := json.Unmarshal(document, &options); err != nil {
		return nil, errMiniVLESSConfig
	}
	server := o.Host
	if server == "" {
		server = o.Endpoint.Addr().String()
	}
	config, err := tls.NewRealityClient(context.Background(), logger.NOP(), server, options)
	if err != nil {
		// Also the answer of a build without with_utls: refused, never replaced by plain TLS.
		return nil, errMiniVLESSConfig
	}
	client, err := vless.NewClient(o.UUID, o.Flow, logger.NOP())
	if err != nil {
		return nil, errMiniVLESSConfig
	}
	d, err := newMiniVLESSDialer(o, dial,
		func(ctx context.Context, conn net.Conn) (net.Conn, error) {
			return tls.ClientHandshake(ctx, conn, config)
		},
		func(conn net.Conn, target string) (net.Conn, error) {
			return client.DialConn(conn, M.ParseSocksaddr(target))
		})
	if err != nil {
		return nil, err
	}
	// UDP flows: one XUDP session each, on its own REALITY connection (mini_vless_udp_singbox.go).
	d.packet = miniVLESSXUDP(client)
	if o.GRPC.On {
		grpc, err := newMiniGRPCTransport(o.ServerName, o.Endpoint.Port(), o.GRPC)
		if err != nil {
			return nil, errMiniVLESSConfig
		}
		d.request, d.packet = miniVLESSRequest(client, o.Flow, nil, grpc), miniVLESSPacket(client, nil, grpc)
	}
	// A finished upload may still be waiting for a slow response. REALITY
	// cannot distinguish that half-close from an abandoned stream; keep the relay deadline.
	return d, nil
}
