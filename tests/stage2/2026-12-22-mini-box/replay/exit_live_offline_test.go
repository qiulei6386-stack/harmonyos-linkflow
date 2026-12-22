//go:build go1.25

package minibox

import (
	"context"
	"encoding/binary"
	"io"
	"linkflow.local/mini-box/policy"
	"net"
	"net/netip"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"
)

// Exercise exported Engine methods only. Fake time elapses inside the standard
// library test bubble. The adapters answer synthetic DNS using memory pipes.
func TestOfflineExitLifetimePublic(t *testing.T) {
	for _, variant := range []string{"fresh", "cache-hit", "dns-reset", "network-change"} {
		t.Run(variant, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				resolver := netip.MustParseAddrPort("192.0.2.53:53")
				dst := netip.MustParseAddrPort("198.51.100.9:443")
				var a, b, direct atomic.Int32
				dial := func(counter *atomic.Int32, ttl uint32) DialFunc {
					return func(_ context.Context, nw, target string) (net.Conn, error) {
						c, p := net.Pipe()
						if target != resolver.String() {
							counter.Add(1)
							_ = p.Close()
							return c, nil
						}
						go func() {
							defer p.Close()
							var size [2]byte
							if _, err := io.ReadFull(p, size[:]); err != nil {
								return
							}
							q := make([]byte, binary.BigEndian.Uint16(size[:]))
							if _, err := io.ReadFull(p, q); err != nil {
								return
							}
							answer := dcReply(q, 0, false, dcRecord(1, ttl, dst.Addr().AsSlice()))
							_, _ = p.Write(append(binary.BigEndian.AppendUint16(nil, uint16(len(answer))), answer...))
						}()
						return c, nil
					}
				}
				e, err := Open(Config{
					Default: policy.Direct, ProxyDNS: resolver,
					Rules: []policy.Rule{{Action: policy.Proxy, Domains: []string{"first.example.test"}}, {Action: policy.Proxy, Outbound: "x1", Domains: []string{"next.example.test"}}},
				}, Outbounds{Direct: dial(&direct, 60), Proxy: dial(&a, 3600), Extra: map[string]DialFunc{"x1": dial(&b, 600)}})
				if err != nil {
					t.Fatal(err)
				}
				defer e.Close()
				ctx := context.Background()
				resolve := func(id uint16, name string) {
					t.Helper()
					if _, err := e.ExchangeDNS(ctx, dcQuery(id, name, 1)); err != nil {
						t.Fatal(err)
					}
				}
				send := func(label string, na, nb, nd int32) {
					t.Helper()
					for _, nw := range []string{"tcp", "udp"} {
						c, err := e.DialFlow(ctx, nw, dst, "")
						if err != nil {
							t.Fatal(err)
						}
						_ = c.Close()
					}
					aa, bb, dd := a.Swap(0), b.Swap(0), direct.Swap(0)
					if aa != na || bb != nb || dd != nd {
						t.Errorf("%s: got A=%d B=%d direct=%d; want %d/%d/%d", label, aa, bb, dd, na, nb, nd)
					}
				}
				resolve(1, "first.example.test")
				time.Sleep(time.Second)
				resolve(2, "next.example.test")
				time.Sleep(4 * time.Minute)
				send("both alive", 0, 2, 0)
				switch variant {
				case "cache-hit":
					resolve(3, "next.example.test")
					if e.DNSCounters().Cached != 1 {
						t.Fatal("expected cache hit")
					}
				case "dns-reset":
					e.ResetDNS()
				case "network-change":
					if err := e.UpdateNetwork("next", true); err != nil {
						t.Fatal(err)
					}
				}
				time.Sleep(11 * time.Minute)
				send("only A alive", 2, 0, 0)
				time.Sleep(46 * time.Minute)
				send("both expired", 0, 0, 2)
			})
		})
	}
}
