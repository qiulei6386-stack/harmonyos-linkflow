package minibox

import (
	"context"
	"errors"
	"io"
	"net"
	"net/netip"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"linkflow.local/mini-box/policy"
)

func newTest(t *testing.T, c Config, o Outbounds) *Engine {
	t.Helper()
	e, err := Open(c, o)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() {
		if err := e.Close(); err != nil {
			t.Error(err)
		}
	})
	return e
}

func TestNoFallback(t *testing.T) {
	var directCalls, proxyCalls atomic.Int64
	ctx := context.Background()
	e := newTest(t, Config{Default: policy.Direct, Rules: []policy.Rule{
		{Suffixes: []string{"proxy.test"}, Action: policy.Proxy},
		{CIDRs: []string{"192.0.2.0/24"}, Action: policy.Block},
	}}, Outbounds{
		Direct: func(context.Context, string, string) (net.Conn, error) { directCalls.Add(1); return nil, ErrOffline },
		Proxy:  func(context.Context, string, string) (net.Conn, error) { proxyCalls.Add(1); return nil, ErrOutbound },
	})
	for addr, want := range map[string]error{"A.Proxy.TEST.:443": ErrOutbound, "[::ffff:192.0.2.1]:8080": ErrBlocked, "notproxy.test:80": ErrOffline, "no-port": ErrAddress, "host:0": ErrAddress, "a/b:53": ErrAddress, "127.1:80": ErrAddress} {
		if _, err := e.DialContext(ctx, "tcp", addr); !errors.Is(err, want) {
			t.Fatalf("%s got %v, want %v", addr, err, want)
		}
	}
	if directCalls.Load() != 1 || proxyCalls.Load() != 1 {
		t.Fatal("unintended dial")
	}
	if _, err := Open(Config{}, Outbounds{}); !errors.Is(err, ErrConfig) {
		t.Fatal(err)
	}
	empty := newTest(t, Config{Default: policy.Proxy}, Outbounds{})
	if _, err := empty.DialContext(ctx, "udp", "x.test:53"); !errors.Is(err, ErrOutbound) {
		t.Fatal(err)
	}
}

func TestLateDialAndRepeatedEvents(t *testing.T) {
	for _, stop := range []bool{false, true} {
		started := make(chan struct{})
		gate := make(chan struct{})
		a, b := net.Pipe()
		e := newTest(t, Config{Default: policy.Direct, MaxConnections: 1}, Outbounds{Direct: func(ctx context.Context, _ string, _ string) (net.Conn, error) {
			close(started)
			<-gate
			if ctx.Err() == nil {
				t.Error("adapter not cancelled")
			}
			return a, nil
		}})
		_ = e.UpdateNetwork("a", true)
		done := make(chan error, 1)
		dial := func() error { _, err := e.DialContext(context.Background(), "tcp", "loop.test:80"); return err }
		go func() { done <- dial() }()
		<-started
		if e.Stats().Pending != 1 || dial() != ErrBusy {
			t.Fatal("unbounded pending")
		}
		before := e.Stats().Generation
		if err := e.UpdateNetwork("a", true); err != nil || e.Stats().Generation != before {
			t.Fatal("duplicate event")
		}
		want := ErrChanged
		if stop {
			want = ErrClosed
			_ = e.Close()
		} else {
			_ = e.UpdateNetwork("b", true)
		}
		close(gate)
		if err := <-done; err != want {
			t.Fatal(err)
		}
		_ = b.SetReadDeadline(time.Now().Add(time.Second))
		if _, err := b.Read(make([]byte, 1)); err != io.EOF {
			t.Fatal("late connector leaked", err)
		}
		_ = b.Close()
		s := e.Stats()
		if s.Active+s.Pending != 0 || s.Failed != 1 {
			t.Fatal(s)
		}
	}
}

func TestTransitionsAndBudget(t *testing.T) {
	e := newTest(t, Config{Default: policy.Direct}, Outbounds{Direct: func(context.Context, string, string) (net.Conn, error) {
		l, r := net.Pipe()
		_ = r.Close()
		return l, nil
	}})
	ctx := context.Background()
	for i := 0; i < 128; i++ {
		if err := e.UpdateNetwork("on", true); err != nil {
			t.Fatal(err)
		}
		c, err := e.DialContext(ctx, "tcp", "127.0.0.1:80")
		if err != nil {
			t.Fatal(err)
		}
		var wg sync.WaitGroup
		wg.Add(3)
		go func() { defer wg.Done(); _ = e.UpdateNetwork("off", false) }()
		go func() { defer wg.Done(); _ = c.Close() }()
		go func() { defer wg.Done(); _ = c.Close() }()
		wg.Wait()
		if _, err := e.DialContext(ctx, "tcp", "127.0.0.1:80"); err != ErrOffline {
			t.Fatal(err)
		}
		if s := e.Stats(); s.Active != 0 || s.Pending != 0 {
			t.Fatal(s)
		}
	}
	if err := e.Close(); err != nil {
		t.Fatal(err)
	}
	if err := e.UpdateNetwork("new", true); err != ErrClosed {
		t.Fatal(err)
	}
	if s := e.Stats(); s.Opened != 128 || !s.Closed || s.Online {
		t.Fatal(s)
	}
}

func TestRealLoopback(t *testing.T) {
	ctx, cancel := context.WithTimeout(context.Background(), 4*time.Second)
	defer cancel()
	e := newTest(t, Config{Default: policy.Direct}, Outbounds{Direct: (&net.Dialer{}).DialContext})
	server, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer server.Close()
	wait := make(chan error, 1)
	go func() {
		c, err := server.Accept()
		if err == nil {
			defer c.Close()
			_, err = io.CopyN(c, c, 4)
		}
		wait <- err
	}()
	c, err := e.DialContext(ctx, "tcp", server.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	_ = c.SetDeadline(time.Now().Add(2 * time.Second))
	if _, err = c.Write([]byte("echo")); err != nil {
		t.Fatal(err)
	}
	buf := make([]byte, 4)
	if _, err = io.ReadFull(c, buf); err != nil || string(buf) != "echo" {
		t.Fatal(err)
	}
	if err = <-wait; err != nil {
		t.Fatal(err)
	}
	s := e.Stats()
	if s.Active != 1 || s.Sent != 4 || s.Received != 4 {
		t.Fatal(s)
	}
	_ = e.UpdateNetwork("next", true)
	if _, err = c.Write(buf); err == nil {
		t.Fatal("stale write")
	}
	if e.Stats().Active != 0 {
		t.Fatal("not retired")
	}
}

func testQuery() []byte {
	return []byte{1, 2, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 1, 'a', 4, 't', 'e', 's', 't', 0, 0, 1, 0, 1}
}

func TestDNSBoundToProxy(t *testing.T) {
	var calls atomic.Int64
	e := newTest(t, Config{Default: policy.Direct, Rules: []policy.Rule{{Suffixes: []string{"test"}, Action: policy.Proxy}}, ProxyDNS: netip.MustParseAddrPort("192.0.2.1:53")}, Outbounds{
		Direct: func(context.Context, string, string) (net.Conn, error) {
			t.Error("direct leak")
			return nil, ErrBlocked
		},
		Proxy: func(_ context.Context, network, address string) (net.Conn, error) {
			if network != "tcp" || address != "192.0.2.1:53" {
				t.Error("wrong DNS path")
			}
			calls.Add(1)
			a, b := net.Pipe()
			go func() {
				defer b.Close()
				buf := make([]byte, len(testQuery())+2)
				if _, err := io.ReadFull(b, buf); err == nil {
					buf[4] |= 0x80
					_, _ = b.Write(buf)
				}
			}()
			return a, nil
		},
	})
	r, err := e.ExchangeDNS(context.Background(), testQuery())
	if err != nil || len(r) != len(testQuery()) || calls.Load() != 1 || e.Stats().Active != 0 {
		t.Fatal(err, e.Stats())
	}
}
