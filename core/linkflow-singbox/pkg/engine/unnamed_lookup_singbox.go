//go:build singbox

package engine

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"slices"
	"time"

	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing/common/buf"
	"github.com/sagernet/sing/common/bufio"

	"linkflow.local/mini-box/sniff"
	"linkflow.local/mini-box/trojan"
)

// The App names a public resolver as the tunnel's own (SystemProbeService), the one that also finds the nodes. It speaks
// DNS over TLS as well. A system that is free to choose tries that first and names no server; once it is connected, it asks
// nothing of the cores any more. Chosen services then get the addresses a domestic resolver gives for them, and no request
// can be told by its address. So both cores refuse such a connection, and the client falls back to asking the tunnel. A
// client that was told to use this server names it, and passes.
const portDNSOverTLS = 853

var errUnnamedLookup = errors.New("DNS over TLS to the tunnel's own resolver, without a server name")

// tunnelResolverOf is where DNS over TLS to a document's tunnel resolver goes.
func tunnelResolverOf(options option.Options) netip.AddrPort {
	// Both smart modes have lf-cn-ip. A global document can also have
	// reverse mapping enabled, but must not refuse unnamed lookups.
	if options.DNS != nil && options.Route != nil && slices.ContainsFunc(options.Route.RuleSet, func(set option.RuleSet) bool {
		return slices.Contains(set.Tag, "lf-cn-ip")
	}) {
		for _, server := range options.DNS.Servers {
			if o, ok := server.Options.(*option.RemoteDNSServerOptions); ok && server.Tag == nodeResolver {
				if ip, err := netip.ParseAddr(o.Server); err == nil {
					return netip.AddrPortFrom(ip, portDNSOverTLS)
				}
			}
		}
	}
	return netip.AddrPort{}
}

// namedLookup reads the ClientHello of conn. It returns conn with all of it, or nil if it names no server.
func namedLookup(conn net.Conn) net.Conn {
	hello := buf.NewSize(sniff.MaxPrefix)
	defer hello.Release()
	if conn.SetReadDeadline(time.Now().Add(2*time.Second)) != nil {
		return nil
	}
	for !hello.IsFull() {
		if _, err := hello.ReadOnceFrom(conn); err != nil {
			return nil
		}
		request, status := sniff.Parse(hello.Bytes())
		if status == sniff.NeedMore {
			continue
		}
		if request.Name == "" || conn.SetReadDeadline(time.Time{}) != nil {
			return nil
		}
		return bufio.NewCachedConn(conn, hello)
	}
	return nil
}

// dialFlow is Engine.DialFlow without unnamed lookups.
func (m *miniInstance) dialFlow(ctx context.Context, network string, to netip.AddrPort, name string) (net.Conn, error) {
	if name == "" && network == "tcp" && to == m.resolver {
		return nil, errUnnamedLookup
	}
	return m.engine.DialFlow(m.prefixContext(ctx, network, name), network, to, name)
}

// The named TUN callback has a client prefix to write with a deadline.
// Keep failover eager: a node must write the request header before carry
// can count the attempt as successful. Never replay a combined first write.
func (m *miniInstance) prefixContext(ctx context.Context, network, name string) context.Context {
	if network == "tcp" && name != "" && m.links.failover() == nil {
		return trojan.WithFirstWrite(ctx)
	}
	return ctx
}
