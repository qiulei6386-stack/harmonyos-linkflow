//go:build singbox

package engine

import (
	"context"
	"encoding/binary"
	"errors"
	"net"
	"net/netip"
	"slices"
	"time"

	mdns "github.com/miekg/dns"
	"github.com/sagernet/sing-box/adapter"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/dns"
	"github.com/sagernet/sing-box/dns/transport"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	"github.com/sagernet/sing/service"

	"linkflow.local/mini-box/directdns"
	"linkflow.local/mini-box/dnswire"
)

// errLookupGivenUp ends a connection to a resolver whose way to the node turned out to be dead.
var errLookupGivenUp = errors.New("the session to the node was given up")

// sing-box repeats a question whose connection broke only if it had been used before. The question for which a connection
// was just being opened failed, and an application waits several seconds before it asks again. These resolvers repeat
// that one too, once, if the node's session was given up: the next connection gets a new session.
func registerResolvers(registry *dns.TransportRegistry) {
	dns.RegisterTransport(registry, C.DNSTypeTLS, func(ctx context.Context, logger log.ContextLogger, tag string, options option.RemoteTLSDNSServerOptions) (adapter.DNSTransport, error) {
		t, err := transport.NewTLS(ctx, logger, tag, options)
		if r, ok := t.(*transport.TLSTransport); err == nil && ok {
			return forTunnel(ctx, tlsResolver{r}, tag, options.Detour), nil
		}
		return t, err
	})
	dns.RegisterTransport(registry, C.DNSTypeHTTPS, func(ctx context.Context, logger log.ContextLogger, tag string, options option.RemoteHTTPSDNSServerOptions) (adapter.DNSTransport, error) {
		t, err := transport.NewHTTPS(ctx, logger, tag, options)
		if r, ok := t.(*transport.HTTPSTransport); err == nil && ok {
			return forTunnel(ctx, httpsResolver{r}, tag, options.Detour), nil
		}
		return t, err
	})
}

// networkResolvers are the resolvers of the physical network, for both cores.
var networkResolvers directdns.Resolvers

func init() { useNetworkResolvers = networkResolvers.Set }

// nodeResolver is the tag ProfileConfigManager gives the resolver that finds the nodes.
const nodeResolver = "dns-bootstrap"

// registerDirectResolver registers sing-box's resolver over UDP. One that is not reached through a node gets help from the
// network's own (package directdns). sing-box itself sends a question once and waits ten seconds for the answer.
func registerDirectResolver(registry *dns.TransportRegistry) {
	dns.RegisterTransport(registry, C.DNSTypeUDP, func(ctx context.Context, logger log.ContextLogger, tag string, options option.RemoteDNSServerOptions) (adapter.DNSTransport, error) {
		t, err := transport.NewUDP(ctx, logger, tag, options)
		u, ok := t.(*transport.UDPTransport)
		public := options.DNSServerAddressOptions.Build()
		if err != nil || !ok {
			return t, err
		}
		if options.Detour != "" && options.Detour != "direct" || !public.IsIP() {
			return forTunnel(ctx, u, tag, options.Detour), nil
		}
		dialer, err := dns.NewRemoteDialer(ctx, options)
		if err != nil {
			return nil, err
		}
		if public.Port == 0 {
			public.Port = 53
		}
		return forTunnel(ctx, directResolver{u, dialer, public.AddrPort(), tag == nodeResolver}, tag, options.Detour), nil
	})
}

type directResolver struct {
	*transport.UDPTransport
	dialer N.Dialer
	public netip.AddrPort
	node   bool
}

func (r directResolver) Exchange(ctx context.Context, question *mdns.Msg) (*mdns.Msg, error) {
	if len(question.Question) != 1 {
		return r.UDPTransport.Exchange(ctx, question)
	}
	question = question.Copy() // some questions outlive the answer
	wire, err := question.Pack()
	if err != nil {
		return nil, err
	}
	ask := func(ctx context.Context, resolver netip.AddrPort) (*mdns.Msg, error) {
		if resolver == r.public {
			return r.UDPTransport.Exchange(ctx, question)
		}
		raw, err := dnswire.Exchange(ctx, wire, func(ctx context.Context, network string) (net.Conn, error) {
			return r.dialer.DialContext(ctx, network, M.SocksaddrFromNetIP(resolver))
		})
		if err != nil {
			return nil, err
		}
		reply := new(mdns.Msg)
		return reply, reply.Unpack(raw)
	}
	return directdns.Ask(ctx, &networkResolvers, directdns.Question[*mdns.Msg]{
		Name: question.Question[0].Name, Node: r.node, Public: r.public, Ask: ask, Read: readReply})
}

func (r directResolver) ExchangeAsync(ctx context.Context, question *mdns.Msg, answer func(*mdns.Msg, error)) {
	go func() { answer(r.Exchange(ctx, question)) }()
}

func readReply(reply *mdns.Msg) directdns.Reply {
	said := directdns.Reply{Code: reply.Rcode}
	for _, r := range reply.Answer {
		switch r := r.(type) {
		case *mdns.A:
			if a, ok := netip.AddrFromSlice(r.A); ok {
				said.Addresses = append(said.Addresses, a.Unmap())
			}
		case *mdns.AAAA:
			if a, ok := netip.AddrFromSlice(r.AAAA); ok {
				said.Addresses = append(said.Addresses, a)
			}
		}
	}
	return said
}

// forTunnel makes a resolver follow the tunnel: its answers are noted in addressNames, and changed by hideIPv6 if the tunnel
// carries IPv4 only. The resolver that finds the nodes answers no application.
func forTunnel(ctx context.Context, r resolver, tag, detour string) adapter.DNSTransport {
	p, ok := service.FromContext[adapter.PlatformInterface](ctx).(*ohosPlatformAdapter)
	if !ok || !p.ipv4Only && p.names == nil {
		return r
	}
	t := tunnelResolver{resolver: r, ipv4Only: p.ipv4Only, direct: detour == "" || detour == "direct"}
	if tag != nodeResolver {
		t.answers = p.answers
	}
	return t
}

// resolver is all that is asked of a resolver besides answers, by sing-box and by singBoxSleep. They look for it in the
// value at hand, so whatever wraps a resolver has to have it too.
type resolver interface {
	adapter.DNSTransport
	adapter.Referrer
	adapter.IdleConnectionKeeper
}

// carriesIPv4Only tells whether a document's tunnel has no IPv6 address.
func carriesIPv4Only(options option.Options) bool {
	return !slices.ContainsFunc(options.Inbounds, func(in option.Inbound) bool {
		tun, ok := in.Options.(*option.TunInboundOptions)
		return ok && slices.ContainsFunc(tun.Address, func(p netip.Prefix) bool { return p.Addr().Is6() })
	})
}

type tunnelResolver struct {
	resolver
	ipv4Only, direct bool
	answers          *answerSources
}

func (r tunnelResolver) Exchange(ctx context.Context, question *mdns.Msg) (*mdns.Msg, error) {
	reply, err := r.resolver.Exchange(ctx, question)
	r.answered(reply, err)
	return reply, err
}

func (r tunnelResolver) ExchangeAsync(ctx context.Context, question *mdns.Msg, answer func(*mdns.Msg, error)) {
	r.resolver.ExchangeAsync(ctx, question, func(reply *mdns.Msg, err error) {
		r.answered(reply, err)
		answer(reply, err)
	})
}

func (r tunnelResolver) answered(reply *mdns.Msg, err error) {
	if r.ipv4Only {
		hideIPv6(reply)
	}
	if r.answers != nil && err == nil {
		r.answers.observe(reply, r.direct, time.Now())
	}
}

// A tunnel that carries IPv4 only answers no question for an IPv6 address, so that applications do not go around it. The
// record of a service (HTTPS, SVCB) names such addresses too. sing-box takes them out only under the strategy ipv4_only,
// which would also keep it from finding a node on a network without IPv4.
//
// hideIPv6 takes them out of the answer about a service, and nothing else. Other answers stay as they are: a node may have
// an IPv6 address only.
func hideIPv6(reply *mdns.Msg) {
	if reply == nil || len(reply.Question) != 1 || !namesService(reply.Question[0].Qtype) {
		return
	}
	for _, records := range []*[]mdns.RR{&reply.Answer, &reply.Extra} {
		*records = slices.DeleteFunc(*records, func(r mdns.RR) bool { return r.Header().Rrtype == mdns.TypeAAAA })
		for _, r := range *records {
			var service *mdns.SVCB
			switch r := r.(type) {
			case *mdns.HTTPS:
				service = &r.SVCB
			case *mdns.SVCB:
				service = r
			default:
				continue
			}
			service.Value = slices.DeleteFunc(service.Value, func(v mdns.SVCBKeyValue) bool { return v.Key() == mdns.SVCB_IPV6HINT })
		}
	}
}

func namesService(kind uint16) bool { return kind == mdns.TypeHTTPS || kind == mdns.TypeSVCB }

// hideIPv6Wire is hideIPv6 for mini-box, which handles answers as they came. One that cannot be read is passed on as before.
func hideIPv6Wire(raw []byte) []byte {
	_, end, err := mdns.UnpackDomainName(raw, 12)
	if err != nil || len(raw) < end+2 || !namesService(binary.BigEndian.Uint16(raw[end:])) {
		return raw
	}
	reply := new(mdns.Msg)
	if reply.Unpack(raw) != nil {
		return raw
	}
	hideIPv6(reply)
	reply.Compress = true
	if packed, err := reply.Pack(); err == nil {
		return packed
	}
	return raw
}

func askAgain(ctx context.Context, err error) bool {
	return errors.Is(err, errLookupGivenUp) && ctx.Err() == nil
}

type tlsResolver struct{ *transport.TLSTransport }

func (r tlsResolver) Exchange(ctx context.Context, question *mdns.Msg) (*mdns.Msg, error) {
	reply, err := r.TLSTransport.Exchange(ctx, question)
	if askAgain(ctx, err) {
		return r.TLSTransport.Exchange(ctx, question)
	}
	return reply, err
}

func (r tlsResolver) ExchangeAsync(ctx context.Context, question *mdns.Msg, answer func(*mdns.Msg, error)) {
	r.TLSTransport.ExchangeAsync(ctx, question, func(reply *mdns.Msg, err error) {
		if askAgain(ctx, err) {
			r.TLSTransport.ExchangeAsync(ctx, question, answer)
			return
		}
		answer(reply, err)
	})
}

type httpsResolver struct{ *transport.HTTPSTransport }

func (r httpsResolver) Exchange(ctx context.Context, question *mdns.Msg) (*mdns.Msg, error) {
	reply, err := r.HTTPSTransport.Exchange(ctx, question)
	if askAgain(ctx, err) {
		return r.HTTPSTransport.Exchange(ctx, question)
	}
	return reply, err
}

func (r httpsResolver) ExchangeAsync(ctx context.Context, question *mdns.Msg, answer func(*mdns.Msg, error)) {
	go func() { answer(r.Exchange(ctx, question)) }() // as sing-box's own does
}
