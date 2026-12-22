package minibox

import (
	"context"
	"errors"
	"io"
	"net"
	"sync"
	"testing"
	"testing/synctest"
	"time"
)

// Test only. Virtual time and in-memory pipes. Requires Go 1.25+.
func TestHostSoftDNSStress(t *testing.T) {
	for _, scenario := range []string{"cancel", "caller-timeout", "resolver-timeout", "stop", "change", "reset", "cancel-and-reset", "change-and-reset"} {
		t.Run(scenario, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				e, peers := batchEngine(t)
				q := paddedResetQuery()
				var ctx context.Context
				var cancel context.CancelFunc
				if scenario == "caller-timeout" {
					ctx, cancel = context.WithTimeout(t.Context(), 50*time.Millisecond)
				} else {
					ctx, cancel = context.WithCancel(t.Context())
				}
				defer cancel()
				first := batchAsk(ctx, e, q)
				second := batchAsk(t.Context(), e, q)
				drain := func(c net.Conn) {
					t.Helper()
					t.Cleanup(func() { c.Close() })
					if _, err := io.ReadFull(c, make([]byte, len(q))); err != nil {
						t.Fatal(err)
					}
				}
				drain(batchNext(t, peers))
				drain(batchNext(t, peers))
				if s := e.Stats(); s.Active != 2 || s.Pending != 0 {
					t.Fatal(s)
				}
				var a, b error = ErrChanged, ErrChanged
				parallel := func(action func()) {
					var wg sync.WaitGroup
					wg.Go(e.ResetDNS)
					wg.Go(action)
					wg.Wait()
				}
				switch scenario {
				case "cancel":
					cancel()
					a = context.Canceled
				case "caller-timeout":
					time.Sleep(time.Second)
					a = context.DeadlineExceeded
				case "resolver-timeout":
					time.Sleep(6 * time.Second)
					a = context.DeadlineExceeded
					b = context.DeadlineExceeded
				case "stop":
					_ = e.Close()
				case "change":
					_ = e.UpdateNetwork("other", true)
				case "reset":
					e.ResetDNS()
				case "cancel-and-reset":
					parallel(cancel)
				case "change-and-reset":
					parallel(func() { _ = e.UpdateNetwork("other", true) })
				}
				got := batchNext(t, first)
				if got.packet != nil || (!errors.Is(got.err, a) && !(scenario == "cancel-and-reset" && errors.Is(got.err, context.Canceled))) {
					t.Errorf("first query: want %v got %v", a, got.err)
				}
				if scenario == "cancel" || scenario == "caller-timeout" {
					synctest.Wait()
					if s := e.Stats(); s.Active != 1 || s.Pending != 0 {
						t.Fatal(s)
					}
					e.ResetDNS()
				}
				got = batchNext(t, second)
				if got.packet != nil || !errors.Is(got.err, b) {
					t.Errorf("second query: want %v got %v", b, got.err)
				}
				synctest.Wait()
				if s := e.Stats(); s.Active != 0 || s.Pending != 0 || s.Opened != 2 {
					t.Fatal(s)
				}
				if s := e.DNSCounters(); s.Stored != 0 || s.Upstream != 2 || s.Cached != 0 || s.Queries != 2 {
					t.Fatal(s)
				}
			})
		})
	}
}
