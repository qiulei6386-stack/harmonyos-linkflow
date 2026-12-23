//go:build singbox

package engine

import (
	"context"
	"errors"
	"net"
	"net/netip"

	mdns "github.com/miekg/dns"
	"github.com/sagernet/sing-box/adapter"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/dns"
	"github.com/sagernet/sing-box/dns/transport"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"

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
			return tlsResolver{r}, nil
		}
		return t, err
	})
	dns.RegisterTransport(registry, C.DNSTypeHTTPS, func(ctx context.Context, logger log.ContextLogger, tag string, options option.RemoteHTTPSDNSServerOptions) (adapter.DNSTransport, error) {
		t, err := transport.NewHTTPS(ctx, logger, tag, options)
		if r, ok := t.(*transport.HTTPSTransport); err == nil && ok {
			return httpsResolver{r}, nil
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
		if err != nil || !ok || options.Detour != "" && options.Detour != "direct" || !public.IsIP() {
			return t, err
		}
		dialer, err := dns.NewRemoteDialer(ctx, options)
		if err != nil {
			return nil, err
		}
		if public.Port == 0 {
			public.Port = 53
		}
		return directResolver{u, dialer, public.AddrPort(), tag == nodeResolver}, nil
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
