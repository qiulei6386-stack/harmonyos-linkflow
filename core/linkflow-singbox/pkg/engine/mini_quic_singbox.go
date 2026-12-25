//go:build singbox && with_quic

package engine

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/hex"
	"errors"
	"net"
	"net/http"
	"reflect"
	"slices"
	"strings"
	"time"

	"github.com/sagernet/quic-go"
	"github.com/sagernet/quic-go/http3"
	qtls "github.com/sagernet/sing-quic"
	"github.com/sagernet/sing-quic/hysteria"
	"github.com/sagernet/sing-quic/hysteria2"
	"github.com/sagernet/sing-quic/tuic"
	"github.com/sagernet/sing/common/logger"
	M "github.com/sagernet/sing/common/metadata"
	aTLS "github.com/sagernet/sing/common/tls"

	minibox "linkflow.local/mini-box"
)

const miniQUICLinked = true

// Receive windows, per flow and per connection. They bound what a slow reader or a lost packet can make the
// extension hold; the libraries' 8 and 20 MiB do not fit its memory limit. 4 MiB still fills 160 Mbit/s at
// 200 ms.
var miniQUICOptions = qtls.QUICOptions{
	KeepAlivePeriod:         miniQUICKeepAlive, // unless miniQUICPath does it: see quicPatience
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
		tls := newMiniQUICTLS(o.ServerName, "h3", roots)
		tls.keep = func(q *quic.Conn) { path.keep(q.Context(), quicPatience(q), func() { speakHTTP3(q) }) }
		c, err := hysteria2.NewClient(hysteria2.ClientOptions{
			Context: ctx, Dialer: &miniQUICSocket{socket, path}, Logger: logger.NOP(), ServerAddress: M.ParseSocksaddr(o.Server.String()),
			SendBPS: uint64(o.UpMbps) * hysteria.MbpsToBps, ReceiveBPS: uint64(o.DownMbps) * hysteria.MbpsToBps,
			SalamanderPassword: o.ObfsPassword, Password: o.Password,
			TLSConfig: tls, QUICOptions: miniQUICOptions,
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
		tls := newMiniQUICTLS(o.ServerName, o.ALPN, roots)
		tls.keep = func(q *quic.Conn) {
			path.keep(q.Context(), quicPatience(q), func() { _ = q.SendDatagram([]byte{tuic.Version, tuic.CommandHeartbeat}) })
		}
		c, err := tuic.NewClient(tuic.ClientOptions{
			Context: ctx, Dialer: &miniQUICSocket{socket, path}, ServerAddress: M.ParseSocksaddr(o.Server.String()),
			TLSConfig: tls, QUICOptions: miniQUICOptions,
			UUID: id, Password: o.Password, CongestionControl: o.Congestion, UDPStream: o.UDPRelay == "quic",
			// The library's heartbeat comes at fixed times, whatever the server's idle time is and whatever else is
			// sent. miniQUICPath sends one when it is needed.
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

// miniQUICSocket opens the node's protected UDP socket for the library and watches its packets.
type miniQUICSocket struct {
	open func(context.Context) (net.Conn, error)
	path *miniQUICPath
}

func (s *miniQUICSocket) DialContext(ctx context.Context, _ string, _ M.Socksaddr) (net.Conn, error) {
	conn, err := s.open(ctx)
	if err != nil {
		return nil, err
	}
	return watchQUIC(conn, s.path), nil
}

func (s *miniQUICSocket) ListenPacket(context.Context, M.Socksaddr) (net.PacketConn, error) {
	return nil, errors.ErrUnsupported
}

// The library sends a keepalive packet of its own only after half of the time after which the server would end the
// connection, or sooner. miniQUICPath does it later, and needs that time. The library knows it once the handshake is over,
// and does not tell. So it is read by its name. If another version of the library calls it something else, that keeps its
// connections alive itself, as before.
const quicPatienceName = "idleTimeout"

var quicPatienceKnown = func() bool {
	f, ok := reflect.TypeFor[quic.Conn]().FieldByName(quicPatienceName)
	return ok && f.Type == reflect.TypeFor[time.Duration]()
}()

func quicPatience(q *quic.Conn) time.Duration {
	return time.Duration(reflect.ValueOf(q).Elem().FieldByName(quicPatienceName).Int())
}

// speakHTTP3 sends a stream of a type that HTTP/3 reserves for having no meaning. It may be sent whenever there is nothing
// else to send, and a server has to ignore it (RFC 9114, section 6.2.3).
func speakHTTP3(q *quic.Conn) {
	s, err := q.OpenUniStream()
	if err != nil {
		return
	}
	_, _ = s.Write([]byte{0x21})
	_ = s.Close()
}

// miniQUICTLS is a standard TLS 1.3 client configuration in the shape sing-quic asks for. There is no way to
// skip verification.
type miniQUICTLS struct {
	config  *tls.Config
	timeout time.Duration
	keep    func(*quic.Conn) // keeps an established connection alive, in place of the library
}

// sing-quic has a configuration of this kind open the connections. They are the library's usual ones but for keep.
var _ qtls.Config = (*miniQUICTLS)(nil)

func (c *miniQUICTLS) options(o *quic.Config) *quic.Config {
	if c.keep == nil || !quicPatienceKnown {
		return o
	}
	o = o.Clone()
	o.KeepAlivePeriod = 0
	return o
}

func (c *miniQUICTLS) opened(q *quic.Conn, err error) (*quic.Conn, error) {
	if err == nil && c.keep != nil && quicPatienceKnown {
		c.keep(q) // the handshake is over: without session tickets there is no early data
	}
	return q, err
}

func (c *miniQUICTLS) Dial(ctx context.Context, conn net.Conn, o *quic.Config) (*quic.Conn, error) {
	return c.opened(quic.DialConn(ctx, conn, c.config, c.options(o)))
}

func (c *miniQUICTLS) DialEarly(ctx context.Context, conn net.Conn, o *quic.Config) (*quic.Conn, error) {
	return c.opened(quic.DialEarlyConn(ctx, conn, c.config, c.options(o)))
}

func (c *miniQUICTLS) CreateTransport(conn net.Conn, opened **quic.Conn, o *quic.Config) http.RoundTripper {
	return &http3.Transport{TLSClientConfig: c.config, QUICConfig: c.options(o),
		Dial: func(ctx context.Context, _ string, t *tls.Config, o *quic.Config) (*quic.Conn, error) {
			q, err := c.opened(quic.DialEarlyConn(ctx, conn, t, o))
			if err != nil {
				return nil, qtls.WrapError(err)
			}
			*opened = q
			return q, nil
		}}
}

// CreatePacketTransport is for sing-quic's realms. mini-box has none.
func (c *miniQUICTLS) CreatePacketTransport(net.PacketConn, net.Addr, **quic.Conn, *quic.Config) http.RoundTripper {
	return noRealms{}
}

type noRealms struct{}

func (noRealms) RoundTrip(*http.Request) (*http.Response, error) { return nil, errors.ErrUnsupported }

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
func (c *miniQUICTLS) Clone() aTLS.Config { return &miniQUICTLS{c.config.Clone(), c.timeout, c.keep} }
