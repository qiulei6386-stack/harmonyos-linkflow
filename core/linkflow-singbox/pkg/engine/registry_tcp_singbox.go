//go:build singbox

package engine

import (
	"context"
	"errors"
	"io"
	"net"
	"sync"
	"sync/atomic"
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
	"github.com/sagernet/sing/common/uot"
	"github.com/sagernet/sing/service"
)

// registerTCPOutbounds registers sing-box's nodes over TCP with a watch on their connections, see tcpLines.
func registerTCPOutbounds(out *outbound.Registry) {
	registerTCP(out, C.TypeTrojan, trojan.NewOutbound, func(o *trojan.Outbound, n *tcpLines) adapter.Outbound { return watchedTrojan{o, nodeLines{n}} })
	registerTCP(out, C.TypeVLESS, vless.NewOutbound, func(o *vless.Outbound, n *tcpLines) adapter.Outbound { return watchedVLESS{o, nodeLines{n}} })
	registerTCP(out, C.TypeVMess, vmess.NewOutbound, func(o *vmess.Outbound, n *tcpLines) adapter.Outbound { return watchedVMess{o, nodeLines{n}} })
	registerTCP(out, C.TypeShadowsocks, shadowsocks.NewOutbound, func(o *shadowsocks.Outbound, n *tcpLines) adapter.Outbound {
		return watchedShadowsocks{o, nodeLines{n}}
	})
	registerTCP(out, C.TypeAnyTLS, anytls.NewOutbound, func(o *anytls.Outbound, n *tcpLines) adapter.Outbound { return &watchedAnyTLS{o, nodeLines{n}, nil} })
}

func registerTCP[Options any, Node adapter.Outbound](registry *outbound.Registry, kind string, open outbound.ConstructorFunc[Options],
	watched func(Node, *tcpLines) adapter.Outbound) {
	outbound.Register(registry, kind, func(ctx context.Context, router adapter.Router, logger log.ContextLogger, tag string, options Options) (adapter.Outbound, error) {
		n := newTCPLines(miniProtectedDial)
		n.kept = kind == C.TypeAnyTLS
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
		nodeLines
	}
	watchedVLESS struct {
		*vless.Outbound
		nodeLines
	}
	watchedVMess struct {
		*vmess.Outbound
		nodeLines
	}
	watchedShadowsocks struct {
		*shadowsocks.Outbound
		nodeLines
	}
	// watchedAnyTLS starts when it is first used. From then on the library looks for unused connections every 30 seconds,
	// whether or not it has any, and a backup may never be used.
	watchedAnyTLS struct {
		*anytls.Outbound
		nodeLines
		begin func() error
	}
)

func (o *watchedAnyTLS) Start(stage adapter.StartStage, scope *adapter.Scope) error {
	if stage != adapter.StartStateInitialize {
		return o.Outbound.Start(stage, scope)
	}
	o.begin = sync.OnceValue(func() error {
		if err := o.Outbound.Start(stage, scope); err != nil || scope.Context().Err() == nil {
			return err
		}
		return errors.Join(net.ErrClosed, scope.Close()) // the core has ended meanwhile
	})
	return nil
}

type nodeLines struct{ lines *tcpLines }

func (n nodeLines) place() nodePlace { return n.lines }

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

func (o *watchedAnyTLS) DialContext(ctx context.Context, network string, to M.Socksaddr) (net.Conn, error) {
	if err := o.begin(); err != nil {
		return nil, err
	}
	return o.lines.lookup(ctx, anyTLSRequests{o.Outbound, o.lines}, network, to)
}

func (o *watchedAnyTLS) ListenPacket(ctx context.Context, to M.Socksaddr) (net.PacketConn, error) {
	if err := o.begin(); err != nil {
		return nil, err
	}
	return anyTLSRequests{o.Outbound, o.lines}.ListenPacket(ctx, to)
}

// anyTLSRequests notes which of the node's connections carry a request, and which only wait for the next one.
type anyTLSRequests struct {
	*anytls.Outbound
	lines *tcpLines
}

func (o anyTLSRequests) DialContext(ctx context.Context, network string, to M.Socksaddr) (net.Conn, error) {
	since := time.Now()
	conn, err := openAnyTLS(ctx, o.lines, func() (net.Conn, error) { return o.Outbound.DialContext(ctx, network, to) })
	if err != nil {
		return nil, err
	}
	line := o.lines.carries(conn)
	if packets, ok := conn.(*uot.Conn); ok && line != nil {
		return &anyTLSPackets{Conn: packets, line: line}, nil
	} else if line != nil {
		return &anyTLSRequest{Conn: conn, line: line, since: since}, nil
	}
	return conn, nil
}

func (o anyTLSRequests) ListenPacket(ctx context.Context, to M.Socksaddr) (net.PacketConn, error) {
	conn, err := openAnyTLS(ctx, o.lines, func() (net.PacketConn, error) { return o.Outbound.ListenPacket(ctx, to) })
	if packets, ok := conn.(*uot.Conn); ok && err == nil {
		if line := o.lines.carries(packets); line != nil {
			return &anyTLSPackets{Conn: packets, line: line}, nil
		}
	}
	return conn, err
}

// openAnyTLS opens a request, and not on a connection that has been waiting for it if the node has just fallen silent. The
// library may not know yet of one that was dropped, and comes upon it.
func openAnyTLS[T any](ctx context.Context, lines *tcpLines, open func() (T, error)) (conn T, err error) {
	if silent := lines.silent(); silent > 0 {
		lines.dropSpares(time.Now().Add(-silent))
	}
	for range 32 {
		conn, err = open()
		if err == nil || !errors.Is(err, net.ErrClosed) && !errors.Is(err, io.ErrClosedPipe) || ctx.Err() != nil {
			break
		}
	}
	return conn, err
}

type anyTLSRequest struct {
	net.Conn
	line  *tcpLine
	since time.Time
	heard atomic.Bool
	once  sync.Once
}

func (r *anyTLSRequest) Read(p []byte) (int, error) {
	n, err := r.Conn.Read(p)
	if n > 0 {
		r.heard.Store(true)
	}
	if err != nil && !r.heard.Load() && time.Since(r.since) >= anyTLSPatience {
		r.line.node.dropSpares(r.since) // before anybody can ask again
	}
	return n, err
}

func (r *anyTLSRequest) Close() error {
	err := r.Conn.Close()
	r.once.Do(r.line.leaves)
	return err
}

// anyTLSPackets is a request for UDP. It has all the ways to pass packets on that sing-box looks for.
type anyTLSPackets struct {
	*uot.Conn
	line *tcpLine
	once sync.Once
}

func (r *anyTLSPackets) Close() error {
	err := r.Conn.Close()
	r.once.Do(r.line.leaves)
	return err
}

func (n *tcpLines) lookup(ctx context.Context, node adapter.Outbound, network string, to M.Socksaddr) (net.Conn, error) {
	since := time.Now()
	conn, err := node.DialContext(ctx, network, to)
	if tag, lookup := adapter.DNSTransportTagFromContext(ctx); err == nil && lookup && tag != "" {
		return &lookupLine{Conn: endsBelow(node, conn), lookupOnLine: lookupOnLine{node: n, since: since}}, nil
	}
	return conn, err
}

// endsBelow is for lookups and checks, which end whatever their reader is doing: closing a connection of VMess or Shadowsocks
// closes what carries it, for the reason miniEarlyStream has. The connections of applications are sing-box's own to close.
func endsBelow(node adapter.Outbound, conn net.Conn) net.Conn {
	if kind := node.Type(); kind == C.TypeVMess || kind == C.TypeShadowsocks {
		if c, ok := conn.(common.WithUpstream); ok {
			if carrier, ok := c.Upstream().(net.Conn); ok {
				return carriedConn{conn, carrier}
			}
		}
	}
	return conn
}

type carriedConn struct {
	net.Conn
	carrier net.Conn
}

func (c carriedConn) Close() error { return c.carrier.Close() }

// lookupLine is a connection to a resolver. If it ends because the one to the node was lost, what was asked on it is asked
// again (registerResolvers).
type lookupLine struct {
	net.Conn
	lookupOnLine
}

func (c *lookupLine) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	if n > 0 {
		c.heard.Store(true)
	}
	if err != nil && c.lost(err) {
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
