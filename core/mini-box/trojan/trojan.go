// Package trojan implements the standard Trojan TCP and UDP protocols over TLS.
// Protocol reference: https://trojan-gfw.github.io/trojan/protocol
package trojan

import (
	"context"
	"crypto/sha256"
	"crypto/tls"
	"crypto/x509"
	"encoding/hex"
	"errors"
	"io"
	"net"
	"net/netip"
	"os"
	"strconv"
	"sync"
	"time"
)

type dialFunc = func(context.Context, string, string) (net.Conn, error)

var (
	errConfig = errors.New("trojan: invalid configuration")
	errTarget = errors.New("trojan: invalid destination")
	errDial   = errors.New("trojan: server connection failed")
	errTLS    = errors.New("trojan: TLS handshake failed")
	errIO     = errors.New("trojan: transport failure")
	errFrame  = errors.New("trojan: invalid UDP frame")
)

type client struct {
	endpoint string
	dial     dialFunc
	config   *tls.Config
	auth     [56]byte
}

// New builds a protected TCP/UDP dialer. dial must honor ctx and is called
// only for a TCP connection to endpoint. The system roots and serverName
// verify the server. The protocol does not acknowledge authentication.
func New(endpoint netip.AddrPort, serverName, password string, dial func(context.Context, string, string) (net.Conn, error)) (func(context.Context, string, string) (net.Conn, error), error) {
	return NewWithRoots(endpoint, serverName, password, dial, nil)
}

// NewWithRoots shares the host's trusted public CA pool with the DNS client.
func NewWithRoots(endpoint netip.AddrPort, serverName, password string, dial func(context.Context, string, string) (net.Conn, error), roots *x509.CertPool) (func(context.Context, string, string) (net.Conn, error), error) {
	c, err := newClient(endpoint, serverName, password, dial)
	if err != nil {
		return nil, err
	}
	c.config.RootCAs = roots
	return c.connect, nil
}

// NewNamed is NewWithRoots for a server configured by host name. dial receives "host:port" and resolves the
// name itself (package nodedial). serverName is still what the certificate must match.
func NewNamed(host string, port uint16, serverName, password string, dial func(context.Context, string, string) (net.Conn, error), roots *x509.CertPool) (func(context.Context, string, string) (net.Conn, error), error) {
	if !validName(host) || port == 0 {
		return nil, errConfig
	}
	c, err := newClientAt(net.JoinHostPort(host, strconv.Itoa(int(port))), serverName, password, dial)
	if err != nil {
		return nil, err
	}
	c.config.RootCAs = roots
	return c.connect, nil
}

func newClient(endpoint netip.AddrPort, serverName, password string, dial dialFunc) (*client, error) {
	if !validIP(endpoint.Addr()) || endpoint.Port() == 0 {
		return nil, errConfig
	}
	return newClientAt(endpoint.String(), serverName, password, dial)
}

func newClientAt(endpoint, serverName, password string, dial dialFunc) (*client, error) {
	if password == "" || dial == nil {
		return nil, errConfig
	}
	if ip, err := netip.ParseAddr(serverName); err == nil {
		if !validIP(ip) {
			return nil, errConfig
		}
	} else if !validName(serverName) {
		return nil, errConfig
	}
	c := &client{
		endpoint: endpoint,
		dial:     dial,
		// The node sends its certificates once. When a later connection takes up that session, Go still looks at their
		// name, dates and roots. A node that does not know the session any more sends them again.
		config: &tls.Config{ServerName: serverName, MinVersion: tls.VersionTLS12, ClientSessionCache: tls.NewLRUClientSessionCache(1)},
	}
	sum := sha256.Sum224([]byte(password))
	hex.Encode(c.auth[:], sum[:])
	return c, nil
}

func (c *client) connect(ctx context.Context, network, address string) (net.Conn, error) {
	dst, err := parseTarget(address)
	if err != nil || network != "tcp" && network != "udp" {
		return nil, errTarget
	}
	// The engine usually supplies a tighter (or equal) budget already.
	const budget = 10 * time.Second
	if until, ok := ctx.Deadline(); !ok || time.Until(until) > budget {
		var cancel context.CancelFunc
		ctx, cancel = context.WithTimeout(ctx, budget)
		defer cancel()
	}
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	raw, err := c.dial(ctx, "tcp", c.endpoint)
	if raw == nil || err != nil {
		if raw != nil {
			raw.Close()
		}
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		return nil, errDial
	}
	deadline, _ := ctx.Deadline()
	stop := context.AfterFunc(ctx, func() { raw.Close() })
	t := tls.Client(raw, c.config)
	failure := errTLS
	if err = raw.SetDeadline(deadline); err == nil {
		// The socket deadline and the single cancellation hook above cover
		// both the handshake and the request. Our private TLS config has no
		// callbacks that need ctx. Avoid a second concurrent Close on cancel.
		err = t.Handshake()
	}
	combine := network == "tcp" && ctx.Value(firstWriteKey{}) == true
	// Cancellation can be visible before the asynchronous Close runs.
	// Do not begin a request in that window.
	if err == nil {
		err = ctx.Err()
	}
	if err == nil && !combine {
		failure = errIO
		cmd := byte(1)
		if network == "udp" {
			cmd = 3
		}
		err = c.writeRequest(t, cmd, dst)
	}
	if err == nil {
		err = raw.SetDeadline(time.Time{})
	}
	if !stop() {
		return nil, ctx.Err()
	}
	if err != nil || ctx.Err() != nil {
		raw.Close()
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		if !time.Now().Before(deadline) {
			return nil, context.DeadlineExceeded
		}
		return nil, failure
	}
	s := &stream{Conn: t, raw: raw}
	if combine {
		return &firstStream{stream: s, client: c, dst: dst}, nil
	}
	if network == "udp" {
		return &datagram{stream: s, dst: dst}, nil
	}
	return s, nil
}

// The longest request has a 56-byte auth line, two CRLFs, command,
// address type and length, a 253-byte name with optional trailing dot,
// and a two-byte port. Clear all used bytes before returning the scratch.
const maxRequest = 56 + 4 + 1 + 2 + 254 + 2

var requests = sync.Pool{New: func() any { return new([maxRequest]byte) }}

func (c *client) request(buf []byte, cmd byte, dst target) []byte {
	header := append(buf[:0], c.auth[:]...)
	header = append(header, '\r', '\n', cmd)
	header = dst.appendTo(header)
	header = append(header, '\r', '\n')
	return header
}

// Flush the request even when the target speaks first.
func (c *client) writeRequest(w io.Writer, cmd byte, dst target) error {
	buf := requests.Get().(*[maxRequest]byte)
	header := c.request(buf[:], cmd, dst)
	n, err := w.Write(header)
	if err == nil && n != len(header) {
		err = io.ErrShortWrite
	}
	clear(header)
	requests.Put(buf)
	return err
}

// Never propagate endpoint names, credentials or provider error strings.
func clean(err error) error {
	switch {
	case err == nil:
		return nil
	case errors.Is(err, io.EOF):
		return io.EOF
	case errors.Is(err, io.ErrUnexpectedEOF):
		return io.ErrUnexpectedEOF
	case errors.Is(err, net.ErrClosed):
		return net.ErrClosed
	case errors.Is(err, os.ErrDeadlineExceeded):
		return os.ErrDeadlineExceeded
	default:
		return errIO
	}
}

type stream struct {
	net.Conn
	raw net.Conn
}

// Abort is only used when this physical path has gone away or the engine stops.
func (s *stream) Abort() error { return s.raw.Close() }

func (s *stream) CloseWrite() error {
	if c, ok := s.Conn.(interface{ CloseWrite() error }); ok {
		return clean(c.CloseWrite())
	}
	return errors.ErrUnsupported
}

func (s *stream) Read(p []byte) (int, error)         { n, err := s.Conn.Read(p); return n, clean(err) }
func (s *stream) Write(p []byte) (int, error)        { n, err := s.Conn.Write(p); return n, clean(err) }
func (s *stream) Close() error                       { return clean(s.Conn.Close()) }
func (s *stream) SetDeadline(t time.Time) error      { return clean(s.Conn.SetDeadline(t)) }
func (s *stream) SetReadDeadline(t time.Time) error  { return clean(s.Conn.SetReadDeadline(t)) }
func (s *stream) SetWriteDeadline(t time.Time) error { return clean(s.Conn.SetWriteDeadline(t)) }
