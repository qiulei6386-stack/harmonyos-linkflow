//go:build singbox

package engine

import (
	"crypto/x509"
	"net"

	"github.com/sagernet/sing-box/transport/trojan"
	M "github.com/sagernet/sing/common/metadata"

	minibox "linkflow.local/mini-box"
)

// newMiniTrojanOutbound is mini-box's adapter for Trojan nodes that ask for a browser's TLS client hello, an ALPN list
// or a WebSocket. TLS, the WebSocket and Trojan's framing are sing-box's own; a plain Trojan node keeps mini-box's
// client (package trojan). One UDP flow uses one connection.
func newMiniTrojanOutbound(o miniTrojanOptions, dial miniVLESSDialFunc, roots *x509.CertPool) (minibox.DialFunc, error) {
	if !o.valid() || dial == nil {
		return nil, minibox.ErrConfig
	}
	ws, err := newMiniWebsocketTransport(o.Server, o.WS)
	if err != nil {
		return nil, minibox.ErrConfig
	}
	secure, err := miniLibraryTLS(o.ServerName, o.ALPN, o.Fingerprint, ws != nil, roots)
	if err != nil {
		return nil, minibox.ErrConfig
	}
	key := trojan.Key(o.Password)
	d := &miniVLESSDialer{endpoint: o.Server.String(), dial: dial, secure: secure, timeout: miniVLESSDialTimeout, tail: ws != nil}
	d.request = func(conn net.Conn, target string) (net.Conn, error) {
		conn, err := ws.over(conn, true)
		if err != nil {
			return nil, err
		}
		return newMiniEarlyStream(trojan.NewClientConn(conn, key, M.ParseSocksaddr(target)), conn), nil
	}
	d.packet = func(conn net.Conn, target string) (net.Conn, error) {
		conn, err := ws.over(conn, false)
		if err != nil {
			return nil, err
		}
		frames := trojan.NewClientPacketConn(conn, key)
		return &miniTrojanPackets{Conn: frames, frames: frames, target: M.ParseSocksaddr(target)}, nil
	}
	return d.connect, nil
}

// miniTrojanPackets is one UDP flow. The request leaves with its first datagram. Trojan's frames say where a datagram
// came from, and miniVLESSDatagram drops what is not from the flow's destination.
type miniTrojanPackets struct {
	net.Conn
	frames net.PacketConn
	target M.Socksaddr
}

func (s *miniTrojanPackets) Write(p []byte) (int, error) {
	if _, err := s.frames.WriteTo(p, s.target); err != nil {
		return 0, err
	}
	return len(p), nil
}

func (s *miniTrojanPackets) ReadFrom(p []byte) (int, net.Addr, error) {
	return miniReadWhole(p, s.frames.ReadFrom)
}
