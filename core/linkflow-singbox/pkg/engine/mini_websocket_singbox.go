//go:build singbox

package engine

import (
	"context"
	"encoding/json"
	"errors"
	"net"
	"os"
	"sync/atomic"
	"time"

	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-box/transport/v2raywebsocket"
	M "github.com/sagernet/sing/common/metadata"
)

const (
	// The most that travels in the request's header, even when the node takes more: front servers limit headers.
	miniEarlyBytes = 2048
	// How long a goodbye may wait on a path that takes nothing any more.
	miniWebsocketGoodbye = 5 * time.Second
)

// miniWebsocketTransport carries Trojan and VMess inside a WebSocket: sing-box's own client, over the connection
// mini-box has dialed and secured. It sends no pings and keeps nothing between flows; a server's ping is answered.
type miniWebsocketTransport struct {
	server  M.Socksaddr
	options option.V2RayWebsocketOptions
}

// newMiniWebsocketTransport returns nil for a node without a WebSocket.
func newMiniWebsocketTransport(server miniServer, o miniWebsocket) (*miniWebsocketTransport, error) {
	if o.Path == "" {
		return nil, nil
	}
	// The transport block the App gives sing-box for the node, read by sing-box's own option type.
	block := map[string]any{"path": o.Path}
	if o.Host != "" {
		block["headers"] = map[string][]string{"Host": {o.Host}}
	}
	if o.EarlyData > 0 {
		block["max_early_data"] = min(o.EarlyData, miniEarlyBytes)
		block["early_data_header_name"] = o.EarlyHeader
	}
	document, err := json.Marshal(block)
	if err != nil {
		return nil, err
	}
	w := &miniWebsocketTransport{server: M.ParseSocksaddr(server.String())}
	if err := json.Unmarshal(document, &w.options); err != nil {
		return nil, err
	}
	// A path the library cannot use is refused now, not at the first connection.
	if _, err := v2raywebsocket.NewClient(context.Background(), miniHandover{}, w.server, w.options, nil); err != nil {
		return nil, err
	}
	return w, nil
}

// over opens the WebSocket on conn, or returns conn itself for a node without one. With early, and a node that takes
// early data, the request waits for the first bytes and carries them. Datagram flows never ask for it: a read would
// otherwise wait, outside any deadline, for a request that has not left.
func (w *miniWebsocketTransport) over(conn net.Conn, early bool) (net.Conn, error) {
	if w == nil {
		return conn, nil
	}
	options := w.options
	if !early {
		options.MaxEarlyData, options.EarlyDataHeaderName = 0, ""
	}
	client, err := v2raywebsocket.NewClient(context.Background(), miniHandover{conn: miniOwnDeadlines{conn}}, w.server, options, nil)
	if err != nil {
		return nil, err
	}
	// The caller bounds this: its deadline is on the socket, and a cancelled dial closes it.
	stream, err := client.DialContext(context.Background())
	if err != nil {
		return nil, err
	}
	c := &miniWebsocketConn{Conn: stream, under: conn}
	c.waiting.Store(options.MaxEarlyData > 0)
	return c, nil
}

// miniHandover is the dialer the library asks for a connection: it already exists.
type miniHandover struct{ conn net.Conn }

func (h miniHandover) DialContext(context.Context, string, M.Socksaddr) (net.Conn, error) {
	return h.conn, nil
}

func (h miniHandover) ListenPacket(context.Context, M.Socksaddr) (net.PacketConn, error) {
	return nil, errors.ErrUnsupported
}

// miniOwnDeadlines keeps the library's time limits off the connection. It would clear the caller's with its own.
type miniOwnDeadlines struct{ net.Conn }

func (miniOwnDeadlines) SetDeadline(time.Time) error      { return nil }
func (miniOwnDeadlines) SetReadDeadline(time.Time) error  { return nil }
func (miniOwnDeadlines) SetWriteDeadline(time.Time) error { return nil }

// miniWebsocketConn gives the library's connection the deadlines it lacks, those of the connection under it. One that
// passes inside a frame loses the frame's boundary, so that direction stays ended. A WebSocket has no half-close.
type miniWebsocketConn struct {
	net.Conn
	under               net.Conn    // the TLS connection or the socket
	waiting             atomic.Bool // the request has not left yet
	readOver, writeOver atomic.Bool
}

func (c *miniWebsocketConn) Read(p []byte) (int, error) {
	if c.readOver.Load() {
		return 0, os.ErrDeadlineExceeded
	}
	n, err := c.Conn.Read(p)
	if errors.Is(err, os.ErrDeadlineExceeded) {
		c.readOver.Store(true)
	}
	return n, err
}

func (c *miniWebsocketConn) Write(p []byte) (int, error) {
	if c.writeOver.Load() {
		return 0, os.ErrDeadlineExceeded
	}
	if c.waiting.Load() {
		// This write also waits for the server's answer to the request.
		limit := time.AfterFunc(miniVLESSDialTimeout, func() { _ = c.under.Close() })
		defer limit.Stop()
	}
	n, err := c.Conn.Write(p)
	if err == nil {
		c.waiting.Store(false)
	} else if errors.Is(err, os.ErrDeadlineExceeded) {
		c.writeOver.Store(true)
	}
	return n, err
}

// Close says goodbye, then closes what is under it.
func (c *miniWebsocketConn) Close() error {
	limit := time.AfterFunc(miniWebsocketGoodbye, func() { _ = c.under.Close() })
	defer limit.Stop()
	err := c.Conn.Close()
	_ = c.under.Close()
	return err
}

func (c *miniWebsocketConn) LocalAddr() net.Addr                { return c.under.LocalAddr() }
func (c *miniWebsocketConn) RemoteAddr() net.Addr               { return c.under.RemoteAddr() }
func (c *miniWebsocketConn) SetDeadline(t time.Time) error      { return c.under.SetDeadline(t) }
func (c *miniWebsocketConn) SetReadDeadline(t time.Time) error  { return c.under.SetReadDeadline(t) }
func (c *miniWebsocketConn) SetWriteDeadline(t time.Time) error { return c.under.SetWriteDeadline(t) }
