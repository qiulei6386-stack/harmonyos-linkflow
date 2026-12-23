//go:build singbox

package engine

import (
	"context"
	"net"
	"sync"
	"time"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/adapter/outbound"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/protocol/anytls"
	"github.com/sagernet/sing-box/protocol/shadowsocks"
	"github.com/sagernet/sing-box/protocol/trojan"
	"github.com/sagernet/sing-box/protocol/vless"
	"github.com/sagernet/sing-box/protocol/vmess"
	"github.com/sagernet/sing/common"
	"github.com/sagernet/sing/common/bufio"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	"github.com/sagernet/sing/service"
)

// registerTCPOutbounds registers sing-box's nodes over TCP with a watch on their connections, see tcpLines.
func registerTCPOutbounds(out *outbound.Registry) {
	registerTCP(out, C.TypeTrojan, trojan.NewOutbound, func(o *trojan.Outbound, n *tcpLines) adapter.Outbound { return watchedTrojan{o, n} })
	registerTCP(out, C.TypeVLESS, vless.NewOutbound, func(o *vless.Outbound, n *tcpLines) adapter.Outbound { return watchedVLESS{o, n} })
	registerTCP(out, C.TypeVMess, vmess.NewOutbound, func(o *vmess.Outbound, n *tcpLines) adapter.Outbound { return watchedVMess{o, n} })
	registerTCP(out, C.TypeShadowsocks, shadowsocks.NewOutbound, func(o *shadowsocks.Outbound, n *tcpLines) adapter.Outbound { return watchedShadowsocks{o, n} })
	registerTCP(out, C.TypeAnyTLS, anytls.NewOutbound, func(o *anytls.Outbound, n *tcpLines) adapter.Outbound { return watchedAnyTLS{o, n} })
}

func registerTCP[Options any, Node adapter.Outbound](registry *outbound.Registry, kind string, open outbound.ConstructorFunc[Options],
	watched func(Node, *tcpLines) adapter.Outbound) {
	outbound.Register(registry, kind, func(ctx context.Context, router adapter.Router, logger log.ContextLogger, tag string, options Options) (adapter.Outbound, error) {
		n := newTCPLines(miniProtectedDial)
		manager := service.FromContext[adapter.ConnectionManager](ctx)
		ctx = service.ContextWith[adapter.ConnectionManager](service.ExtendContext(ctx), lineWatch{manager, n})
		o, err := open(ctx, router, logger, tag, options)
		if err != nil {
			return nil, err
		}
		return watched(o.(Node), n), nil
	})
}

// The nodes are sing-box's own, except that they know a lookup when they carry one.
type (
	watchedTrojan struct {
		*trojan.Outbound
		lines *tcpLines
	}
	watchedVLESS struct {
		*vless.Outbound
		lines *tcpLines
	}
	watchedVMess struct {
		*vmess.Outbound
		lines *tcpLines
	}
	watchedShadowsocks struct {
		*shadowsocks.Outbound
		lines *tcpLines
	}
	watchedAnyTLS struct {
		*anytls.Outbound
		lines *tcpLines
	}
)

func (o watchedTrojan) DialContext(ctx context.Context, network string, to M.Socksaddr) (net.Conn, error) {
	return o.lines.lookup(ctx, o.Outbound, network, to)
}

func (o watchedVLESS) DialContext(ctx context.Context, network string, to M.Socksaddr) (net.Conn, error) {
	return o.lines.lookup(ctx, o.Outbound, network, to)
}

func (o watchedVMess) DialContext(ctx context.Context, network string, to M.Socksaddr) (net.Conn, error) {
	return o.lines.lookup(ctx, o.Outbound, network, to)
}

func (o watchedShadowsocks) DialContext(ctx context.Context, network string, to M.Socksaddr) (net.Conn, error) {
	return o.lines.lookup(ctx, o.Outbound, network, to)
}

func (o watchedAnyTLS) DialContext(ctx context.Context, network string, to M.Socksaddr) (net.Conn, error) {
	return o.lines.lookup(ctx, o.Outbound, network, to)
}

func (n *tcpLines) lookup(ctx context.Context, node N.Dialer, network string, to M.Socksaddr) (net.Conn, error) {
	since := time.Now()
	conn, err := node.DialContext(ctx, network, to)
	if tag, lookup := adapter.DNSTransportTagFromContext(ctx); err == nil && lookup && tag != "" {
		return &lookupLine{conn, n, since}, nil
	}
	return conn, err
}

// lookupLine is a connection to a resolver. If it ends after the node has lost a connection, that was probably the one it
// used, and what was asked on it is asked again (registerResolvers).
type lookupLine struct {
	net.Conn
	node  *tcpLines
	since time.Time
}

func (c *lookupLine) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	if err != nil && c.node.lost.Load() > c.since.UnixNano() {
		err = errLookupGivenUp
	}
	return n, err
}

// lineWatch hands sing-box's dialer its sockets back with a watch on them. Everything else is sing-box's own.
type lineWatch struct {
	adapter.ConnectionManager
	node *tcpLines
}

func (w lineWatch) TrackConn(conn net.Conn) net.Conn {
	tracked := w.ConnectionManager.TrackConn(conn)
	socket, ok := common.Cast[*net.TCPConn](conn)
	if !ok {
		return tracked
	}
	l := w.node.add(socket)
	if l == nil {
		return tracked
	}
	return bufio.NewCounterConn(&lineConn{Conn: tracked, line: l},
		[]N.CountFunc{func(int64) { l.received() }}, []N.CountFunc{func(int64) { l.sent() }})
}

// lineConn is found under the counters, and the socket under it: sing-box keeps its fast paths.
type lineConn struct {
	net.Conn
	line *tcpLine
	once sync.Once
}

func (c *lineConn) Upstream() any           { return c.Conn }
func (c *lineConn) ReaderReplaceable() bool { return true }
func (c *lineConn) WriterReplaceable() bool { return true }

func (c *lineConn) Close() error {
	c.once.Do(c.line.closed)
	return c.Conn.Close()
}
