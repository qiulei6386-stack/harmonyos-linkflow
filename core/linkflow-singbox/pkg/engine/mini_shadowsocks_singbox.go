//go:build singbox

package engine

import (
	"context"
	"net"
	"sync/atomic"

	shadowsocks "github.com/sagernet/sing-shadowsocks2"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"

	minibox "linkflow.local/mini-box"
)

// newMiniShadowsocksOutbound is mini-box's Shadowsocks adapter: AEAD and 2022 ciphers, by sing-box's own client
// (sing-shadowsocks2). TCP flows use one connection each. UDP flows use Shadowsocks' own datagrams, one
// protected UDP socket each. Plugins and UDP over TCP stay with sing-box.
func newMiniShadowsocksOutbound(o miniShadowsocksOptions, dial miniVLESSDialFunc) (minibox.DialFunc, error) {
	if !o.valid() || dial == nil {
		return nil, minibox.ErrConfig
	}
	method, err := shadowsocks.CreateMethod(context.Background(), o.Method, shadowsocks.MethodOptions{Password: o.Password})
	if err != nil {
		return nil, minibox.ErrConfig
	}
	endpoint := o.Server.String()
	stream := &miniVLESSDialer{endpoint: endpoint, dial: dial, timeout: miniVLESSDialTimeout,
		secure: func(_ context.Context, conn net.Conn) (net.Conn, error) { return conn, nil },
		request: func(conn net.Conn, target string) (net.Conn, error) {
			return newMiniEarlyStream(method.DialEarlyConn(conn, M.ParseSocksaddr(target)), conn), nil
		}}
	return func(ctx context.Context, network, address string) (net.Conn, error) {
		if network != "udp" {
			return stream.connect(ctx, network, address)
		}
		target, err := miniVLESSTarget(address)
		if err != nil {
			return nil, err
		}
		ctx, cancel := context.WithTimeout(ctx, miniVLESSDialTimeout)
		defer cancel()
		raw, err := dial(ctx, "udp", endpoint)
		if raw == nil || err != nil {
			if raw != nil {
				_ = raw.Close()
			}
			if ctx.Err() != nil {
				return nil, ctx.Err()
			}
			return nil, errMiniVLESSDial
		}
		socket := &miniWatchedSocket{Conn: raw}
		packets := &miniShadowsocksPackets{Conn: socket, socket: socket, session: method.DialPacketConn(socket), target: M.ParseSocksaddr(target)}
		return newMiniVLESSDatagram(packets, raw, target), nil
	}, nil
}

// miniWatchedSocket remembers whether the socket itself failed, to tell that from a datagram that did not
// decrypt.
type miniWatchedSocket struct {
	net.Conn
	failed atomic.Bool
}

func (s *miniWatchedSocket) Read(p []byte) (int, error) {
	n, err := s.Conn.Read(p)
	if err != nil {
		s.failed.Store(true)
	}
	return n, err
}

// miniShadowsocksPackets is one UDP flow's session with the node. Anyone can send a datagram to a UDP socket,
// so one that does not authenticate is skipped and never ends the flow.
type miniShadowsocksPackets struct {
	net.Conn
	socket  *miniWatchedSocket
	session N.NetPacketConn
	target  M.Socksaddr
	skipped atomic.Uint64
}

func (s *miniShadowsocksPackets) ReadFrom(p []byte) (int, net.Addr, error) {
	return miniReadWhole(p, s.readFrom)
}

func (s *miniShadowsocksPackets) readFrom(p []byte) (int, net.Addr, error) {
	for {
		s.socket.failed.Store(false)
		n, from, err := s.session.ReadFrom(p)
		if err == nil || s.socket.failed.Load() {
			return n, from, err
		}
		s.skipped.Add(1)
	}
}

func (s *miniShadowsocksPackets) Read(p []byte) (int, error) {
	n, _, err := s.ReadFrom(p)
	return n, err
}

func (s *miniShadowsocksPackets) Write(p []byte) (int, error) { return s.session.WriteTo(p, s.target) }
