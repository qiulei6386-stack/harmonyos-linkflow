//go:build singbox

package engine

import (
	"context"
	"errors"
	"net/netip"
	"sync/atomic"
	"time"

	mdns "github.com/miekg/dns"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing/service"

	"linkflow.local/mini-box/directdns"
)

// knownSites has only the domestic resolver asked for the sites that turned out to be domestic (directdns.Sites). By the
// document's rules the node is asked for every site that is on no list, and then the domestic resolver if the answer is a
// domestic address (ProfileConfigManager: evaluate, match_response).
type knownSites struct {
	*directdns.Sites
	core service.Registry
	ipv6 bool // the tunnel carries it; if not, the document itself answers questions for such addresses
}

// The tags ProfileConfigManager gives the domestic resolver and the list of domestic addresses.
const (
	domesticResolver  = "dns-direct"
	domesticAddresses = "lf-cn-ip"
)

// knownSiteTimeout is how long the domestic resolver may take. Then the rules decide, as for any other site.
var knownSiteTimeout = 2 * time.Second

func (k knownSites) resolver() adapter.DNSTransport {
	if all, ok := k.core.Get((*adapter.DNSTransportManager)(nil)).(adapter.DNSTransportManager); ok {
		if r, ok := all.Transport(domesticResolver); ok {
			return r
		}
	}
	return nil
}

// addresses tells whether an answer has any, and whether all of them are domestic ones.
func (k knownSites) addresses(reply *mdns.Msg) (some, domestic bool) {
	router, ok := k.core.Get((*adapter.Router)(nil)).(adapter.Router)
	if !ok {
		return false, false
	}
	list, ok := router.RuleSet(domesticAddresses)
	if !ok {
		return false, false
	}
	var found []netip.Addr
	for _, rr := range reply.Answer {
		found = recordAddresses(found, rr)
	}
	for _, ip := range found {
		listed := false
		for _, set := range list.ExtractIPSet() {
			listed = listed || set.Contains(ip.Unmap())
		}
		if !listed {
			return true, false
		}
	}
	return len(found) != 0, true
}

// aboutASite tells whether an application asks for what leads to a site.
func (k knownSites) aboutASite(ctx context.Context, q *mdns.Msg, opts adapter.DNSQueryOptions) bool {
	if m := adapter.ContextFrom(ctx); m == nil || m.InboundType != "tun" || opts.Transport != nil || len(q.Question) != 1 {
		return false
	}
	kind := q.Question[0].Qtype
	return kind == mdns.TypeA || kind == mdns.TypeAAAA && k.ipv6 || namesService(kind)
}

// directly returns the options for asking only the domestic resolver, if q is about a known site.
func (k knownSites) directly(ctx context.Context, q *mdns.Msg, opts adapter.DNSQueryOptions) (adapter.DNSQueryOptions, bool) {
	if !k.aboutASite(ctx, q, opts) || !k.Known(q.Question[0].Name, time.Now()) {
		return opts, false
	}
	r := k.resolver()
	opts.Transport, opts.Timeout = domesticOnly{r, k}, knownSiteTimeout
	return opts, r != nil
}

// domesticOnly passes on what the domestic resolver says about a known site if that is the answer of a domestic one. Then
// anything else is neither used nor remembered.
type domesticOnly struct {
	adapter.DNSTransport
	sites knownSites
}

var errNotDomestic = errors.New("no answer of a domestic site")

func (d domesticOnly) check(reply *mdns.Msg, err error) (*mdns.Msg, error) {
	if err != nil || reply == nil || len(reply.Question) != 1 {
		return nil, errNotDomestic // not err: sing-box makes an answer of some errors
	}
	q := reply.Question[0]
	// That there is nothing fits as well, except for the site's IPv4 addresses.
	if some, domestic := d.sites.addresses(reply); reply.Rcode != mdns.RcodeSuccess || !domestic || !some && q.Qtype == mdns.TypeA {
		d.sites.Drop(q.Name, reply.Rcode)
		return nil, errNotDomestic
	}
	return reply, nil
}

func (d domesticOnly) Exchange(ctx context.Context, q *mdns.Msg) (*mdns.Msg, error) {
	return d.check(d.DNSTransport.Exchange(ctx, q))
}

func (d domesticOnly) ExchangeAsync(ctx context.Context, q *mdns.Msg, answer func(*mdns.Msg, error)) {
	d.DNSTransport.ExchangeAsync(ctx, q, func(reply *mdns.Msg, err error) { answer(d.check(reply, err)) })
}

// siteLookup notes who answers a question that goes by the rules. Both do only if the site is on no list and the node had a
// domestic address for it.
type siteLookup struct {
	name       string
	node, home atomic.Bool
}

type siteLookupKey struct{}

func (k knownSites) watch(ctx context.Context, q *mdns.Msg, opts adapter.DNSQueryOptions) (context.Context, *siteLookup) {
	if !k.aboutASite(ctx, q, opts) || namesService(q.Question[0].Qtype) {
		return ctx, nil
	}
	l := &siteLookup{name: q.Question[0].Name}
	return context.WithValue(ctx, siteLookupKey{}, l), l
}

// noteAnswer is told of every answer of a resolver that applications are answered by, but of none that was remembered.
func noteAnswer(ctx context.Context, direct bool) {
	l, ok := ctx.Value(siteLookupKey{}).(*siteLookup)
	switch {
	case !ok:
	case direct:
		l.home.Store(true)
	default:
		l.node.Store(true)
	}
}

func (k knownSites) learn(l *siteLookup, reply *mdns.Msg, err error) {
	if l == nil || err != nil || !l.node.Load() || !l.home.Load() {
		return
	}
	if some, domestic := k.addresses(reply); some && domestic {
		k.Add(l.name, time.Now())
	}
}
