package engine

import (
	"context"
	"encoding/base64"
	"encoding/hex"
	"errors"
	"io"
	"net"
	"net/netip"
	"os"
	"slices"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"time"
)

// VLESS for mini-box, over REALITY or plain TLS: TCP streams, plain (RAW) or with xtls-rprx-vision, or inside gRPC or
// (plain TLS only) a WebSocket, and connected UDP flows as XUDP, the packet encoding sing-box uses for VLESS when a
// document names none (the App's sing-box documents name none). This file holds what needs no third-party code: the option checks and the lifecycle
// of one proxied stream or flow (protected dial, a bounded and cancellable handshake, a flushed request, a
// forced close when its network is retired, one datagram per read and write). The REALITY handshake, the
// VLESS framing and the XUDP session are sing-box's and sing-vmess's own clients (mini_vless_singbox.go).
// Nothing here implements cryptography or a wire protocol.
//
// Capability boundary: UDP runs only as XUDP, one session on its own connection per connected flow (no
// sharing of one connection by several flows, no packetaddr or plain VLESS UDP encoding); a datagram from
// another address than the flow's destination is dropped, never delivered as the destination's (XUDP is
// full cone, a connected flow is not). A build without the XUDP hook refuses UDP (errMiniVLESSUDP). VLESS encrypts
// nothing itself, so without TLS it is refused. So are Vision inside a transport, REALITY with a WebSocket, other
// transports (httpupgrade, xhttp) and other flows: never approximated.

const (
	miniVisionFlow       = "xtls-rprx-vision"
	miniVLESSDialTimeout = 10 * time.Second
	// The largest UDP payload a flow carries: an IPv4 datagram's limit (an XUDP frame holds 65535 bytes).
	miniVLESSMaxDatagram = 65535 - 20 - 8
)

var (
	errMiniVLESSConfig    = errors.New("vless: invalid configuration")
	errMiniVLESSTarget    = errors.New("vless: invalid destination")
	errMiniVLESSUDP       = errors.New("vless: UDP over VLESS is not supported by this build")
	errMiniVLESSDial      = errors.New("vless: server connection failed")
	errMiniVLESSHandshake = errors.New("vless: REALITY handshake failed")
	errMiniVLESSIO        = errors.New("vless: transport failure")
	errMiniVLESSDatagram  = errors.New("vless: datagram too large")
)

// The uTLS fingerprints the App accepts for REALITY (ProfileConfigManager.VALID_UTLS_FINGERPRINTS).
var miniVLESSFingerprints = []string{
	"chrome", "firefox", "edge", "safari", "360", "qq", "ios", "android", "random", "randomized",
	"chrome_psk", "chrome_psk_shuffle", "chrome_padding_psk_shuffle", "chrome_pq", "chrome_pq_psk",
}

type miniVLESSDialFunc = func(context.Context, string, string) (net.Conn, error)

// miniVLESSOptions is one VLESS node as the App stores it (ProfileConfigManager.validateProfile): over REALITY, or with
// TLS set, over plain TLS. A node that has lost its REALITY key is an invalid one, never a plain TLS node.
type miniVLESSOptions struct {
	Host        string // the server's name, when it has one; Endpoint then holds only the port
	Endpoint    netip.AddrPort
	UUID        string
	Flow        string // "" or xtls-rprx-vision
	ServerName  string // the TLS server name
	TLS         bool   // plain TLS: the certificate is checked, and there is no REALITY key
	PublicKey   string // the server's X25519 public key: 32 bytes, unpadded base64url
	ShortID     string // 0 to 16 hex digits, even length
	Fingerprint string // the uTLS client hello; with plain TLS it may be empty, for Go's own
	ALPN        string // plain TLS alone, as for AnyTLS
	WS          miniWebsocket
	GRPC        miniGRPC
}

// miniVLESSOptionError names the option that failed, never its value.
type miniVLESSOptionError struct{ option string }

func (e *miniVLESSOptionError) Error() string { return "vless: invalid option " + e.option }
func (e *miniVLESSOptionError) Unwrap() error { return errMiniVLESSConfig }

func checkMiniVLESS(o miniVLESSOptions) error {
	bad := func(option string) error { return &miniVLESSOptionError{option: option} }
	switch {
	case !(miniServer{Host: o.Host, Endpoint: o.Endpoint}).valid():
		return bad("server")
	case !miniVLESSUUID(o.UUID):
		return bad("uuid")
	case o.Flow != "" && o.Flow != miniVisionFlow:
		return bad("flow")
	case !miniVLESSServerName(o.ServerName):
		return bad("server_name")
	case o.Flow != "" && (o.WS.Path != "" || o.GRPC.On):
		return bad("flow")
	case o.TLS && (o.PublicKey != "" || o.ShortID != ""):
		return bad("tls")
	case !o.WS.valid() || o.WS.Path != "" && (!o.TLS || o.GRPC.On):
		return bad("ws")
	case !o.GRPC.valid():
		return bad("grpc")
	case o.ALPN != "" && !o.TLS || !miniTLSFits(o.ALPN, "", o.WS, o.GRPC):
		return bad("alpn")
	case !o.TLS && !miniVLESSPublicKey(o.PublicKey):
		return bad("reality_public_key")
	case !miniVLESSShortID(o.ShortID):
		return bad("reality_short_id")
	case (!o.TLS || o.Fingerprint != "") && !slices.Contains(miniVLESSFingerprints, o.Fingerprint):
		return bad("utls_fingerprint")
	}
	return nil
}

// A canonical UUID other than the nil UUID. sing-vmess would turn any other string into a name-based UUID;
// mini-box takes only what the App validated (ProfileConfigManager.isUuid).
func miniVLESSUUID(s string) bool {
	if len(s) != 36 {
		return false
	}
	zero := true
	for i := 0; i < len(s); i++ {
		c := s[i]
		switch {
		case i == 8 || i == 13 || i == 18 || i == 23:
			if c != '-' {
				return false
			}
		case c >= '0' && c <= '9', c >= 'a' && c <= 'f', c >= 'A' && c <= 'F':
			if c != '0' {
				zero = false
			}
		default:
			return false
		}
	}
	return !zero
}

// A DNS host name, not an address or a number: REALITY sends it as the TLS server name.
func miniVLESSServerName(s string) bool {
	if len(s) == 0 || len(s) > 253 {
		return false
	}
	if _, err := netip.ParseAddr(s); err == nil {
		return false
	}
	numeric := true
	for _, label := range strings.Split(s, ".") {
		if len(label) == 0 || len(label) > 63 || label[0] == '-' || label[len(label)-1] == '-' {
			return false
		}
		for i := 0; i < len(label); i++ {
			c := label[i]
			switch {
			case c >= '0' && c <= '9':
			case c >= 'a' && c <= 'z', c >= 'A' && c <= 'Z', c == '-':
				numeric = false
			default:
				return false
			}
		}
	}
	return !numeric
}

func miniVLESSPublicKey(s string) bool {
	if len(s) != 43 {
		return false
	}
	key, err := base64.RawURLEncoding.DecodeString(s)
	return err == nil && len(key) == 32
}

func miniVLESSShortID(s string) bool {
	if len(s) > 16 || len(s)%2 != 0 {
		return false
	}
	_, err := hex.DecodeString(s)
	return err == nil
}

// miniRealityTLS is the TLS block the App writes for this node in a sing-box document
// (ProfileConfigManager.buildProxyOutbound), in sing-box's JSON shape; mini_vless_singbox.go decodes it with
// sing-box's own option types. No insecure, ALPN or certificate override is ever written: the client hello is the
// browser's own, which also offers the h2 gRPC needs.
type miniRealityTLS struct {
	Enabled    bool   `json:"enabled"`
	ServerName string `json:"server_name"`
	UTLS       struct {
		Enabled     bool   `json:"enabled"`
		Fingerprint string `json:"fingerprint"`
	} `json:"utls"`
	Reality struct {
		Enabled   bool   `json:"enabled"`
		PublicKey string `json:"public_key"`
		ShortID   string `json:"short_id"`
	} `json:"reality"`
}

func miniRealityTLSDocument(o miniVLESSOptions) miniRealityTLS {
	var t miniRealityTLS
	t.Enabled, t.ServerName = true, o.ServerName
	t.UTLS.Enabled, t.UTLS.Fingerprint = true, o.Fingerprint
	t.Reality.Enabled, t.Reality.PublicKey, t.Reality.ShortID = true, o.PublicKey, o.ShortID
	return t
}

// miniVLESSDialer connects one destination at a time through the node. secure runs the REALITY client
// handshake on the protected socket; request writes the VLESS request for a TCP destination and returns the
// stream. The request is flushed before connect returns, so a protocol whose server speaks first is not
// stalled waiting for client data. packet opens the XUDP session of one UDP destination on the secured
// stream (its request goes out with the first datagram); without it UDP is refused. tail marks a transport that
// cannot pass on the end of an upload. Trojan, VMess and Shadowsocks use the same dialer with their own hooks.
type miniVLESSDialer struct {
	endpoint string
	dial     miniVLESSDialFunc
	secure   func(context.Context, net.Conn) (net.Conn, error)
	request  func(net.Conn, string) (net.Conn, error)
	packet   func(net.Conn, string) (net.Conn, error)
	timeout  time.Duration
	tail     bool
}

func newMiniVLESSDialer(o miniVLESSOptions, dial miniVLESSDialFunc, secure func(context.Context, net.Conn) (net.Conn, error),
	request func(net.Conn, string) (net.Conn, error)) (*miniVLESSDialer, error) {
	if err := checkMiniVLESS(o); err != nil {
		return nil, err
	}
	if dial == nil || secure == nil || request == nil {
		return nil, errMiniVLESSConfig
	}
	return &miniVLESSDialer{endpoint: miniServer{Host: o.Host, Endpoint: o.Endpoint}.String(), dial: dial, secure: secure, request: request, timeout: miniVLESSDialTimeout}, nil
}

// connect is the mini-box proxy DialFunc. Every failure closes the socket it opened; nothing falls back to
// another protocol, to plain TLS or to a direct connection.
func (d *miniVLESSDialer) connect(ctx context.Context, network, address string) (net.Conn, error) {
	open := d.request
	switch network {
	case "tcp":
	case "udp":
		if d.packet == nil {
			return nil, errMiniVLESSUDP
		}
		open = d.packet
	default:
		return nil, errMiniVLESSTarget
	}
	target, err := miniVLESSTarget(address)
	if err != nil {
		return nil, err
	}
	ctx, cancel := context.WithTimeout(ctx, d.timeout)
	defer cancel()
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	raw, err := d.dial(ctx, "tcp", d.endpoint)
	if raw == nil || err != nil {
		if raw != nil {
			_ = raw.Close()
		}
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		return nil, errMiniVLESSDial
	}
	deadline, _ := ctx.Deadline()
	// A cancelled or expired dial closes the socket, which ends a handshake blocked on it.
	stop := context.AfterFunc(ctx, func() { _ = raw.Close() })
	failure := errMiniVLESSHandshake
	var stream net.Conn
	if err = raw.SetDeadline(deadline); err == nil {
		var secure net.Conn
		if secure, err = d.secure(ctx, raw); err == nil && secure == nil {
			err = errMiniVLESSHandshake
		}
		if err == nil {
			failure = errMiniVLESSIO
			if stream, err = open(secure, target); err == nil && stream == nil {
				err = errMiniVLESSIO
			}
		}
	}
	if err == nil {
		err = raw.SetDeadline(time.Time{})
	}
	if !stop() {
		// The context ended first; its callback has closed the socket.
		return nil, ctx.Err()
	}
	if err != nil || ctx.Err() != nil {
		_ = raw.Close()
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		if !time.Now().Before(deadline) {
			return nil, context.DeadlineExceeded
		}
		return nil, failure
	}
	if network == "udp" {
		return newMiniVLESSDatagram(stream, raw, target), nil
	}
	s := &miniVLESSStream{Conn: stream, raw: raw}
	if d.tail {
		return &miniTailStream{miniVLESSStream: s}, nil
	}
	return s, nil
}

// miniVLESSTarget checks the destination the engine asks for: a literal address, or a host name the engine
// leaves to the adapter. The port is never 0.
func miniVLESSTarget(address string) (string, error) {
	host, rawPort, err := net.SplitHostPort(address)
	if err != nil || host == "" {
		return "", errMiniVLESSTarget
	}
	port, err := strconv.ParseUint(rawPort, 10, 16)
	if err != nil || port == 0 {
		return "", errMiniVLESSTarget
	}
	if ip, err := netip.ParseAddr(host); err == nil {
		if ip.Zone() != "" {
			return "", errMiniVLESSTarget
		}
		return netip.AddrPortFrom(ip.Unmap(), uint16(port)).String(), nil
	}
	if len(host) > 253 || strings.ContainsAny(host, "%/@\\?# :\r\n\t\x00") {
		return "", errMiniVLESSTarget
	}
	return net.JoinHostPort(host, strconv.FormatUint(port, 10)), nil
}

// miniVLESSStream is one proxied TCP stream. Abort drops the protected socket without a TLS close alert: the
// engine uses it when the network the stream ran on is retired or the engine stops.
type miniVLESSStream struct {
	net.Conn
	raw net.Conn
}

func (s *miniVLESSStream) Abort() error { return s.raw.Close() }

func (s *miniVLESSStream) CloseWrite() error {
	if c, ok := s.Conn.(interface{ CloseWrite() error }); ok {
		return miniVLESSClean(c.CloseWrite())
	}
	return errors.ErrUnsupported
}

func (s *miniVLESSStream) Read(p []byte) (int, error) {
	n, err := s.Conn.Read(p)
	return n, miniVLESSClean(err)
}
func (s *miniVLESSStream) Write(p []byte) (int, error) {
	n, err := s.Conn.Write(p)
	return n, miniVLESSClean(err)
}

// Close ends the stream and makes sure the socket under it is closed too.
func (s *miniVLESSStream) Close() error {
	err := s.Conn.Close()
	_ = s.raw.Close()
	return miniVLESSClean(err)
}

func (s *miniVLESSStream) SetDeadline(t time.Time) error {
	return miniVLESSClean(s.Conn.SetDeadline(t))
}

func (s *miniVLESSStream) SetReadDeadline(t time.Time) error {
	return miniVLESSClean(s.Conn.SetReadDeadline(t))
}

func (s *miniVLESSStream) SetWriteDeadline(t time.Time) error {
	return miniVLESSClean(s.Conn.SetWriteDeadline(t))
}

// miniVLESSPacketReader is the source-reporting read of an XUDP session.
type miniVLESSPacketReader interface {
	ReadFrom([]byte) (int, net.Addr, error)
}

// miniVLESSDatagram is one connected UDP flow over its own XUDP session, as mini-box's UDP relay expects it:
// each Write sends one datagram to the flow's destination, each Read returns one datagram from it. Readers
// and writers are serialized separately so no datagram is split or interleaved. XUDP is full cone, so the
// session may report datagrams from other addresses: those are dropped and counted, never passed on as
// coming from the destination. A name destination takes the first address that answers on its port as its
// peer, like the Trojan adapter. After Abort or Close nothing more is delivered, including datagrams the
// session had already buffered.
type miniVLESSDatagram struct {
	conn            net.Conn
	raw             net.Conn
	target          string
	peer            netip.AddrPort // the destination; for a name, the first address that answered
	readMu, writeMu sync.Mutex
	failed          atomic.Bool
	foreign         atomic.Uint64
}

func newMiniVLESSDatagram(conn, raw net.Conn, target string) *miniVLESSDatagram {
	d := &miniVLESSDatagram{conn: conn, raw: raw, target: target}
	if ap, err := netip.ParseAddrPort(target); err == nil {
		d.peer = ap
	}
	return d
}

func (d *miniVLESSDatagram) Read(p []byte) (int, error) {
	d.readMu.Lock()
	defer d.readMu.Unlock()
	from, reportsSource := d.conn.(miniVLESSPacketReader)
	for {
		if d.failed.Load() {
			return 0, net.ErrClosed
		}
		var n int
		var src net.Addr
		var err error
		if reportsSource {
			n, src, err = from.ReadFrom(p)
		} else {
			n, err = d.conn.Read(p) // a session bound to the destination reports no other source
		}
		if d.failed.Load() {
			return 0, net.ErrClosed
		}
		if err != nil {
			return 0, miniVLESSClean(err)
		}
		if !reportsSource || d.accept(src) {
			return n, nil
		}
		d.foreign.Add(1)
	}
}

// accept runs under readMu.
func (d *miniVLESSDatagram) accept(src net.Addr) bool {
	if src == nil {
		return false
	}
	// Avoid formatting and parsing an IP on every datagram. AddrPort truncates
	// out-of-range ports and can lose a zone on IPv4, so keep those on the text path.
	var ap netip.AddrPort
	if udp, ok := src.(*net.UDPAddr); ok && udp != nil && udp.Zone == "" && uint(udp.Port) <= 65535 {
		ap = udp.AddrPort()
	}
	if !ap.IsValid() {
		source := src.String()
		var err error
		ap, err = netip.ParseAddrPort(source)
		if err != nil {
			// Reported by name: only the destination's own name and port, before any address answered.
			return !d.peer.IsValid() && strings.EqualFold(source, d.target)
		}
	}
	ap = netip.AddrPortFrom(ap.Addr().Unmap(), ap.Port())
	if d.peer.IsValid() {
		return ap == d.peer
	}
	_, port, _ := net.SplitHostPort(d.target)
	if strconv.FormatUint(uint64(ap.Port()), 10) != port {
		return false
	}
	d.peer = ap
	return true
}

func (d *miniVLESSDatagram) Write(p []byte) (int, error) {
	if len(p) > miniVLESSMaxDatagram {
		return 0, errMiniVLESSDatagram
	}
	d.writeMu.Lock()
	defer d.writeMu.Unlock()
	if d.failed.Load() {
		return 0, net.ErrClosed
	}
	n, err := d.conn.Write(p)
	if err == nil && n != len(p) {
		err = io.ErrShortWrite
	}
	if err != nil {
		// A partial frame has no resynchronization point: the flow ends.
		_ = d.Abort()
		return 0, miniVLESSClean(err)
	}
	return len(p), nil
}

// Abort drops the protected socket without a close alert: the network the flow ran on is gone.
func (d *miniVLESSDatagram) Abort() error {
	if d.failed.Swap(true) {
		// A Close under way may be waiting to say goodbye on a path that is gone. This frees it.
		_ = d.raw.Close()
		return nil
	}
	return d.raw.Close()
}

// Close ends the session and makes sure the socket under it is closed too.
func (d *miniVLESSDatagram) Close() error {
	d.failed.Store(true)
	err := d.conn.Close()
	_ = d.raw.Close()
	return miniVLESSClean(err)
}

func (d *miniVLESSDatagram) LocalAddr() net.Addr  { return d.conn.LocalAddr() }
func (d *miniVLESSDatagram) RemoteAddr() net.Addr { return d.conn.RemoteAddr() }

func (d *miniVLESSDatagram) SetDeadline(t time.Time) error {
	return miniVLESSClean(d.conn.SetDeadline(t))
}

func (d *miniVLESSDatagram) SetReadDeadline(t time.Time) error {
	return miniVLESSClean(d.conn.SetReadDeadline(t))
}

func (d *miniVLESSDatagram) SetWriteDeadline(t time.Time) error {
	return miniVLESSClean(d.conn.SetWriteDeadline(t))
}

// dropped counts the datagrams from other addresses that were not delivered.
func (d *miniVLESSDatagram) dropped() uint64 { return d.foreign.Load() }

// Never pass on node names, credentials or library error strings.
func miniVLESSClean(err error) error {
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
	case errors.Is(err, errors.ErrUnsupported):
		return errors.ErrUnsupported // not a failure: the relay lets the reply finish (minitun forward)
	default:
		return errMiniVLESSIO
	}
}
