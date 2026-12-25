//go:build singbox

package engine

import (
	"context"
	"net/netip"
	"strings"
	"time"

	mdns "github.com/miekg/dns"
	"github.com/sagernet/sing-box/adapter"
	R "github.com/sagernet/sing-box/route/rule"
	N "github.com/sagernet/sing/common/network"
	"github.com/sagernet/sing/service"
)

// The transport sees misses, including responses subsequently discarded by
// evaluate / match_response. The router sees the final answer, including cache
// hits, but does not expose the selected transport. Keep bounded evidence for
// each proxied name, record type and address. Only delivery selects a name
// for a shared address. A hit must not renew the original lease.
type answerKey struct {
	name string
	kind uint16
	ip   netip.Addr // zero for an ECH front
}

type answerSources struct {
	names      *addressNames
	generation uint64
	// These maps are guarded by names.mu and are not inherited by the next core.
	proxied map[answerKey]heldName
	svcb    map[netip.Addr]heldName // live hints the upstream reverse cache cannot represent
}

func (a *addressNames) newSources() *answerSources {
	a.mu.Lock()
	defer a.mu.Unlock()
	a.generation++
	return &answerSources{names: a, generation: a.generation}
}

// SVCB has the same address hints as HTTPS. sing-box only extracts the latter.
func recordAddresses(dst []netip.Addr, rr mdns.RR) []netip.Addr {
	if service, ok := rr.(*mdns.SVCB); ok {
		rr = &mdns.HTTPS{SVCB: *service}
	}
	return adapter.AppendDNSRecordAddresses(dst, rr)
}

func (s *answerSources) observe(reply *mdns.Msg, direct bool, now time.Time) {
	s.visit(reply, now, false, direct)
}

func (s *answerSources) deliver(reply *mdns.Msg, now time.Time) {
	s.visit(reply, now, true, false)
}

func (s *answerSources) visit(reply *mdns.Msg, now time.Time, delivered, direct bool) {
	if reply == nil || reply.Rcode != mdns.RcodeSuccess || len(reply.Question) != 1 {
		return
	}
	now = now.Round(0)
	q := reply.Question[0]
	name := strings.TrimSuffix(q.Name, ".")
	if port, origin, found := strings.Cut(name, "._https."); found && q.Qtype == mdns.TypeHTTPS && strings.HasPrefix(port, "_") {
		name = origin // same as sing-box's recordReverseMapping for non-default ports
	}
	a := s.names
	a.mu.Lock()
	defer a.mu.Unlock()
	if s.generation != a.generation {
		return // disallow a late callback after a restart
	}
	if delivered && q.Qtype == mdns.TypeHTTPS {
		delete(a.fronts, name)
	}
	key := answerKey{name: strings.ToLower(name), kind: q.Qtype}
	var addresses []netip.Addr
	for _, rr := range reply.Answer {
		until := now.Add(min(max(time.Duration(rr.Header().Ttl)*time.Second, minNameHeld), maxNameHeld))
		if service, ok := rr.(*mdns.HTTPS); ok {
			if front := echFront(service); front != "" {
				key.ip = netip.Addr{}
				if !delivered {
					s.record(key, heldName{front, until}, now, direct)
				} else if v := s.proxied[key]; now.Before(v.until) && v.name == front {
					hold(&a.fronts, name, v, now)
				}
			}
		}
		addresses = recordAddresses(addresses[:0], rr)
		for _, ip := range addresses {
			ip = ip.Unmap()
			if !ip.IsGlobalUnicast() || ip.IsPrivate() {
				continue
			}
			key.ip = ip
			if delivered {
				if _, ok := rr.(*mdns.SVCB); ok {
					// A cached A/AAAA/HTTPS might point at a different site on this
					// same address. Follow SVCB only until a newer answer or expiry.
					live := now.Add(min(max(time.Duration(rr.Header().Ttl)*time.Second, time.Second), maxNameHeld))
					hold(&s.svcb, ip, heldName{name, live}, now)
				} else {
					delete(s.svcb, ip)
				}
			}
			if !delivered {
				s.record(key, heldName{name, until}, now, direct)
			} else if v := s.proxied[key]; now.Before(v.until) {
				hold(&a.names, ip, heldName{name, v.until}, now)
			} else {
				delete(a.names, ip)
			}
		}
	}
}

func (s *answerSources) record(key answerKey, v heldName, now time.Time, direct bool) {
	if direct {
		delete(s.proxied, key)
		return
	}
	hold(&s.proxied, key, v, now)
}

// box.New registers the DNS router immediately before constructing the route
// manager that consumes it. Decorate that service once; no upstream changes,
// timers, cache disabling or extra DNS lookups.
type dnsRegistry struct{ service.Registry }

func followDNS(ctx context.Context) context.Context {
	return service.ContextWithRegistry(ctx, dnsRegistry{service.RegistryFromContext(ctx)})
}

func (r dnsRegistry) Register(key, value any) any {
	if _, ok := key.(*adapter.DNSRouter); ok {
		p, _ := r.Get((*adapter.PlatformInterface)(nil)).(*ohosPlatformAdapter)
		if dns, ok := value.(adapter.DNSRouter); ok && p != nil && p.answers != nil {
			value = &deliveringDNS{dns, p.answers, knownSites{&p.names.sites, r.Registry, !p.ipv4Only}, &p.lookups}
		}
	}
	return r.Registry.Register(key, value)
}

type deliveringDNS struct {
	adapter.DNSRouter
	answers *answerSources
	sites   knownSites
	failed  *heldLookups
}

func (d *deliveringDNS) delivered(ctx context.Context, opts adapter.DNSQueryOptions, reply *mdns.Msg, err error) {
	if err != nil || opts.DisableReverseMapping || opts.Transport != nil {
		return
	}
	if m := adapter.ContextFrom(ctx); m != nil && m.InboundType == "tun" {
		d.answers.deliver(reply, time.Now())
	}
}

func (d *deliveringDNS) Exchange(ctx context.Context, q *mdns.Msg, opts adapter.DNSQueryOptions) (*mdns.Msg, error) {
	if directly, ok := d.sites.directly(ctx, q, opts); ok {
		if reply, err := d.DNSRouter.Exchange(ctx, q, directly); err == nil {
			d.delivered(ctx, opts, reply, nil)
			return reply, nil
		}
	}
	watched, seen := d.sites.watch(ctx, q, opts)
	reply, err := d.DNSRouter.Exchange(watched, q, opts)
	d.sites.learn(seen, reply, err)
	d.delivered(ctx, opts, reply, err)
	return reply, err
}

// ExchangeAsync is how sing-box asks for an application. One that asks over TCP hears of a failure when its connection is closed.
func (d *deliveringDNS) ExchangeAsync(ctx context.Context, q *mdns.Msg, opts adapter.DNSQueryOptions, cb func(*mdns.Msg, error)) {
	if m := adapter.ContextFrom(ctx); m == nil || m.InboundType != "tun" || m.Network == N.NetworkTCP {
		d.ask(ctx, q, opts, cb)
		return
	}
	asked := time.Now()
	var ask func()
	ask = func() {
		network := d.failed.network()
		d.ask(ctx, q, opts, func(reply *mdns.Msg, err error) {
			if err == nil || ctx.Err() != nil || R.IsRejected(err) {
				cb(reply, err)
				return
			}
			d.failed.hold(network, asked, ask, func() { cb(nil, err) })
		})
	}
	ask()
}

func (d *deliveringDNS) ResetNetwork() {
	d.DNSRouter.ResetNetwork()
	d.failed.changed()
}

func (d *deliveringDNS) ask(ctx context.Context, q *mdns.Msg, opts adapter.DNSQueryOptions, cb func(*mdns.Msg, error)) {
	byRules := func() {
		watched, seen := d.sites.watch(ctx, q, opts)
		d.DNSRouter.ExchangeAsync(watched, q, opts, func(reply *mdns.Msg, err error) {
			d.sites.learn(seen, reply, err)
			d.delivered(ctx, opts, reply, err)
			cb(reply, err)
		})
	}
	directly, ok := d.sites.directly(ctx, q, opts)
	if !ok {
		byRules()
		return
	}
	d.DNSRouter.ExchangeAsync(ctx, q, directly, func(reply *mdns.Msg, err error) {
		if err != nil {
			byRules()
			return
		}
		d.delivered(ctx, opts, reply, nil)
		cb(reply, nil)
	})
}

func (d *deliveringDNS) LookupReverseMapping(ip netip.Addr) (string, bool) {
	s := d.answers
	s.names.mu.Lock()
	name := held(s.svcb, ip.Unmap(), time.Now())
	s.names.mu.Unlock()
	if name != "" {
		return name, true
	}
	return d.DNSRouter.LookupReverseMapping(ip)
}

func (d *deliveringDNS) ClearCache() {
	d.answers.names.mu.Lock()
	clear(d.answers.svcb)
	d.answers.names.mu.Unlock()
	d.DNSRouter.ClearCache()
}
