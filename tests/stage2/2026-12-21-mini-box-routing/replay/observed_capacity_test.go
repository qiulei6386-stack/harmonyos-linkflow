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
)

func TestObserveCachedCapacity(t *testing.T) {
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

	for i := range count {
		q := testQuery()
		q[1] = byte(i + 1)
		packet, err := e.ExchangeDNS(context.Background(), q)
		if err != nil || len(packet) < 2 || packet[1] != byte(i+1) {
			t.Fatal("cached packet missing or mismatched")
		}
	}
	stats := e.DNSCounters()
	t.Logf("resolver calls=%d cached=%d active=%d pending=%d", calls.Load(), stats.Cached, e.Stats().Active, e.Stats().Pending)
	if calls.Load() != 2 || stats.Cached != count || e.Stats().Active != 0 || e.Stats().Pending != 0 {
		t.Error("unexpected counters")
	}
}
