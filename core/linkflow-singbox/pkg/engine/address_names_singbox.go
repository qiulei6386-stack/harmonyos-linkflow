//go:build singbox

package engine

import (
	"context"
	"encoding/binary"
	"net"
	"net/netip"
	"sync"
	"time"

	mdns "github.com/miekg/dns"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/adapter/inbound"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-box/protocol/tun"
	N "github.com/sagernet/sing/common/network"
	"github.com/sagernet/sing/service"

	"linkflow.local/mini-box/directdns"
)

// addressNames remembers for which name an address was resolved through a node, and which name the site shows in its
// place under Encrypted ClientHello. sing-box remembers this as well, but only for the lifetime of the answer, which can
// be seconds, and not across a change of the network, when every application connects again. Applications keep addresses
// for longer. A request that shows no name of its own was then judged by its address, and a chosen service left directly
// or through the wrong node.
//
// Times and bounds are those of mini-box (addrRoutes): at least ten minutes and at most an hour, nothing on disk and no
// timer. The names only stand in where sing-box knows none, and the document's rules decide as always. The zero value is
// ready for use, and a core that is restarted takes it over (keptNames).
type addressNames struct {
	mu         sync.Mutex
	names      map[netip.Addr]heldName
	fronts     map[string]heldName
	generation uint64

	sites directdns.Sites // on no list, and domestic; has its own lock
}

type heldName struct {
	name  string
	until time.Time
}

const (
	minNameHeld = 10 * time.Minute
	maxNameHeld = time.Hour
	maxNames    = 4096
)

// hold keeps the table bounded: when it is full, what is over goes, and if that is not enough, anything.
func hold[K comparable](kept *map[K]heldName, key K, value heldName, now time.Time) {
	if *kept == nil {
		*kept = map[K]heldName{}
	}
	table := *kept
	if _, known := table[key]; !known && len(table) >= maxNames {
		for k, v := range table {
			if !now.Before(v.until) {
				delete(table, k)
			}
		}
		for k := range table {
			if len(table) < maxNames {
				break
			}
			delete(table, k)
		}
	}
	table[key] = value
}

func (a *addressNames) name(ip netip.Addr, now time.Time) string {
	a.mu.Lock()
	defer a.mu.Unlock()
	return held(a.names, ip.Unmap(), now)
}

func (a *addressNames) front(name string, now time.Time) string {
	a.mu.Lock()
	defer a.mu.Unlock()
	return held(a.fronts, name, now)
}

func held[K comparable](table map[K]heldName, key K, now time.Time) string {
	if v, ok := table[key]; ok && now.Round(0).Before(v.until) {
		return v.name
	}
	return ""
}

// echFront is the name a ClientHello shows when it is encrypted for this service.
func echFront(service *mdns.HTTPS) string {
	for _, v := range service.Value {
		ech, ok := v.(*mdns.SVCBECHConfig)
		if !ok {
			continue
		}
		configs, _ := prefixed(ech.ECH, 2)
		for len(configs) > 4 {
			version := binary.BigEndian.Uint16(configs)
			var config []byte
			config, configs = prefixed(configs[2:], 2)
			if version != 0xfe0d || len(config) < 3 {
				continue
			}
			_, rest := prefixed(config[3:], 2) // the key, behind its number and kind
			if _, rest = prefixed(rest, 2); len(rest) < 1 {
				continue
			}
			if name, _ := prefixed(rest[1:], 1); len(name) != 0 { // behind the padding
				return string(name)
			}
		}
	}
	return ""
}

// prefixed splits what follows its own length of width bytes from the rest. Both are nil if it is cut short.
func prefixed(b []byte, width int) (value, rest []byte) {
	if len(b) < width {
		return nil, nil
	}
	end := width
	if width == 2 {
		end += int(binary.BigEndian.Uint16(b))
	} else {
		end += int(b[0])
	}
	if len(b) < end {
		return nil, nil
	}
	return b[width:end], b[end:]
}

// registerTunnel registers sing-box's TUN inbound. Its requests get a name from addressNames on their way to the router.
func registerTunnel(registry *inbound.Registry) {
	inbound.Register[option.TunInboundOptions](registry, C.TypeTun, func(ctx context.Context, router adapter.Router, logger log.ContextLogger, tag string, options option.TunInboundOptions) (adapter.Inbound, error) {
		return tun.NewInbound(ctx, withNames(ctx, router), logger, tag, options)
	})
}

func withNames(ctx context.Context, router adapter.Router) adapter.Router {
	p, ok := service.FromContext[adapter.PlatformInterface](ctx).(*ohosPlatformAdapter)
	if !ok || p.names == nil {
		return router
	}
	return namingRouter{router, service.FromContext[adapter.DNSRouter](ctx), p.names, p.resolver}
}

type namingRouter struct {
	adapter.Router
	dns      adapter.DNSRouter
	names    *addressNames
	resolver netip.AddrPort // of the tunnel, over TLS
}

// named does what sing-box's router does with a name of its own (prepareMatchMetadata), which it then leaves alone. A name
// the request shows still takes its place.
func (r namingRouter) named(request adapter.InboundContext) adapter.InboundContext {
	if request.Domain != "" || !request.Destination.Addr.IsValid() {
		return request
	}
	now := time.Now()
	name, known := r.dns.LookupReverseMapping(request.Destination.Addr)
	if !known {
		name = r.names.name(request.Destination.Addr, now)
	}
	if name == "" {
		return request
	}
	request.Domain, request.ECHPublicName = name, r.dns.LookupECHPublicName(name)
	if request.ECHPublicName == "" {
		request.ECHPublicName = r.names.front(name, now)
	}
	return request
}

func (r namingRouter) PreMatch(request adapter.InboundContext, first []byte) adapter.PreMatchResult {
	return r.Router.PreMatch(r.named(request), first)
}

func (r namingRouter) RouteConnectionEx(ctx context.Context, conn net.Conn, request adapter.InboundContext, onClose N.CloseHandlerFunc) {
	if to := request.Destination; to.IsIP() && to.AddrPort() == r.resolver {
		named := namedLookup(conn)
		if named == nil {
			N.CloseOnHandshakeFailure(conn, onClose, errUnnamedLookup)
			return
		}
		conn = named
	}
	r.Router.RouteConnectionEx(ctx, conn, r.named(request), onClose)
}

func (r namingRouter) RoutePacketConnectionEx(ctx context.Context, conn N.PacketConn, request adapter.InboundContext, onClose N.CloseHandlerFunc) {
	r.Router.RoutePacketConnectionEx(ctx, conn, r.named(request), onClose)
}
