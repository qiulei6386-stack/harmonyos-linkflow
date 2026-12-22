package minibox

import (
	"context"
	"encoding/binary"
	"errors"
	"io"
	"linkflow.local/mini-box/policy"
	"net"
	"net/netip"
	"testing"
	"time"
)

func TestOfflineResetUnbatchedDNS(t *testing.T) {
	for _, scenario := range []string{"normal", "padded", "padded-network-change"} {
		t.Run(scenario, func(t *testing.T) {
			resolver := netip.MustParseAddrPort("192.0.2.53:53")
			peers := make(chan net.Conn, 2)
			e, err := Open(Config{MaxConnections: 1, Default: policy.Direct, DirectDNS: resolver}, Outbounds{Direct: func(_ context.Context, nw, target string) (net.Conn, error) {
				if nw != "udp" || target != resolver.String() {
					return nil, ErrOutbound
				}
				c, p := net.Pipe()
				peers <- p
				return c, nil
			}})
			if err != nil {
				t.Fatal(err)
			}
			defer e.Close()
			ctx, cancel := context.WithCancel(context.Background())
			defer cancel()
			q := dcQuery(1, "update.example.test", 1)
			if scenario != "normal" {
				const pad = 1200
				q[11] = 1
				q = append(q, 0, 0, 41, 0x10, 0, 0, 0, 0, 0)
				q = binary.BigEndian.AppendUint16(q, pad+4)
				q = binary.BigEndian.AppendUint16(q, 12)
				q = binary.BigEndian.AppendUint16(q, pad)
				q = append(q, make([]byte, pad)...)
			}
			old := batchAsk(ctx, e, q)
			p := batchNext(t, peers)
			defer p.Close()
			if _, err := io.ReadFull(p, make([]byte, len(q))); err != nil {
				t.Fatal(err)
			}
			if scenario == "padded-network-change" {
				if err = e.UpdateNetwork("new", true); err != nil {
					t.Fatal(err)
				}
			} else {
				e.ResetDNS()
			}
			select {
			case res := <-old:
				if !errors.Is(res.err, ErrChanged) {
					t.Fatalf("want ErrChanged, got %v", res.err)
				}
			case <-time.After(200 * time.Millisecond):
				s := e.Stats()
				fctx, end := context.WithTimeout(ctx, 100*time.Millisecond)
				defer end()
				_, freshErr := e.ExchangeDNS(fctx, dcQuery(2, "new.example.test", 1))
				t.Fatalf("stale reply pending 200 ms after reset, query bytes=%d active=%d, fresh lookup error=%v", len(q), s.Active, freshErr)
			}
			batchWait(t, e, 0)
			fresh := dcQuery(3, "new.example.test", 1)
			next := batchAsk(ctx, e, fresh)
			batchRead(t, peers).reply(t)
			batchCheck(t, next, fresh)
		})
	}
}
