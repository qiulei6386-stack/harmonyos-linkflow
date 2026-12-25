//go:build singbox

package engine

import (
	"crypto/x509"
	"net"

	"github.com/sagernet/sing-vmess/vless"
	"github.com/sagernet/sing/common/logger"
	M "github.com/sagernet/sing/common/metadata"

	minibox "linkflow.local/mini-box"
)

// newMiniVLESSTLSOutbound is mini-box's adapter for VLESS nodes over plain TLS, also inside a WebSocket or gRPC. TLS and
// the WebSocket are sing-box's own clients, the VLESS request, Vision and XUDP are sing-vmess's. The server's certificate
// is always checked. REALITY nodes keep newMiniVLESSOutbound.
func newMiniVLESSTLSOutbound(o miniVLESSOptions, dial miniVLESSDialFunc, roots *x509.CertPool) (minibox.DialFunc, error) {
	if checkMiniVLESS(o) != nil || !o.TLS || (o.Flow == miniVisionFlow && !miniVisionLinked) {
		return nil, errMiniVLESSConfig
	}
	client, err := vless.NewClient(o.UUID, o.Flow, logger.NOP())
	if err != nil {
		return nil, errMiniVLESSConfig
	}
	ws, err := newMiniWebsocketTransport(miniServer{Host: o.Host, Endpoint: o.Endpoint}, o.WS)
	if err != nil {
		return nil, errMiniVLESSConfig
	}
	grpc, err := newMiniGRPCTransport(o.ServerName, o.Endpoint.Port(), o.GRPC)
	if err != nil {
		return nil, errMiniVLESSConfig
	}
	alpn := o.ALPN
	if grpc != nil {
		alpn = "h2"
	}
	secure, err := miniLibraryTLS(o.ServerName, alpn, o.Fingerprint, ws != nil, roots)
	if err != nil {
		return nil, errMiniVLESSConfig
	}
	d, err := newMiniVLESSDialer(o, dial, secure, miniVLESSRequest(client, o.Flow, ws, grpc))
	if err != nil {
		return nil, err
	}
	d.packet = miniVLESSPacket(client, ws, grpc)
	// Neither a WebSocket nor Vision can pass on the end of an upload. gRPC and TLS alone can.
	d.tail = ws != nil || o.Flow == miniVisionFlow
	return d.connect, nil
}

// miniVLESSRequest opens a stream in the node's transport, if it has one. The request leaves with the first bytes.
func miniVLESSRequest(client *vless.Client, flow string, ws *miniWebsocketTransport, grpc *miniGRPCTransport) func(net.Conn, string) (net.Conn, error) {
	return func(conn net.Conn, target string) (net.Conn, error) {
		conn, err := ws.over(conn, true)
		if err != nil {
			return nil, err
		}
		if conn, err = grpc.over(conn); err != nil {
			return nil, err
		}
		stream, err := client.DialEarlyConn(conn, M.ParseSocksaddr(target))
		if err != nil {
			return nil, err
		}
		if flow == miniVisionFlow {
			// Vision may have left TLS for the bare socket, where a TLS close alert would be read as data. It knows.
			conn = struct{ net.Conn }{stream}
		}
		return newMiniEarlyStream(stream, conn), nil
	}
}

// miniVLESSPacket opens the XUDP session of one UDP destination in the node's transport.
func miniVLESSPacket(client *vless.Client, ws *miniWebsocketTransport, grpc *miniGRPCTransport) func(net.Conn, string) (net.Conn, error) {
	open := miniVLESSXUDP(client)
	return func(conn net.Conn, target string) (net.Conn, error) {
		conn, err := ws.over(conn, false)
		if err != nil {
			return nil, err
		}
		if conn, err = grpc.over(conn); err != nil {
			return nil, err
		}
		return open(conn, target)
	}
}
