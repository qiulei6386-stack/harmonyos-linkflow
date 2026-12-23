//go:build singbox

package engine

import (
	"bufio"
	"context"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/http"
	"net/http/httptrace"
	"net/url"
	"os"
	"sync"
	"sync/atomic"
	"time"

	"github.com/sagernet/sing/common/buf"
	M "github.com/sagernet/sing/common/metadata"
	"github.com/sagernet/sing/common/varbin"
	"golang.org/x/net/http2"
)

const (
	// The most one flow holds for an application that does not read. sing-box's own gRPC client leaves HTTP/2's 4 MiB
	// in place, for every such flow, in a process the system ends when memory is short.
	miniGRPCWindow = 1 << 20
	// The most payload in one message. The relay writes no more at a time.
	miniGRPCMessage = 32 << 10
	// How long a goodbye may wait for a node that takes nothing any more.
	miniGRPCGoodbye = 5 * time.Second
)

var errMiniGRPC = errors.New("grpc: unusable answer")

// miniGRPCTransport carries VLESS inside a gRPC call, over the connection mini-box has dialed and secured: one flow, one
// connection, one call. HTTP/2 is golang.org/x/net's. The request and the messages are those of sing-box's client
// (transport/v2raygrpclite), which is not used because it has no deadlines, no half-close and no limit on memory. It
// sends no pings and keeps nothing between flows; a server's ping is answered.
type miniGRPCTransport struct {
	client *http2.Transport
	url    *url.URL
	host   string
}

// newMiniGRPCTransport returns nil for a node without gRPC.
func newMiniGRPCTransport(serverName string, port uint16, o miniGRPC) (*miniGRPCTransport, error) {
	if !o.On {
		return nil, nil
	}
	client, err := http2.ConfigureTransports(&http.Transport{
		DisableKeepAlives: true, // the connection ends with its call
		HTTP2:             &http.HTTP2Config{MaxReceiveBufferPerStream: miniGRPCWindow, MaxReceiveBufferPerConnection: miniGRPCWindow},
	})
	if err != nil {
		return nil, err
	}
	client.DisableCompression = true
	host := M.ParseSocksaddrHostPort(serverName, port).String()
	return &miniGRPCTransport{client: client, host: host, url: &url.URL{Scheme: "https", Host: host, Path: "/" + o.Service + "/Tun"}}, nil
}

// over opens the call on conn, or returns conn itself for a node without gRPC. It does not wait for the server's answer,
// which comes with the first reply.
func (g *miniGRPCTransport) over(conn net.Conn) (net.Conn, error) {
	if g == nil {
		return conn, nil
	}
	session, err := g.client.NewClientConn(conn)
	if err != nil {
		return nil, err
	}
	upload, body := io.Pipe()
	ctx, cancel := context.WithCancel(context.Background())
	c := &miniGRPCConn{under: conn, body: body, cancel: cancel, answered: make(chan struct{}), sent: make(chan struct{})}
	c.reads.end = func() { _ = conn.Close() }
	c.writes.end = c.reads.end
	c.flushed = sync.OnceFunc(func() { close(c.sent) })
	request := (&http.Request{
		Method: http.MethodPost, URL: g.url, Host: g.host, Body: upload,
		Header: http.Header{"Content-Type": {"application/grpc"}, "User-Agent": {"grpc-go/1.48.0"}, "Te": {"trailers"}},
	}).WithContext(httptrace.WithClientTrace(ctx, &httptrace.ClientTrace{WroteRequest: func(httptrace.WroteRequestInfo) { c.flushed() }}))
	go c.call(session, request)
	return c, nil
}

// miniGRPCConn is one call as a stream. Each message holds one field of bytes: the stream's next piece.
type miniGRPCConn struct {
	under  net.Conn // the TLS connection
	body   *io.PipeWriter
	cancel context.CancelFunc

	answered chan struct{} // closed with the server's answer; the next three are set before
	refused  error
	response *http.Response
	messages *bufio.Reader

	left          uint64        // of the current message; the reader's own
	sent          chan struct{} // closed when the upload is on its way in full, or never will be
	flushed       func()
	closed        atomic.Bool
	reads, writes miniCutoff
}

func (c *miniGRPCConn) call(session *http2.ClientConn, request *http.Request) {
	defer close(c.answered)
	response, err := session.RoundTrip(request)
	if err != nil {
		c.refused = err
		c.flushed()
		return
	}
	if response.StatusCode != http.StatusOK || !miniGRPCFine(response.Header) {
		c.refused = errMiniGRPC
		c.cancel()
		_ = response.Body.Close()
		return
	}
	c.response, c.messages = response, bufio.NewReader(response.Body)
}

// miniGRPCFine: the call has not failed. A server that ends the stream without a status has not said that it did.
func miniGRPCFine(h http.Header) bool {
	status := h.Get("Grpc-Status")
	return status == "" || status == "0"
}

func (c *miniGRPCConn) Read(p []byte) (int, error) {
	if len(p) == 0 {
		return 0, nil
	}
	if err := c.reads.begin(); err != nil {
		return 0, err
	}
	n, err := c.read(p)
	return n, c.outcome(&c.reads, err)
}

func (c *miniGRPCConn) read(p []byte) (int, error) {
	<-c.answered
	if c.refused != nil {
		return 0, c.refused
	}
	for c.left == 0 {
		if err := c.next(); err != nil {
			return 0, err
		}
	}
	n, err := c.messages.Read(p[:min(uint64(len(p)), c.left)])
	c.left -= uint64(n)
	if err == io.EOF {
		err = io.ErrUnexpectedEOF
	}
	return n, err
}

// next reads a message's header. The stream ends cleanly only between two messages, and only if the call did not fail.
func (c *miniGRPCConn) next() error {
	var head [5]byte
	if _, err := io.ReadFull(c.messages, head[:]); err != nil {
		if err == io.EOF && !miniGRPCFine(c.response.Trailer) {
			return errMiniGRPC
		}
		return err
	}
	length := uint64(binary.BigEndian.Uint32(head[1:]))
	if head[0] != 0 {
		return errMiniGRPC // compressed, which was not offered
	}
	if length == 0 {
		return nil // an empty piece
	}
	tag, err := c.messages.ReadByte()
	if err == nil && tag != 0x0a {
		return errMiniGRPC
	}
	var size uint64
	if err == nil {
		size, err = binary.ReadUvarint(c.messages)
	}
	if err == io.EOF {
		return io.ErrUnexpectedEOF
	}
	if err != nil {
		return err
	}
	if size > length || length != 1+uint64(varbin.UvarintLen(size))+size {
		return errMiniGRPC
	}
	c.left = size
	return nil
}

func (c *miniGRPCConn) Write(p []byte) (int, error) {
	if err := c.writes.begin(); err != nil {
		return 0, err
	}
	n, err := 0, error(nil)
	for n < len(p) && err == nil {
		piece := p[n:min(len(p), n+miniGRPCMessage)]
		if err = c.message(piece); err == nil {
			n += len(piece)
		}
	}
	return n, c.outcome(&c.writes, err)
}

// message returns when HTTP/2 has taken the whole message, which it does as fast as the node reads.
func (c *miniGRPCConn) message(p []byte) error {
	size := varbin.UvarintLen(uint64(len(p)))
	b := buf.NewSize(6 + size + len(p))
	defer b.Release()
	head := b.Extend(6 + size)
	head[0], head[5] = 0, 0x0a
	binary.BigEndian.PutUint32(head[1:5], uint32(1+size+len(p)))
	binary.PutUvarint(head[6:], uint64(len(p)))
	if _, err := b.Write(p); err != nil {
		return err
	}
	_, err := c.body.Write(b.Bytes())
	return err
}

// outcome ends a call on one direction and says why it failed, if it did.
func (c *miniGRPCConn) outcome(d *miniCutoff, err error) error {
	switch cut := d.finish(); {
	case err == nil:
		return nil
	case cut:
		return os.ErrDeadlineExceeded
	case c.closed.Load():
		return net.ErrClosed
	}
	return err
}

// CloseWrite ends the upload; the reply still arrives.
func (c *miniGRPCConn) CloseWrite() error { return c.body.Close() }

// Close ends the upload, lets what was written leave, and closes what is under it.
func (c *miniGRPCConn) Close() error {
	if c.closed.Swap(true) {
		return nil
	}
	limit := time.AfterFunc(miniGRPCGoodbye, func() { _ = c.under.Close() })
	defer limit.Stop()
	_ = c.body.Close()
	<-c.sent
	err := c.under.Close()
	c.cancel()
	return err
}

func (c *miniGRPCConn) LocalAddr() net.Addr                { return c.under.LocalAddr() }
func (c *miniGRPCConn) RemoteAddr() net.Addr               { return c.under.RemoteAddr() }
func (c *miniGRPCConn) SetReadDeadline(t time.Time) error  { c.reads.set(t); return nil }
func (c *miniGRPCConn) SetWriteDeadline(t time.Time) error { c.writes.set(t); return nil }
func (c *miniGRPCConn) SetDeadline(t time.Time) error {
	c.reads.set(t)
	c.writes.set(t)
	return nil
}
