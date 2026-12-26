//go:build singbox

package engine

import (
	"context"
	"net"
	"sync"
	"syscall"
	"time"

	minibox "linkflow.local/mini-box"
)

// watch is dial for one node of mini-box, with a watch on its TCP connections.
func (n *tcpLines) watch(dial minibox.DialFunc) minibox.DialFunc {
	return func(ctx context.Context, network, address string) (net.Conn, error) {
		conn, err := dial(ctx, network, address)
		socket, ok := conn.(*net.TCPConn)
		if err != nil || !ok {
			return conn, err
		}
		if l := n.add(socket); l != nil {
			return &miniLineConn{Conn: conn, conn: socket, line: l}, nil
		}
		return conn, nil
	}
}

// lookups is connect for that node. mini-box asks again what it had asked on a connection to a resolver that this side
// closed, even if the connection was only being made. One that ends because the one to the node was lost counts as such.
func (n *tcpLines) lookups(connect minibox.DialFunc) minibox.DialFunc {
	return func(ctx context.Context, network, address string) (net.Conn, error) {
		if !minibox.IsLookup(ctx) {
			return connect(ctx, network, address)
		}
		since := time.Now()
		conn, err := connect(ctx, network, address)
		if err != nil {
			return conn, err
		}
		return &miniLookupLine{Conn: conn, lookupOnLine: lookupOnLine{node: n, since: since}}, nil
	}
}

type miniLookupLine struct {
	net.Conn
	lookupOnLine
}

func (c *miniLookupLine) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	if n > 0 {
		c.heard.Store(true)
	}
	if err != nil && c.lost(err) {
		err = net.ErrClosed
	}
	return n, err
}

// Abort is the adapter's, for a network that is gone.
func (c *miniLookupLine) Abort() error {
	if a, ok := c.Conn.(interface{ Abort() error }); ok {
		return a.Abort()
	}
	return c.Conn.Close()
}

// miniLineConn is one connection. It has no more methods than its users need: none may pass the watch by.
type miniLineConn struct {
	net.Conn // the same; for the addresses and deadlines
	conn     *net.TCPConn
	line     *tcpLine
	once     sync.Once
}

func (c *miniLineConn) Read(p []byte) (int, error) {
	n, err := c.conn.Read(p)
	if n > 0 {
		c.line.received()
	}
	return n, c.reason(err)
}

func (c *miniLineConn) Write(p []byte) (int, error) {
	n, err := c.conn.Write(p)
	if n > 0 {
		c.line.sent()
	}
	return n, c.reason(err)
}

// reason: a connection that was given up here was not closed by its user.
func (c *miniLineConn) reason(err error) error {
	if err != nil && c.line.gaveUp.Load() {
		return syscall.ETIMEDOUT
	}
	return err
}

func (c *miniLineConn) CloseWrite() error { return c.conn.CloseWrite() }

func (c *miniLineConn) Close() error {
	c.once.Do(c.line.closed)
	return c.conn.Close()
}
