package minibox

import (
	"context"
	"encoding/binary"
	"net/netip"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"
)

// Simulated 12 h without external traffic, including a duplicate or changed network.
// Only in-memory pipes. The two names share an address, the new answer changes at wake.
func TestReviewIdleWake(t *testing.T) {
	for _, path := range []string{"same", "handover", "offline"} {
		t.Run(path, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				var suffix atomic.Uint32
				suffix.Store(11)
				r := &dcResolver{conns: map[string]int{}, answerFor: func(string) netip.Addr { return netip.AddrFrom4([4]byte{198, 51, 100, byte(suffix.Load())}) }}
				e := dcEngine(t, r)
				query := func(id uint16, name string, want byte) {
					t.Helper()
					a, err := e.ExchangeDNS(context.Background(), dcQuery(id, name, 1))
					if err != nil || len(a) < 16 || binary.BigEndian.Uint16(a) != id || a[len(a)-1] != want {
						t.Fatalf("unexpected response %d: %v", id, err)
					}
				}
				query(1, "a.test", 11)
				query(2, "v.youtube.com", 11)
				synctest.Wait()
				initial := e.DNSCounters()
				time.Sleep(6 * time.Hour)
				token := "1/WIFI/wlan0"
				if path == "handover" {
					token = "2/WIFI/wlan0"
				}
				if path == "offline" {
					token = ""
				}
				for i := 0; i < 50; i++ {
					if err := e.UpdateNetwork(token, path != "offline"); err != nil {
						t.Fatal(err)
					}
				}
				time.Sleep(6 * time.Hour)
				if path == "offline" {
					if err := e.UpdateNetwork("3/WIFI/wlan0", true); err != nil {
						t.Fatal(err)
					}
				}
				synctest.Wait()
				if e.DNSCounters() != initial || e.Stats().Active != 0 || e.Stats().Pending != 0 {
					t.Fatal("unexpected activity at rest")
				}
				suffix.Store(12)
				query(3, "v.youtube.com", 12)
				query(4, "a.test", 12)
				query(5, "v.youtube.com", 12)
				if e.DNSCounters().Upstream != 4 || e.DNSCounters().Cached != 1 || r.count("A") != 2 || r.count("B") != 2 {
					t.Fatal("bad recovery counts")
				}
				for _, netw := range []string{"tcp", "udp"} {
					before := r.count("B")
					c, err := e.DialFlow(context.Background(), netw, netip.MustParseAddrPort("198.51.100.12:443"), "")
					if err != nil {
						t.Fatal(err)
					}
					_ = c.Close()
					if r.count("B") != before+1 || r.count("direct") != 0 {
						t.Errorf("%s recovered under wrong exit", netw)
					}
				}
				_ = e.Close()
				synctest.Wait()
				if s := e.Stats(); s.Active != 0 || s.Pending != 0 || !s.Closed {
					t.Fatal(s)
				}
				t.Log("virtual_hours=12 duplicate_events=50 idle_upstream=0 wake_dns=2 wake_hits=1 active=0 pending=0")
			})
		})
	}
}
