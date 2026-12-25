//go:build singbox

package engine

import (
	"context"
	"crypto/x509"
	"net"
	"net/netip"
	"slices"
	"time"

	minibox "linkflow.local/mini-box"
)

// outbounds builds the adapters of a document's nodes: the one for the primary node, or for whichever of the user's backups
// has taken its place (nodeFailover), and those of the services assigned to a node of their own.
func (l *miniNodeLinks) outbounds(spec miniSpec, roots *x509.CertPool, params StartParams) (proxy minibox.DialFunc, extra map[string]minibox.DialFunc, err error) {
	extra = make(map[string]minibox.DialFunc, len(spec.Exits))
	exits := make([]miniNodeLink, len(spec.Exits))
	for i, x := range spec.Exits {
		if exits[i], err = l.node(x, roots); err != nil {
			return nil, nil, err
		}
		extra[x.Tag] = exits[i].dial
	}
	if len(spec.Backups) == 0 {
		proxy, err = l.outbound(spec.primary(), roots)
		return proxy, extra, err
	}
	o := &miniFailover{resolver: spec.DNS, roots: roots}
	tags := []string{spec.Tag}
	for i, x := range append([]miniExit{spec.primary()}, spec.Backups...) {
		if i > 0 {
			tags = append(tags, x.Tag)
		}
		// A node that some service has to itself is the same node here, with the same connections.
		shared := slices.IndexFunc(spec.Exits, func(e miniExit) bool { e.Tag = x.Tag; return e == x })
		var n miniNodeLink
		if shared >= 0 {
			n = exits[shared]
		} else if n, err = l.node(x, roots); err != nil {
			return nil, nil, err
		}
		o.nodes, o.dedicated = append(o.nodes, n), append(o.dedicated, shared >= 0)
	}
	o.nodeFailover = newNodeFailover(context.Background(), params.Nodes.memoryFor(params.ConfigJSON, tags), o.ask)
	o.turned = o.follow
	for i, n := range o.nodes {
		n.place.onRefusal(func(began time.Time) { o.failed(attempt{node: i, began: began}, false, true, true) })
	}
	l.nodes = o.nodeFailover
	return o.dial, extra, nil
}

func (l *miniNodeLinks) failover() *nodeFailover {
	if l == nil {
		return nil
	}
	return l.nodes
}

type miniFailover struct {
	*nodeFailover
	nodes     []miniNodeLink
	dedicated []bool // a service goes on using it whatever happens
	resolver  netip.AddrPort
	roots     *x509.CertPool
}

func (o *miniFailover) dial(ctx context.Context, network, address string) (net.Conn, error) {
	asked, stream := minibox.IsLookup(ctx), network == "tcp"
	conn, a, err := carry(ctx, o.nodeFailover, asked, stream, func(ctx context.Context, node int) (net.Conn, error) {
		return o.nodes[node].dial(ctx, network, address)
	}, closeLate[net.Conn])
	if err == nil && asked && stream {
		return o.nodeFailover.resolver(conn, a, net.ErrClosed), nil // mini-box asks again then
	}
	return conn, err
}

func (o *miniFailover) ask(ctx context.Context, node int) error {
	conn, err := o.nodes[node].dial(ctx, "tcp", o.resolver.String())
	if err != nil {
		return err
	}
	return checkResolver(ctx, conn, o.resolver.Addr().String(), o.roots)
}

func (o *miniFailover) follow(from, to int) {
	old := o.nodes[from]
	o.nodes[to].place.resume()
	if o.dedicated[from] {
		return
	}
	if old.pool != nil {
		old.pool.moved() // nobody takes up its idle connections any more
	}
	old.place.leave(func(ctx context.Context) error { return o.check(ctx, to) })
}
