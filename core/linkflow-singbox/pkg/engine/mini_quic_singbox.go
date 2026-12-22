//go:build singbox && with_quic

package engine

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/hex"
	"errors"
	"net"
	"slices"
	"strings"
	"time"

	qtls "github.com/sagernet/sing-quic"
	"github.com/sagernet/sing-quic/hysteria"
	"github.com/sagernet/sing-quic/hysteria2"
	"github.com/sagernet/sing-quic/tuic"
	"github.com/sagernet/sing/common/bufio"
	"github.com/sagernet/sing/common/logger"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	aTLS "github.com/sagernet/sing/common/tls"

	minibox "linkflow.local/mini-box"
)

const miniQUICLinked = true

// Receive windows, per flow and per connection. They bound what a slow reader or a lost packet can make the
// extension hold; the libraries' 8 and 20 MiB do not fit its memory limit. 4 MiB still fills 160 Mbit/s at
// 200 ms.
var miniQUICOptions = qtls.QUICOptions{
	KeepAlivePeriod:         miniQUICKeepAlive,
	StreamReceiveWindow:     4 << 20,
	ConnectionReceiveWindow: 8 << 20,
}

// newMiniHysteria2Outbound is mini-box's Hysteria2 adapter, with sing-quic's client as sing-box uses it: TCP
// flows as streams, UDP flows as QUIC datagrams, Salamander obfuscation, and Brutal pacing when the node states
// its bandwidth. Port hopping, Gecko and realms stay with sing-box.
func newMiniHysteria2Outbound(o miniHysteria2Options, dial miniVLESSDialFunc, roots *x509.CertPool) (*miniQUICOutbound, error) {
	if !o.valid() || dial == nil {
		return nil, minibox.ErrConfig
	}
	return newMiniQUICSessions(o.Server, dial, func(socket func(context.Context) (net.Conn, error), path *miniQUICPath) (*miniQUICClient, error) {
		ctx, cancel := context.WithCancel(context.Background())
		c, err := hysteria2.NewClient(hysteria2.ClientOptions{
			Context: ctx, Dialer: &miniQUICSocket{socket, path}, Logger: logger.NOP(), ServerAddress: M.ParseSocksaddr(o.Server.String()),
			SendBPS: uint64(o.UpMbps) * hysteria.MbpsToBps, ReceiveBPS: uint64(o.DownMbps) * hysteria.MbpsToBps,
			SalamanderPassword: o.ObfsPassword, Password: o.Password,
			TLSConfig: newMiniQUICTLS(o.ServerName, "h3", roots), QUICOptions: miniQUICOptions,
		})
		if err != nil {
			cancel()
			return nil, minibox.ErrConfig
		}
		return miniQUICLibrary(c, cancel, 4096), nil
	}), nil
}

// newMiniTUICOutbound is mini-box's TUIC v5 adapter, with sing-quic's client. 0-RTT is an option of the client
// alone and lets a request be replayed, so a node that allows it is used without.
func newMiniTUICOutbound(o miniTUICOptions, dial miniVLESSDialFunc, roots *x509.CertPool) (*miniQUICOutbound, error) {
	if !o.valid() || dial == nil {
		return nil, minibox.ErrConfig
	}
	var id [16]byte
	if _, err := hex.Decode(id[:], []byte(strings.ReplaceAll(o.UUID, "-", ""))); err != nil {
		return nil, minibox.ErrConfig
	}
	return newMiniQUICSessions(o.Server, dial, func(socket func(context.Context) (net.Conn, error), path *miniQUICPath) (*miniQUICClient, error) {
		ctx, cancel := context.WithCancel(context.Background())
		c, err := tuic.NewClient(tuic.ClientOptions{
			Context: ctx, Dialer: &miniQUICSocket{socket, path}, ServerAddress: M.ParseSocksaddr(o.Server.String()),
			TLSConfig: newMiniQUICTLS(o.ServerName, o.ALPN, roots), QUICOptions: miniQUICOptions,
			UUID: id, Password: o.Password, CongestionControl: o.Congestion, UDPStream: o.UDPRelay == "quic",
			// TUIC's heartbeat only stands in for QUIC's own keep-alive, which is on. That one knows the server's
			// idle time and is silent while there is traffic.
			Heartbeat: 1 << 62,
		})
		if err != nil {
			cancel()
			return nil, minibox.ErrConfig
		}
		return miniQUICLibrary(c, cancel, 65535), nil
	}), nil
}

func miniQUICLibrary(c interface {
	DialConn(context.Context, M.Socksaddr) (net.Conn, error)
	ListenPacket(context.Context) (net.PacketConn, error)
	CloseWithError(error) error
}, cancel context.CancelFunc, maxDatagram int) *miniQUICClient {
	return &miniQUICClient{
		stream: func(ctx context.Context, target string) (net.Conn, error) {
			return c.DialConn(ctx, M.ParseSocksaddr(target))
		},
		packets:     c.ListenPacket,
		close:       func() { _ = c.CloseWithError(net.ErrClosed); cancel() },
		maxDatagram: maxDatagram,
	}
}

// miniQUICSocket opens the node's protected UDP socket for the library and watches its packets. The library
// finds the socket under the counters and keeps its fast paths.
type miniQUICSocket struct {
	open func(context.Context) (net.Conn, error)
	path *miniQUICPath
}

func (s *miniQUICSocket) DialContext(ctx context.Context, _ string, _ M.Socksaddr) (net.Conn, error) {
	conn, err := s.open(ctx)
	if err != nil {
		return nil, err
	}
	return bufio.NewCounterConn(conn, []N.CountFunc{func(int64) { s.path.received(time.Now()) }},
		[]N.CountFunc{func(int64) { s.path.sent(time.Now()) }}), nil
}

func (s *miniQUICSocket) ListenPacket(context.Context, M.Socksaddr) (net.PacketConn, error) {
	return nil, errors.ErrUnsupported
}

// miniQUICTLS is a standard TLS 1.3 client configuration in the shape sing-quic asks for. There is no way to
// skip verification.
type miniQUICTLS struct {
	config  *tls.Config
	timeout time.Duration
}

func newMiniQUICTLS(serverName, alpn string, roots *x509.CertPool) *miniQUICTLS {
	return &miniQUICTLS{config: &tls.Config{ServerName: serverName, NextProtos: strings.Split(alpn, ","), MinVersion: tls.VersionTLS13, RootCAs: roots}}
}

func (c *miniQUICTLS) ServerName() string                  { return c.config.ServerName }
func (c *miniQUICTLS) SetServerName(name string)           { c.config.ServerName = name }
func (c *miniQUICTLS) NextProtos() []string                { return c.config.NextProtos }
func (c *miniQUICTLS) SetNextProtos(protos []string)       { c.config.NextProtos = slices.Clone(protos) }
func (c *miniQUICTLS) HandshakeTimeout() time.Duration     { return c.timeout }
func (c *miniQUICTLS) SetHandshakeTimeout(d time.Duration) { c.timeout = d }
func (c *miniQUICTLS) STDConfig() (*aTLS.STDConfig, error) { return c.config, nil }
func (c *miniQUICTLS) Client(conn net.Conn) (aTLS.Conn, error) {
	return tls.Client(conn, c.config), nil
}
func (c *miniQUICTLS) Clone() aTLS.Config { return &miniQUICTLS{c.config.Clone(), c.timeout} }
