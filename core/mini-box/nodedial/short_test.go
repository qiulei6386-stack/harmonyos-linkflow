package nodedial

import (
	"context"
	"net"
	"net/netip"
	"testing"
	"time"
)

// Isolate address selection and formatting, excluding DNS and socket creation.
func BenchmarkCachedNodeDial(b *testing.B) {
	conn, peer := net.Pipe()
	defer conn.Close()
	defer peer.Close()
	d, err := New(resolver, func(_ context.Context, _, address string) (net.Conn, error) {
		if address != "198.51.100.1:443" {
			b.Fatal(address)
		}
		return conn, nil
	})
	if err != nil {
		b.Fatal(err)
	}
	d.names["node.example.test"] = &record{
		addrs:   []netip.Addr{netip.MustParseAddr("198.51.100.1")},
		expires: time.Now().Add(time.Hour),
	}
	ctx := b.Context()
	b.ReportAllocs()
	for b.Loop() {
		if _, err := d.DialContext(ctx, "tcp", "node.example.test:443"); err != nil {
			b.Fatal(err)
		}
	}
}

func TestCachedNodePortsAndFailover(t *testing.T) {
	const first, second = "198.51.100.1", "198.51.100.2"
	h := &host{answer: []string{first, second}, ttl: 300, up: map[string]bool{first + ":443": true, first + ":8443": true, second + ":443": true, "[abcd::1]:443": true}}
	d := newDialer(t, h)
	for _, tc := range []struct{ node, want string }{
		{"1node.test:443", first + ":443"},
		{"1node.test:8443", first + ":8443"},
		{"1node.test:443", first + ":443"},
		{"[abcd::1]:443", "[abcd::1]:443"},
	} {
		c, err := d.DialContext(t.Context(), "tcp", tc.node)
		if err != nil {
			t.Fatal(err)
		}
		c.Close()
		if got, _ := h.took(); len(got) != 1 || got[0] != "tcp "+tc.want {
			t.Fatalf("dial %s: %v", tc.node, got)
		}
	}
	h.set(func() { delete(h.up, first+":443") })
	for range 2 {
		c, err := d.DialContext(t.Context(), "tcp", "1node.test:443")
		if err != nil {
			t.Fatal(err)
		}
		c.Close()
	}
	if got, lookups := h.took(); len(got) != 3 || got[0] != "tcp "+first+":443" || got[1] != "tcp "+second+":443" || got[2] != got[1] || lookups != 0 {
		t.Fatalf("failover: %v with %d lookups", got, lookups)
	}
}
