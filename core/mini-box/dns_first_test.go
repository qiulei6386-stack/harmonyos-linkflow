//go:build go1.25

package minibox

import (
	"context"
	"errors"
	"io"
	"net"
	"net/netip"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	"linkflow.local/mini-box/policy"
)

// The first resolver socket keeps reading but never returns its first answer.
// All subsequent dials succeed. A waiting user should not need to leave the
// phone idle for ten seconds to get off this silent connection.
// Uses the existing shareNode and shareQuery fixtures from dns_share_test.go.
func TestReviewFirstSilentResolver(t *testing.T) {
	for _, test := range []struct {
		name string
		wait time.Duration
	}{{"idle_control", 11 * time.Second}, {"continuous", 0}} {
		t.Run(test.name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				var dials atomic.Int32
				n := &shareNode{dials: map[string]int{}}
				usable := n.dial("")
				proxy := func(ctx context.Context, network, dest string) (net.Conn, error) {
					if dials.Add(1) > 1 {
						return usable(ctx, network, dest)
					}
					c, p := net.Pipe()
					go func() { defer p.Close(); _, _ = io.Copy(io.Discard, p) }()
					return c, nil
				}
				e, err := Open(Config{Default: policy.Proxy, ProxyDNS: netip.MustParseAddrPort("192.0.2.53:53")}, Outbounds{Proxy: proxy})
				if err != nil {
					t.Fatal(err)
				}
				defer e.Close()
				for i, name := range []string{"one.test", "two.test", "three.test"} {
					if i == 1 {
						time.Sleep(test.wait)
					}
					start := time.Now()
					_, err = e.ExchangeDNS(t.Context(), shareQuery(name))
					t.Logf("query=%d elapsed=%v dials=%d shared=%d error=%v", i+1, time.Since(start), dials.Load(), e.Stats().SharedDNS, err)
					if i == 0 {
						if !errors.Is(err, context.DeadlineExceeded) || time.Since(start) != dnsShareLimit {
							t.Fatalf("initial timeout should consume one resolver budget: %v after %v", err, time.Since(start))
						}
						continue
					}
					if dials.Load() != 2 {
						t.Fatalf("expected only one replacement across both lookups, got %d total dials", dials.Load())
					}
					if err != nil {
						t.Errorf("query %d: healthy replacement was available but lookup failed: %v", i+1, err)
					}
				}
			})
		})
	}
}

// A caller's deadline expires between connection setup and the first answer.
// That caller must not retire a healthy stream that is still answering others.
func TestShortCallerBudgetDoesNotRetireResolver(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		n := &shareNode{}
		e := shareEngine(t, n)
		defer e.Close()
		ctx, cancel := context.WithTimeout(t.Context(), shareSetup+shareAnswer/2)
		defer cancel()
		if _, err := e.ExchangeDNS(ctx, shareQuery("early.test")); !errors.Is(err, context.DeadlineExceeded) {
			t.Fatalf("caller failed to time out: %v", err)
		}
		if _, err := e.ExchangeDNS(t.Context(), shareQuery("later.test")); err != nil {
			t.Fatal(err)
		}
		if dials, _, asked := n.took(); dials != 1 || asked != 2 {
			t.Fatalf("caller deadline disrupted shared DNS: dials=%d asked=%d", dials, asked)
		}
	})
}
