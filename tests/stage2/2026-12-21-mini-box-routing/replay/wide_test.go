package minibox

import (
	"context"
	"net/netip"
	"testing"
	"time"
)

// Rebinding an unusually wide address set to the primary must release every tag.
// Sizes span the short inline buffer and the first two map growth thresholds.
func TestReviewWideRebind(t *testing.T) {
	for _, size := range []int{1, 4, 5, 9, 32, 65} {
		e := dcEngine(t, &dcResolver{conns: map[string]int{}})
		if !e.namedExits || !e.transportIndependent {
			t.Fatal("fixture must use named exits with independent transport")
		}
		q := dcQuery(7, "a.test", 1)
		var records [][]byte
		ips := []netip.Addr{}
		for j := 1; j <= size; j++ {
			ip := [4]byte{198, 51, 100, byte(j)}
			ips = append(ips, netip.AddrFrom4(ip))
			records = append(records, dcRecord(1, 300, ip[:]))
		}
		now := time.Now()
		reply := dcReply(q, 0, false, records...)
		for _, exit := range []string{"x1", "", "x1", ""} {
			hit := cachedAnswer{reply: reply, stored: now, expires: now.Add(5 * time.Minute), generation: e.Stats().Generation, keep: true, exit: exit}
			_, live, err := e.settleCached(context.Background(), q, hit, hit.generation, func() time.Time { return now })
			if err != nil || !live {
				t.Fatalf("size %d: %v", size, err)
			}
			for _, ip := range ips {
				if tag, ok := e.routes.proxiedExit(ip, now); tag != exit || ok != (exit != "") {
					t.Fatalf("size %d: entry %v should have tag %q, got %q, live %t", size, ip, exit, tag, ok)
				}
			}
		}
		_ = e.Close()
		t.Logf("records=%d toggles=4", size)
	}
}
