package minibox

import (
	"context"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/netip"
	"sync/atomic"
	"testing"
	"time"

	"linkflow.local/mini-box/policy"
)

func TestRouteGuardSharedCapacity(t *testing.T) {
	const count = 32
	var calls atomic.Int64
	resolver := netip.MustParseAddrPort("192.0.2.53:53")
	cfg := guardConfig()
	cfg.ProxyDNS = resolver
	peers := make(chan net.Conn, count)
	e := newTest(t, cfg, Outbounds{Proxy: func(_ context.Context, network, target string) (net.Conn, error) {
		if network != "tcp" || target != resolver.String() {
			return nil, ErrOutbound
		}
		calls.Add(1)
		a, b := net.Pipe()
		peers <- b
		return a, nil
	}})
	fillGuard(&e.routes, maxProxiedAddrs-1, time.Now().Add(time.Hour))
	run := func(wantErr bool) {
		var pending [count]<-chan batchResult
		for i := range pending {
			q := testQuery()
			q[1] = byte(i + 1)
			pending[i] = batchAsk(context.Background(), e, q)
		}
		p := batchNext(t, peers)
		defer p.Close()
		_ = p.SetDeadline(time.Now().Add(3 * time.Second))
		frame := make([]byte, 2+len(testQuery()))
		if _, err := io.ReadFull(p, frame); err != nil {
			t.Fatal(err)
		}
		batchWait(t, e, count)
		frame[4] |= 0x80
		frame[9] = 3
		for _, last := range []byte{7, 8, 7} {
			frame = append(frame, routeRecord(1, 1800, []byte{203, 0, 113, last})...)
		}
		binary.BigEndian.PutUint16(frame, uint16(len(frame)-2))
		if _, err := p.Write(frame); err != nil {
			t.Fatal(err)
		}
		for i, result := range pending {
			got := batchNext(t, result)
			if wantErr {
				if !errors.Is(got.err, ErrRouteLimit) || got.packet != nil {
					t.Fatalf("partial result for client %d: %v", i, got.err)
				}
			} else if got.err != nil || len(got.packet) != len(frame)-2 || got.packet[1] != byte(i+1) {
				t.Fatalf("reply %d: %v", i, got.err)
			}
		}
		batchWait(t, e, 0)
	}
	run(true)
	if len(e.routes.until) != maxProxiedAddrs-1 {
		t.Fatal("failed batch left a partial mapping")
	}
	delete(e.routes.until, netip.MustParseAddr("198.18.0.0"))
	run(false)
	if len(e.routes.until) != maxProxiedAddrs || calls.Load() != 2 {
		t.Fatal("capacity recovery, deduplication or coalescing failed")
	}
	for _, dst := range []string{"203.0.113.7", "203.0.113.8"} {
		if !e.routes.proxied(netip.MustParseAddr(dst), time.Now()) {
			t.Error("missing retained address")
		}
	}
	// A known answer can be refreshed without evicting anything: within its lifetime from memory (every
	// client answered, no resolver call, the full table re-bound in place), and once it has expired from the
	// resolver again.
	for i := range count {
		q := testQuery()
		q[1] = byte(i + 1)
		packet, err := e.ExchangeDNS(context.Background(), q)
		if err != nil || len(packet) < 2 || packet[1] != byte(i+1) {
			t.Fatalf("remembered reply %d: %v", i, err)
		}
	}
	if calls.Load() != 2 || e.DNSCounters().Cached != count || len(e.routes.until) != maxProxiedAddrs ||
		e.Stats().Pending != 0 || e.Stats().Active != 0 {
		t.Error("cache hits on a full table did DNS work or changed the table")
	}
	expireAnswers(e)
	run(false)
	if calls.Load() != 3 || len(e.routes.until) != maxProxiedAddrs || e.Stats().Pending != 0 || e.Stats().Active != 0 {
		t.Error("unexpected extra DNS work")
	}
}

func TestRouteGuardLateCommit(t *testing.T) {
	for _, op := range []string{"switch", "close", "cancel"} {
		t.Run(op, func(t *testing.T) {
			e, _ := guardedEngine(t, guardConfig())
			old := e.Stats().Generation
			ctx, cancel := context.WithCancel(context.Background())
			defer cancel()
			want := ErrChanged
			run := func(context.Context, []byte, func(context.Context, string) (net.Conn, error)) ([]byte, error) {
				switch op {
				case "switch":
					_ = e.UpdateNetwork("other", true)
				case "close":
					_ = e.Close()
				case "cancel":
					cancel()
					want = context.Canceled
				}
				return routeReply(0, routeRecord(1, 700, []byte{203, 0, 113, 9})), nil
			}
			reply, err := e.resolve(ctx, testQuery(), old, policy.Proxy, e.proxyDNS, run)
			if !errors.Is(err, want) || reply != nil || len(e.routes.until) != 0 {
				t.Fatalf("late result published after %s: %v", op, err)
			}
		})
	}
}

func TestRouteGuardAddressRules(t *testing.T) {
	e, d := guardedEngine(t, guardConfig())
	scoped := netip.MustParseAddrPort("[::ffff:203.0.113.9%test]:443")
	if _, err := e.DialFlow(context.Background(), "tcp", scoped, ""); !errors.Is(err, ErrAddress) || d.direct.Load() != 0 {
		t.Fatal("mapped address lost its zone before validation")
	}
	for _, rule := range []policy.Rule{
		{Action: policy.Direct, CIDRs: []string{"203.0.113.0/24"}},
		{Action: policy.Direct, Ports: []uint16{443}},
		{Action: policy.Direct, Network: "tcp"},
	} {
		cfg := Config{Default: policy.Proxy, Rules: []policy.Rule{rule}}
		e, d := guardedEngine(t, cfg, routeRecord(1, 1800, []byte{203, 0, 113, 9}))
		if _, err := e.ExchangeDNS(context.Background(), testQuery()); err != nil {
			t.Fatal(err)
		}
		_, _ = e.DialContext(context.Background(), "tcp", "203.0.113.9:443")
		_, _ = e.DialContext(context.Background(), "tcp", "203.0.113.10:443")
		if d.proxy.Load() != 1 || d.direct.Load() != 1 {
			t.Errorf("rule=%+v proxy=%d direct=%d", rule, d.proxy.Load(), d.direct.Load())
		}
	}
}
