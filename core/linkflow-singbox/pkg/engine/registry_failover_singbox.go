//go:build singbox

package engine

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"slices"
	"strings"
	"time"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/adapter/outbound"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing/common/json"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	"github.com/sagernet/sing/service"
)

// singBoxFailover is the exit for the node in use when the user has named backups (nodeFailover). The document has it in
// the place of the node, and the nodes beside it.
//
// It is no group of sing-box's: the router looks inside those and calls the node itself, and nobody would learn how that
// went. A group that tests its nodes would do so all night.
type singBoxFailover struct {
	outbound.Adapter
	*nodeFailover
	manager   adapter.OutboundManager
	dedicated map[string]M.Socksaddr // nodes that services have to themselves are among these
	nodes     []adapter.Outbound
}

type failoverOptions struct {
	Outbounds []string `json:"outbounds"` // the selected node first, then the backups in the user's order
}

func registerFailover(registry *outbound.Registry) {
	outbound.Register(registry, failoverType, func(ctx context.Context, _ adapter.Router, _ log.ContextLogger, tag string, options failoverOptions) (adapter.Outbound, error) {
		p, ok := service.FromContext[adapter.PlatformInterface](ctx).(*ohosPlatformAdapter)
		if n := len(options.Outbounds); !ok || n < 2 || n > maxFailoverNodes {
			return nil, fmt.Errorf("a failover between %d nodes", n)
		}
		o := &singBoxFailover{
			Adapter: outbound.NewAdapter(failoverType, tag, []string{N.NetworkTCP, N.NetworkUDP}, options.Outbounds),
			manager: service.FromContext[adapter.OutboundManager](ctx), dedicated: p.behind,
		}
		core := ctx // whoever has a node checked need not know its certificates
		o.nodeFailover = newNodeFailover(core, p.nodes.memoryFor(p.document, options.Outbounds), func(ctx context.Context, node int) error {
			resolver := p.behind[tag]
			conn, err := o.nodes[node].DialContext(ctx, N.NetworkTCP, resolver)
			if err != nil {
				return err
			}
			return checkResolver(ctx, endsBelow(o.nodes[node], conn), resolver.AddrString(), adapter.RootPoolFromContext(core))
		})
		o.turned = o.follow
		p.failover = o.nodeFailover
		return o, nil
	})
}

// readDocument reads what the App has written. A backup is no reason not to connect: one that cannot be read becomes one that
// cannot be built, for withBackups.
func readDocument(ctx context.Context, document string) (option.Options, error) {
	options, err := json.UnmarshalExtendedContext[option.Options](ctx, []byte(document))
	if err == nil || !strings.Contains(document, `"`+failoverType+`"`) {
		return options, err
	}
	var all map[string]json.RawMessage
	var list []json.RawMessage
	if json.Unmarshal([]byte(document), &all) != nil || json.Unmarshal(all["outbounds"], &list) != nil {
		return options, err
	}
	type entry struct {
		Type      string   `json:"type"`
		Tag       string   `json:"tag"`
		Outbounds []string `json:"outbounds,omitempty"`
	}
	entries, backups := make([]entry, len(list)), map[string]bool{}
	for i, raw := range list {
		if _ = json.Unmarshal(raw, &entries[i]); entries[i].Type == failoverType && len(entries[i].Outbounds) > 0 {
			for _, tag := range entries[i].Outbounds[1:] {
				backups[tag] = true
			}
		}
	}
	var unread []string
	for i, raw := range list {
		if tag := entries[i].Tag; backups[tag] {
			if _, bad := json.UnmarshalExtendedContext[option.Outbound](ctx, raw); bad != nil {
				list[i], _ = json.Marshal(entry{Type: failoverType, Tag: tag}) // between no nodes
				unread = append(unread, tag)
			}
		}
	}
	all["outbounds"], _ = json.Marshal(list)
	text, _ := json.Marshal(all)
	others, bad := json.UnmarshalExtendedContext[option.Options](ctx, text)
	dedicated := resolversBehind(others)
	if bad != nil || slices.ContainsFunc(unread, func(tag string) bool { return dedicated[tag].IsValid() }) {
		return options, err
	}
	return others, nil
}

// withBackups has a backup that cannot be built refuse what is asked of it: the node the user selected is there, and so are
// the other backups.
func withBackups(ctx context.Context, options option.Options, dedicated map[string]M.Socksaddr) context.Context {
	backups := map[string]bool{}
	for _, o := range options.Outbounds {
		if group, ok := o.Options.(*failoverOptions); ok {
			for i, tag := range group.Outbounds {
				if i > 0 && !dedicated[tag].IsValid() {
					backups[tag] = true
				}
			}
		}
	}
	if len(backups) == 0 {
		return ctx
	}
	return service.ContextWith[adapter.OutboundRegistry](ctx, backupRegistry{service.FromContext[adapter.OutboundRegistry](ctx), backups})
}

type backupRegistry struct {
	adapter.OutboundRegistry
	backups map[string]bool
}

func (r backupRegistry) CreateOutbound(ctx context.Context, router adapter.Router, logger log.ContextLogger, tag, kind string, options any) (adapter.Outbound, error) {
	node, err := r.OutboundRegistry.CreateOutbound(ctx, router, logger, tag, kind, options)
	if err != nil && r.backups[tag] {
		return &unusableNode{outbound.NewAdapter("unusable", tag, []string{N.NetworkTCP, N.NetworkUDP}, nil), err}, nil
	}
	return node, err
}

type unusableNode struct {
	outbound.Adapter
	reason error
}

func (n *unusableNode) DialContext(context.Context, string, M.Socksaddr) (net.Conn, error) {
	return nil, n.reason
}

func (n *unusableNode) ListenPacket(context.Context, M.Socksaddr) (net.PacketConn, error) {
	return nil, n.reason
}

// resolversBehind are the resolvers a document reaches through an exit, over TLS. Through that of a failover it finds out
// whether a node works.
func resolversBehind(options option.Options) map[string]M.Socksaddr {
	behind := map[string]M.Socksaddr{}
	if options.DNS == nil {
		return behind
	}
	for _, s := range options.DNS.Servers {
		var o *option.RemoteTLSDNSServerOptions
		port := uint16(portDNSOverTLS)
		switch options := s.Options.(type) {
		case *option.RemoteTLSDNSServerOptions:
			o = options
		case *option.RemoteHTTPSDNSServerOptions:
			o, port = &options.RemoteTLSDNSServerOptions, 443
		default:
			continue
		}
		address := o.DNSServerAddressOptions.Build()
		if address.Port == 0 {
			address.Port = port
		}
		if o.Detour != "" && address.IsValid() {
			behind[o.Detour] = address
		}
	}
	return behind
}

func (o *singBoxFailover) Start(stage adapter.StartStage, scope *adapter.Scope) error {
	if stage != adapter.StartStateInitialize {
		return nil
	}
	if !o.dedicated[o.Tag()].IsValid() {
		return errors.New("no resolver over TLS behind the failover")
	}
	for i, tag := range o.Dependencies() {
		node, ok := o.manager.Outbound(tag)
		if _, group := node.(adapter.OutboundGroup); !ok || group || node.Type() == failoverType {
			return fmt.Errorf("a failover has no use for %q", tag)
		}
		o.nodes = append(o.nodes, node)
		if p := placeOf(node); p != nil {
			p.onRefusal(func(began time.Time) { o.failed(attempt{node: i, began: began}, false, true, true) })
		}
	}
	scope.Add(func() error { o.close(); return nil })
	return nil
}

// References tells sing-box which nodes may keep connections nobody uses: a backup keeps none.
func (o *singBoxFailover) References() (outbounds, resolvers []string) {
	return o.Dependencies()[o.current():][:1], nil
}

func (o *singBoxFailover) follow(from, to int) {
	old, next := o.nodes[from], o.nodes[to]
	if k, ok := next.(adapter.IdleConnectionKeeper); ok {
		k.SetKeepIdleConnections(true)
	}
	if p := placeOf(next); p != nil {
		p.resume()
	}
	if o.dedicated[old.Tag()].IsValid() { // a service goes on using it
		return
	}
	if k, ok := old.(adapter.IdleConnectionKeeper); ok {
		k.SetKeepIdleConnections(false) // closes them now
	}
	if p := placeOf(old); p != nil {
		p.leave(func(ctx context.Context) error { return o.check(ctx, to) })
	}
}

// placeOf is nil for a kind of node that is sing-box's own, without this package's watch. The App has none.
func placeOf(node adapter.Outbound) nodePlace {
	if n, ok := node.(interface{ place() nodePlace }); ok {
		return n.place()
	}
	return nil
}

func (o *singBoxFailover) DialContext(ctx context.Context, network string, to M.Socksaddr) (net.Conn, error) {
	tag, asked := adapter.DNSTransportTagFromContext(ctx)
	asked = asked && tag != ""
	stream := N.NetworkName(network) == N.NetworkTCP
	conn, a, err := carry(ctx, o.nodeFailover, asked, stream, func(ctx context.Context, node int) (net.Conn, error) {
		return o.nodes[node].DialContext(ctx, network, to)
	}, closeLate[net.Conn])
	if err == nil && asked && stream {
		return o.resolver(conn, a, errLookupGivenUp), nil
	}
	return conn, err
}

func (o *singBoxFailover) ListenPacket(ctx context.Context, to M.Socksaddr) (net.PacketConn, error) {
	conn, _, err := carry(ctx, o.nodeFailover, false, false, func(ctx context.Context, node int) (net.PacketConn, error) {
		return o.nodes[node].ListenPacket(ctx, to)
	}, closeLate[net.PacketConn])
	return conn, err
}

func closeLate[T io.Closer](conn T) { _ = conn.Close() }
