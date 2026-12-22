package minibox

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"runtime"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"linkflow.local/mini-box/policy"
)

// Resets while more lookups wait than the coalescing table holds, with callers giving up and old answers
// arriving late. Every waiter is released, nothing stale is remembered, and app traffic is never touched.
func TestResetDNSUnderPressure(t *testing.T) {
	resolver := netip.MustParseAddrPort("192.0.2.53:53")
	oldIP, newIP := netip.MustParseAddr("198.51.100.1"), netip.MustParseAddr("198.51.100.2")
	var stall atomic.Bool
	stall.Store(true)
	var waiting atomic.Int32
	late := make(chan struct{}) // lets the old resolver answer after everything was reset
	var servers sync.WaitGroup
	appPeer := make(chan net.Conn, 1)
	dial := func(_ context.Context, _, target string) (net.Conn, error) {
		c, p := net.Pipe()
		if target != resolver.String() {
			appPeer <- p
			return c, nil
		}
		held := stall.Load()
		servers.Add(1)
		go func() {
			defer servers.Done()
			defer p.Close()
			var answers sync.WaitGroup
			defer answers.Wait()
			var writing sync.Mutex
			for {
				var size [2]byte
				if _, err := io.ReadFull(p, size[:]); err != nil {
					return
				}
				q := make([]byte, binary.BigEndian.Uint16(size[:]))
				if _, err := io.ReadFull(p, q); err != nil {
					return
				}
				if held {
					waiting.Add(1)
				}
				answers.Add(1)
				go func() {
					defer answers.Done()
					ip := newIP
					if held {
						<-late
						ip = oldIP
					}
					reply := dcReply(q, 0, false, dcRecord(1, 300, ip.AsSlice()))
					writing.Lock()
					defer writing.Unlock()
					_, _ = p.Write(append(binary.BigEndian.AppendUint16(nil, uint16(len(reply))), reply...))
				}()
			}
		}()
		return c, nil
	}
	e, err := Open(Config{Default: policy.Direct, ProxyDNS: resolver, MaxConnections: 400,
		Rules: []policy.Rule{{Action: policy.Proxy, Suffixes: []string{"example.test"}}}}, Outbounds{Proxy: dial, Direct: dial})
	if err != nil {
		t.Fatal(err)
	}
	defer e.Close()
	app, err := e.DialFlow(context.Background(), "tcp", netip.MustParseAddrPort("203.0.113.9:443"), "app.example.test")
	if err != nil {
		t.Fatal(err)
	}
	defer app.Close()
	peer := <-appPeer
	before := runtime.NumGoroutine()

	name := func(i int) string { return fmt.Sprintf("n%03d.example.test", i) }
	const total = 200 // the coalescing table holds 128: the rest runs outside it
	results := make(chan error, 2*total)
	quit, cancel := context.WithCancel(context.Background())
	defer cancel()
	for round := range 3 {
		waiting.Store(0)
		for i := range total {
			ctx := context.Background()
			if i%10 == 0 {
				ctx = quit // these callers give up
			}
			go func() {
				_, err := e.ExchangeDNS(ctx, dcQuery(uint16(i), name(i), 1))
				results <- err
			}()
		}
		for end := time.Now().Add(5 * time.Second); waiting.Load() < total; time.Sleep(time.Millisecond) {
			if time.Now().After(end) {
				t.Fatalf("round %d: only %d lookups waiting", round, waiting.Load())
			}
			if round > 0 && quit.Err() != nil && waiting.Load() >= total-total/10 {
				break // the callers that gave up do not ask again
			}
		}
		if round == 0 {
			cancel()
		}
		start := time.Now()
		for range 5 {
			e.ResetDNS() // several DNS changes in a row
		}
		for range total {
			select {
			case err := <-results:
				if !errors.Is(err, ErrChanged) && !errors.Is(err, context.Canceled) {
					t.Fatalf("round %d: %v", round, err)
				}
			case <-time.After(2 * time.Second):
				t.Fatalf("round %d: lookups still waiting %v after the reset", round, time.Since(start))
			}
		}
		if s := e.Stats(); s.Active != 1 || s.Pending != 0 {
			t.Fatalf("round %d: %+v, want only the app's flow", round, s)
		}
	}

	close(late)
	servers.Wait()
	stall.Store(false)
	for i := range total {
		reply, err := e.ExchangeDNS(context.Background(), dcQuery(uint16(i), name(i), 1))
		if err != nil || !bytes.HasSuffix(reply, newIP.AsSlice()) {
			t.Fatalf("%s: an old answer survived the resets: %x %v", name(i), reply, err)
		}
	}
	go func() { _, _ = app.Write([]byte("still here")) }()
	buf := make([]byte, 10)
	if _, err := io.ReadFull(peer, buf); err != nil || string(buf) != "still here" {
		t.Fatalf("the app's own connection was disturbed: %v", err)
	}
	for end := time.Now().Add(2 * time.Second); runtime.NumGoroutine() > before+4; time.Sleep(5 * time.Millisecond) {
		if time.Now().After(end) {
			t.Fatalf("goroutines %d, before %d", runtime.NumGoroutine(), before)
		}
	}
}
