package minibox

import (
	"context"
	"encoding/binary"
	"fmt"
	"io"
	"linkflow.local/mini-box/policy"
	"net"
	"net/netip"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"
)

// All connections are net.Pipe pairs. Each resolver transaction carries a unique
// last octet, revealing fresh resolutions without relying on the engine's counters.
type independentProbe struct {
	e                     *Engine
	dials, primary, extra atomic.Int32
}

func independentOpen(t *testing.T) *independentProbe {
	t.Helper()
	p := new(independentProbe)
	dns := netip.MustParseAddrPort("192.0.2.53:53")
	dial := func(count *atomic.Int32) DialFunc {
		return func(_ context.Context, network, addr string) (net.Conn, error) {
			a, b := net.Pipe()
			if addr != dns.String() {
				count.Add(1)
				b.Close()
				return a, nil
			}
			n := byte(p.dials.Add(1))
			go func() {
				defer b.Close()
				var size [2]byte
				if _, err := io.ReadFull(b, size[:]); err != nil {
					return
				}
				q := make([]byte, binary.BigEndian.Uint16(size[:]))
				if _, err := io.ReadFull(b, q); err != nil {
					return
				}
				q[2], q[3], q[7] = 0x81, 0x80, 1
				ans := append(q, 0xc0, 12, 0, 1, 0, 1, 0, 0, 0, 4, 0, 4, 198, 51, 100, n)
				_, _ = b.Write(append(binary.BigEndian.AppendUint16(nil, uint16(len(ans))), ans...))
			}()
			return a, nil
		}
	}
	var err error
	p.e, err = Open(Config{Default: policy.Proxy, ProxyDNS: dns, Rules: []policy.Rule{{Action: policy.Proxy, Outbound: "x1", Suffixes: []string{"ex.test"}}}}, Outbounds{Proxy: dial(&p.primary), Extra: map[string]DialFunc{"x1": dial(&p.extra)}})
	if err != nil {
		t.Fatal(err)
	}
	if err := p.e.UpdateNetwork("one", true); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = p.e.Close() })
	return p
}

func independentQuestion(id byte) []byte {
	return []byte{0, id, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 2, 'e', 'x', 4, 't', 'e', 's', 't', 0, 0, 1, 0, 1}
}

func (p *independentProbe) check(t *testing.T, id, wantIP byte, ttl uint32) {
	t.Helper()
	ans, err := p.e.ExchangeDNS(context.Background(), independentQuestion(id))
	if err != nil || len(ans) < 16 {
		t.Fatalf("lookup %d: len=%d err=%v", id, len(ans), err)
	}
	gotTTL, oct := binary.BigEndian.Uint32(ans[len(ans)-10:]), ans[len(ans)-1]
	t.Logf("id=%d answer=.%d ttl=%d pipe-dials=%d", id, oct, gotTTL, p.dials.Load())
	if ans[1] != id || oct != wantIP || gotTTL != ttl || p.dials.Load() != int32(wantIP) {
		t.Errorf("want id=%d IP=.%d ttl=%d and %d resolver opens, got id=%d IP=.%d ttl=%d opens=%d", id, wantIP, ttl, wantIP, ans[1], oct, gotTTL, p.dials.Load())
	}
}

func (p *independentProbe) pause(t *testing.T, phase string) func() error {
	t.Helper()
	start, release := make(chan struct{}), make(chan struct{})
	done := make(chan error, 1)
	ctx := context.WithValue(context.Background(), "dns-independent-"+phase, func() { close(start); <-release })
	go func() { _, err := p.e.ExchangeDNS(ctx, independentQuestion(10)); done <- err }()
	select {
	case <-start:
	case err := <-done:
		t.Fatalf("pause missing %v", err)
	case <-time.After(time.Second):
		t.Fatal("pause timeout")
	}
	return func() error {
		close(release)
		select {
		case err := <-done:
			return err
		case <-time.After(time.Second):
			return fmt.Errorf("release timeout")
		}
	}
}

func TestIndependentDNSGeneration(t *testing.T) {
	for _, phase := range []string{"snapshot", "delivery"} {
		t.Run(phase, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				p := independentOpen(t)
				if phase == "snapshot" {
					p.check(t, 1, 1, 4)
				}
				finish := p.pause(t, phase)
				if err := p.e.UpdateNetwork("two", true); err != nil {
					t.Fatal(err)
				}
				p.check(t, 2, 2, 4)
				p.check(t, 3, 2, 4)
				err := finish()
				t.Logf("old caller result: %v", err)
				if phase == "snapshot" && err == nil {
					t.Error("a pre-switch lookup should not return a result")
				}
				p.check(t, 4, 2, 4) // old call cannot evict or overwrite a new generation's cached answer
			})
		})
	}
}

func TestIndependentDNSExpiry(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		p := independentOpen(t)
		p.check(t, 1, 1, 4)
		for i := byte(1); i <= 3; i++ {
			time.Sleep(time.Second)
			p.check(t, i+1, 1, 4-uint32(i))
		}
		time.Sleep(time.Second)
		p.check(t, 5, 2, 4)
		if got := p.e.DNSCounters(); got.Queries != 5 || got.Cached != 3 || got.Upstream != 2 {
			t.Errorf("counters %+v", got)
		}
	})
}

func TestIndependentDNSDelayedWaiter(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		p := independentOpen(t)
		finish := p.pause(t, "delivery")
		time.Sleep(3 * time.Second)
		p.check(t, 2, 1, 1) // shared answer should already have been published
		if err := finish(); err != nil {
			t.Fatal(err)
		}
		time.Sleep(time.Second)
		p.check(t, 3, 2, 4) // delayed delivery must not restart the TTL
	})
}

func TestIndependentDNSAddressRetention(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		p := independentOpen(t)
		p.check(t, 1, 1, 4)
		time.Sleep(3 * time.Second)
		p.check(t, 2, 1, 1)
		dest := netip.MustParseAddrPort("198.51.100.1:443")
		dial := func() {
			c, err := p.e.DialFlow(context.Background(), "tcp", dest, "")
			if err != nil {
				t.Fatal(err)
			}
			_ = c.Close()
		}
		dial()
		if p.extra.Load() != 1 {
			t.Fatal("initial IP-only dial did not use named exit")
		}
		time.Sleep(597*time.Second + 500*time.Millisecond)
		dial()
		if p.primary.Load() != 1 {
			t.Error("cache hit extended IP affinity beyond ten minutes from the fresh answer")
		}
	})
}

// Emulate a suspended reader resuming with only one second left or after expiry.
// A new same-generation lookup must not be invalidated by a delayed old reader.
func TestReviewReadDelay(t *testing.T) {
	for _, mode := range []string{"short", "expired", "newer"} {
		t.Run(mode, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				p := independentOpen(t)
				p.check(t, 1, 1, 4)
				first := true
				ctx := context.WithValue(context.Background(), "dns-independent-cachewait", func() {
					if !first {
						return
					}
					first = false
					if mode == "short" {
						time.Sleep(3 * time.Second)
						return
					}
					time.Sleep(5 * time.Second)
					if mode == "newer" {
						p.check(t, 2, 2, 4)
					}
				})
				ans, err := p.e.ExchangeDNS(ctx, independentQuestion(20))
				if first {
					t.Fatal("delay anchor missing")
				}
				if err != nil {
					if mode == "short" {
						t.Fatal(err)
					}
					t.Log("stale lookup refused", err)
					p.check(t, 21, 2, 4)
					return
				}
				if len(ans) < 16 || ans[1] != 20 {
					t.Fatal("invalid answer")
				}
				ttl, oct := binary.BigEndian.Uint32(ans[len(ans)-10:]), ans[len(ans)-1]
				t.Logf("resumed reader: ttl=%d suffix=%d upstream=%d", ttl, oct, p.dials.Load())
				if mode == "short" {
					if ttl != 1 || oct != 1 || p.dials.Load() != 1 {
						t.Error("remaining lifetime not charged to reader")
					}
				} else if ttl > 4 || oct != 2 || p.dials.Load() != 2 {
					t.Error("expired or redundant response")
				}
			})
		})
	}
}
