//go:build singbox && linux

package engine

import (
	"context"
	"errors"
	"io"
	"net"
	"net/netip"
	"sync/atomic"
	"testing"
	"time"

	"github.com/anytls/sing-anytls/padding"

	minibox "linkflow.local/mini-box"
	"linkflow.local/mini-box/nodedial"
)

// The same path as TestRealTunThroughNamedNodes for AnyTLS, whose connections outlive their flows: flows reuse them,
// a network change ends them, and none is left when the session stops.
func TestRealTunThroughNamedAnyTLSNode(t *testing.T) {
	requireRealTun(t)
	anyTLSLibrary(t)
	miniTestProtector(t, func(int) int32 { return 0 })
	fd, ip := realTun(t)
	ip("link", "set", "lo", "up")
	ip("route", "add", "198.51.100.8/32", "dev", "lf-test0")
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	certificate, pool := testCertificate(t, "tls.example.test")
	serve := (&anyTLSNode{service: &nodeService{}}).accept(t, certificate, padding.DefaultPaddingScheme, nil)
	go func() {
		for {
			c, err := ln.Accept()
			if err != nil {
				return
			}
			go serve(c)
		}
	}()
	var lookups, sockets atomic.Int32
	var address atomic.Value
	address.Store("203.0.113.21")
	nodes, err := nodedial.New(netip.MustParseAddrPort("192.0.2.3:53"), func(ctx context.Context, network, target string) (net.Conn, error) {
		now := address.Load().(string)
		switch target {
		case "192.0.2.3:53":
			lookups.Add(1)
			client, resolver := net.Pipe()
			go serveRoutedUDPDNS(resolver, netip.MustParseAddr(now))
			return client, nil
		case net.JoinHostPort(now, "443"):
			sockets.Add(1)
			return new(net.Dialer).DialContext(ctx, network, ln.Addr().String())
		}
		return nil, errors.New("nothing listens there")
	})
	if err != nil {
		t.Fatal(err)
	}
	links := &miniNodeLinks{dial: nodes.DialContext, names: nodes}
	proxy, err := links.outbound(miniExit{Protocol: "anytls", AnyTLS: anyTLSOptions(nil)}, pool)
	if err != nil {
		t.Fatal(err)
	}
	direct := func(context.Context, string, string) (net.Conn, error) {
		t.Error("a proxied flow went direct")
		return nil, minibox.ErrOutbound
	}
	inst, err := startMiniLinked(StartParams{TunFd: fd}, routedMiniSpec(t, testPlan()), minibox.Outbounds{Proxy: proxy, Direct: direct}, nil, links)
	if err != nil {
		t.Fatal(err)
	}
	defer inst.Stop()
	exchange := func(network, target, text string) {
		t.Helper()
		c, err := net.DialTimeout(network, target, 3*time.Second)
		if err != nil {
			t.Fatal(err)
		}
		defer c.Close()
		_ = c.SetDeadline(time.Now().Add(5 * time.Second))
		if _, err = c.Write([]byte(text)); err != nil {
			t.Fatal(err)
		}
		got := make([]byte, len(text))
		if _, err = io.ReadFull(c, got); err != nil || string(got) != text {
			t.Fatalf("%s through the node: %q %v", network, got, err)
		}
	}
	request := "GET / HTTP/1.1\r\nHost: www.example.com\r\n\r\n"
	for range 3 {
		exchange("tcp", "198.51.100.8:443", request)
		// The node cannot be told that the client is done. Its connection is free once nothing more comes back.
		time.Sleep(miniTailQuiet + time.Second)
	}
	if l, s := lookups.Load(), sockets.Load(); l != 1 || s != 1 {
		t.Fatalf("%d lookups and %d connections for 3 requests", l, s)
	}
	for range 3 {
		exchange("udp", "198.51.100.8:9", "a datagram")
	}
	address.Store("203.0.113.22")
	before := sockets.Load()
	if _, _, err = inst.(*miniInstance).ApplyNetworkUpdate(NetworkUpdate{Bearer: "CELLULAR", IfaceName: "r0", NetID: 9, Available: true}); err != nil {
		t.Fatal(err)
	}
	exchange("tcp", "198.51.100.8:443", request)
	exchange("udp", "198.51.100.8:9", "a datagram")
	if l, s := lookups.Load(), sockets.Load(); l != 2 || s == before {
		t.Fatalf("after a network change: %d lookups, %d new connections", l, s-before)
	}
	_ = inst.Stop()
	p := links.pools[0]
	p.mu.Lock()
	defer p.mu.Unlock()
	if !p.closed || len(p.waiting) != 0 || p.timer != nil {
		t.Fatal("a connection outlived the session")
	}
}
