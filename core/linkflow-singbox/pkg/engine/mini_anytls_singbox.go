//go:build singbox

package engine

import (
	"context"
	"crypto/sha256"
	cryptotls "crypto/tls"
	"crypto/x509"
	"encoding/binary"
	"encoding/json"
	"net"
	"strings"
	"sync/atomic"
	"time"

	"github.com/anytls/sing-anytls/padding"
	"github.com/anytls/sing-anytls/session"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/common/tls"
	"github.com/sagernet/sing-box/option"
	singatomic "github.com/sagernet/sing/common/atomic"
	"github.com/sagernet/sing/common/logger"
	M "github.com/sagernet/sing/common/metadata"
	aTLS "github.com/sagernet/sing/common/tls"
	"github.com/sagernet/sing/common/uot"
	"github.com/sagernet/sing/service"

	minibox "linkflow.local/mini-box"
)

// newMiniAnyTLSOutbound is mini-box's AnyTLS adapter. TLS is sing-box's own client, with a browser's fingerprint when
// the node asks for one; sessions, framing and padding are sing-anytls's. Only the login that comes before them is
// written here, as the library's own pool (not used, see mini_anytls.go) writes it. UDP flows are UDP over TCP
// version 2, one flow each, as in sing-box.
func newMiniAnyTLSOutbound(o miniAnyTLSOptions, dial miniVLESSDialFunc, roots *x509.CertPool) (*miniAnyTLSOutbound, error) {
	if !o.valid() || dial == nil {
		return nil, minibox.ErrConfig
	}
	config, err := miniTLSClient(o.ServerName, o.ALPN, o.Fingerprint, roots)
	if err != nil {
		return nil, minibox.ErrConfig
	}
	// Shared by the node's connections: the server may send a scheme of its own.
	scheme := new(singatomic.TypedValue[*padding.PaddingFactory])
	if !padding.UpdatePaddingScheme(padding.DefaultPaddingScheme, scheme) {
		return nil, minibox.ErrConfig
	}
	secret := sha256.Sum256([]byte(o.Password))
	login := func(ctx context.Context, raw net.Conn) (miniAnyTLSLink, error) {
		conn, err := aTLS.ClientHandshake(ctx, raw, config)
		if err != nil {
			return nil, err
		}
		filler := 0
		if sizes := scheme.Load().GenerateRecordPayloadSizes(0); len(sizes) > 0 {
			filler = min(max(sizes[0], 0), 65535)
		}
		hello := make([]byte, len(secret)+2+filler)
		copy(hello, secret[:])
		binary.BigEndian.PutUint16(hello[len(secret):], uint16(filler))
		if _, err := conn.Write(hello); err != nil {
			return nil, err
		}
		s := session.NewClientSession(&miniOrderedConn{Conn: conn}, scheme, logger.NOP())
		s.Run()
		return &miniAnyTLSSession{raw: raw, session: s}, nil
	}
	return newMiniAnyTLSPool(o.Server, dial, login, func(conn net.Conn, target string) net.Conn {
		// Bound to its destination: the session reports no other source.
		return &miniVMessPackets{uot.NewLazyConn(conn, uot.Request{IsConnect: true, Destination: M.ParseSocksaddr(target)})}
	}), nil
}

// miniOrderedConn orders what the library leaves unordered. A flow reads its error before it writes, and the receiving
// side sets that error without a lock when the connection breaks. With this, every write that has reached the
// connection comes before the read that reports the break. A write that starts at that very moment is still the
// library's own race, in sing-box too.
type miniOrderedConn struct {
	net.Conn
	writes atomic.Uint32
}

func (c *miniOrderedConn) Write(p []byte) (int, error) {
	c.writes.Add(1)
	return c.Conn.Write(p)
}

func (c *miniOrderedConn) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	_ = c.writes.Load()
	return n, err
}

type miniAnyTLSSession struct {
	raw     net.Conn
	session *session.Session
	dead    atomic.Bool
}

func (s *miniAnyTLSSession) open(target string) (net.Conn, error) {
	destination := uot.RequestDestination(uot.Version)
	if target != "" {
		destination = M.ParseSocksaddr(target)
	}
	stream, err := s.session.OpenStream()
	if err != nil {
		return nil, err
	}
	if err := M.SocksaddrSerializer.WriteAddrPort(stream, destination); err != nil {
		return nil, err
	}
	return stream, nil
}

func (s *miniAnyTLSSession) alive() bool { return !s.dead.Load() && !s.session.IsClosed() }

func (s *miniAnyTLSSession) owes() time.Duration {
	if c, ok := s.raw.(*miniLineConn); ok {
		return c.line.owes()
	}
	return 0
}

func (s *miniAnyTLSSession) close() {
	s.dead.Store(true)
	_ = s.session.Close()
	_ = s.raw.Close()
}

// abort closes the socket first, so nothing is said on a path that is gone and nothing can wait for it.
func (s *miniAnyTLSSession) abort() {
	s.dead.Store(true)
	_ = s.raw.Close()
	_ = s.session.Close()
}

// miniLibraryTLS is the TLS step of a Trojan or VMess node that asks for a browser's client hello, an ALPN list or a
// WebSocket. A WebSocket is opened with HTTP/1.1, so nothing else is offered to the server then.
func miniLibraryTLS(serverName, alpn, fingerprint string, webSocket bool, roots *x509.CertPool) (func(context.Context, net.Conn) (net.Conn, error), error) {
	if webSocket {
		alpn = "http/1.1"
	}
	config, err := miniTLSClient(serverName, alpn, fingerprint, roots)
	if err != nil {
		return nil, err
	}
	return func(ctx context.Context, conn net.Conn) (net.Conn, error) {
		return aTLS.ClientHandshake(ctx, conn, config)
	}, nil
}

// miniTLSClient reads the TLS block the App gives sing-box for the node with sing-box's own option types.
func miniTLSClient(serverName, alpn, fingerprint string, roots *x509.CertPool) (tls.Config, error) {
	block := map[string]any{"enabled": true, "server_name": serverName}
	if alpn != "" {
		block["alpn"] = strings.Split(alpn, ",")
	}
	if fingerprint != "" {
		block["utls"] = map[string]any{"enabled": true, "fingerprint": fingerprint}
	}
	document, err := json.Marshal(block)
	if err != nil {
		return nil, err
	}
	var options option.OutboundTLSOptions
	if err := json.Unmarshal(document, &options); err != nil {
		return nil, err
	}
	ctx := service.ContextWith[adapter.CertificateStore](context.Background(), miniRootStore{pool: roots})
	config, err := tls.NewClient(ctx, logger.NOP(), serverName, options)
	if err != nil {
		return nil, err
	}
	// The node sends its certificates once, as in package trojan. A browser's client hello stays as the browser makes it.
	if standard, err := config.STDConfig(); err == nil {
		standard.ClientSessionCache = cryptotls.NewLRUClientSessionCache(1)
	}
	return config, nil
}

// miniRootStore gives sing-box's TLS clients the roots every other mini-box connection is checked against.
type miniRootStore struct {
	adapter.CertificateStore
	pool *x509.CertPool
}

func (s miniRootStore) Pool() *x509.CertPool { return s.pool }
