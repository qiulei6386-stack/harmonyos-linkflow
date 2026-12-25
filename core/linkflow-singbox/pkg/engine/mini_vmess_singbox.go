//go:build singbox

package engine

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"net"

	vmess "github.com/sagernet/sing-vmess"
	M "github.com/sagernet/sing/common/metadata"

	minibox "linkflow.local/mini-box"
)

// newMiniVMessOutbound is mini-box's VMess adapter over a plain or TLS TCP stream, either of them also inside a
// WebSocket. The protocol is sing-vmess's client with the AEAD header (alterId 0 only: the legacy header is replayable
// and most servers refuse it). One UDP flow uses one connection, as sing-box does when a document names no packet encoding.
func newMiniVMessOutbound(o miniVMessOptions, dial miniVLESSDialFunc, roots *x509.CertPool) (minibox.DialFunc, error) {
	if !o.valid() || dial == nil {
		return nil, minibox.ErrConfig
	}
	security := o.Security
	if security == "auto" && o.TLS {
		security = "zero" // sing-box's choice: TLS already encrypts and authenticates the stream
	}
	client, err := vmess.NewClient(o.UUID, security, 0)
	if err != nil {
		return nil, minibox.ErrConfig
	}
	ws, err := newMiniWebsocketTransport(o.Server, o.WS)
	if err != nil {
		return nil, minibox.ErrConfig
	}
	secure := func(_ context.Context, conn net.Conn) (net.Conn, error) { return conn, nil }
	switch {
	case !o.TLS:
	case ws != nil || o.ALPN != "" || o.Fingerprint != "":
		if secure, err = miniLibraryTLS(o.ServerName, o.ALPN, o.Fingerprint, ws != nil, roots); err != nil {
			return nil, minibox.ErrConfig
		}
	default:
		// The node sends its certificates once, as in package trojan.
		config := &tls.Config{ServerName: o.ServerName, MinVersion: tls.VersionTLS12, RootCAs: roots, ClientSessionCache: tls.NewLRUClientSessionCache(1)}
		secure = func(ctx context.Context, conn net.Conn) (net.Conn, error) {
			c := tls.Client(conn, config)
			if err := c.HandshakeContext(ctx); err != nil {
				return nil, err
			}
			return c, nil
		}
	}
	d := &miniVLESSDialer{endpoint: o.Server.String(), dial: dial, secure: secure, timeout: miniVLESSDialTimeout, tail: ws != nil}
	d.request = func(conn net.Conn, target string) (net.Conn, error) {
		conn, err := ws.over(conn, true)
		if err != nil {
			return nil, err
		}
		return newMiniEarlyStream(client.DialEarlyConn(conn, M.ParseSocksaddr(target)), conn), nil
	}
	d.packet = func(conn net.Conn, target string) (net.Conn, error) {
		conn, err := ws.over(conn, false)
		if err != nil {
			return nil, err
		}
		// Bound to its destination: the session reports no other source.
		return &miniVMessPackets{newMiniEarlyStream(client.DialEarlyPacketConn(conn, M.ParseSocksaddr(target)), conn)}, nil
	}
	return d.connect, nil
}

type miniVMessPackets struct{ net.Conn }

func (s *miniVMessPackets) Read(p []byte) (int, error) {
	n, _, err := miniReadWhole(p, func(p []byte) (int, net.Addr, error) { n, err := s.Conn.Read(p); return n, nil, err })
	return n, err
}
