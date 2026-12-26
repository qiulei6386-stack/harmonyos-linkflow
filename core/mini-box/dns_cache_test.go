package minibox

import (
	"context"
	"encoding/binary"
	"fmt"
	"io"
	"net"
	"net/netip"
	"strings"
	"sync"

	"testing"
	"time"

	"linkflow.local/mini-box/policy"
)

// The DNS answer cache (dns_cache.go): lifetimes, aging, isolation, bounds, and its effect through the engine
// (resolver connections, and through the node TLS handshakes, opened for repeated and concurrent queries).
// Synthetic names and addresses; in-memory pipes only.

func dcQuery(id uint16, name string, qtype uint16) []byte {
	m := []byte{byte(id >> 8), byte(id), 1, 0, 0, 1, 0, 0, 0, 0, 0, 0}
	for _, label := range strings.Split(name, ".") {
		m = append(m, byte(len(label)))
		m = append(m, label...)
	}
	return append(m, 0, byte(qtype>>8), byte(qtype), 0, 1)
}

// dcReply answers q with the given records (type, TTL, data) and RCODE; opt adds an OPT record.
func dcReply(q []byte, rcode byte, opt bool, records ...[]byte) []byte {
	m := append([]byte(nil), q...)
	m[2], m[3] = m[2]|0x80, 0x80|rcode
	binary.BigEndian.PutUint16(m[6:], uint16(len(records)))
	for _, r := range records {
		m = append(m, r...)
	}
	if opt {
		m[11] = 1
		m = append(m, 0, 0, 41, 0x04, 0xd0, 0, 0, 0x80, 0, 0, 0) // OPT: root, UDP 1232, DO flag, no data
	}
	return m
}

func dcRecord(typ uint16, ttl uint32, data []byte) []byte {
	r := []byte{0xc0, 12, byte(typ >> 8), byte(typ), 0, 1}
	r = binary.BigEndian.AppendUint32(r, ttl)
	r = binary.BigEndian.AppendUint16(r, uint16(len(data)))
	return append(r, data...)
}

func dcTTLs(t *testing.T, m []byte) []uint32 {
	t.Helper()
	var ttls []uint32
	records := int(binary.BigEndian.Uint16(m[6:])) + int(binary.BigEndian.Uint16(m[8:])) + int(binary.BigEndian.Uint16(m[10:]))
	off := skipName(m, 12) + 4
	for i := 0; i < records; i++ {
		off = skipName(m, off)
		ttls = append(ttls, binary.BigEndian.Uint32(m[off+4:]))
		off += 10 + int(binary.BigEndian.Uint16(m[off+8:]))
	}
	return ttls
}

func TestAnswerLifetimeKeepsOnlyCompleteAnswers(t *testing.T) {
	q := dcQuery(7, "www.example.test", 1)
	a := dcRecord(1, 300, []byte{198, 51, 100, 7})
	cname := dcRecord(5, 60, []byte{3, 'c', 'd', 'n', 0xc0, 12})
	cases := []struct {
		name string
		m    []byte
		want time.Duration
	}{
		{"address", dcReply(q, 0, false, a), 300 * time.Second},
		{"the shortest record", dcReply(q, 0, false, cname, a), 60 * time.Second},
		{"capped", dcReply(q, 0, false, dcRecord(1, 86400, []byte{198, 51, 100, 7})), maxCachedAnswerTTL},
		{"OPT flags are not a lifetime", dcReply(q, 0, true, a), 300 * time.Second},
		{"zero lifetime", dcReply(q, 0, false, dcRecord(1, 0, []byte{198, 51, 100, 7})), 0},
		{"no address", dcReply(q, 0, false, cname), 0},
		{"name error", dcReply(q, 3, false), 0},
		{"server failure", dcReply(q, 2, false), 0},
		{"query, not a reply", q, 0},
		{"cut short", dcReply(q, 0, false, a)[:len(dcReply(q, 0, false, a))-2], 0},
		{"trailing bytes", append(dcReply(q, 0, false, a), 0), 0},
		{"too large", dcReply(q, 0, false, dcRecord(16, 300, make([]byte, maxCachedAnswerSize)), a), 0},
	}
	for _, c := range cases {
		if got := answerLifetime(c.m); got != c.want {
			t.Errorf("%s: %v, want %v", c.name, got, c.want)
		}
	}
	truncated := dcReply(q, 0, false, a)
	truncated[2] |= 0x02
	if answerLifetime(truncated) != 0 {
		t.Error("a truncated answer was kept")
	}

	aged := agedAnswer(dcReply(q, 0, true, cname, a), dcQuery(9, "www.example.test", 1), 45)
	if aged[0] != 0 || aged[1] != 9 {
		t.Fatal("the copy keeps the stored ID")
	}
	if got := dcTTLs(t, aged); got[0] != 15 || got[1] != 255 || got[2] != 0x8000 {
		t.Fatalf("aged lifetimes %v", got)
	}
	if got := dcTTLs(t, agedAnswer(dcReply(q, 0, false, a), q, 400)); got[0] != 0 {
		t.Fatalf("a lifetime went below zero: %v", got)
	}
}

func TestDNSAnswerCacheIsolationAndBounds(t *testing.T) {
	now := time.Unix(1_800_000_000, 0)
	q := dcQuery(1, "WWW.Example.TEST", 1)
	reply := dcReply(q, 0, false, dcRecord(1, 300, []byte{198, 51, 100, 7}))
	proxy := policy.Route{Action: policy.Proxy}
	var c dnsAnswerCache
	key := dnsCacheKey(q, proxy, false)
	c.put(key, 3, reply, now)
	if got := c.get(dnsCacheKey(dcQuery(2, "www.example.test", 1), proxy, false), 3, dcQuery(2, "www.example.test", 1), now.Add(time.Second)); got == nil || got[1] != 2 {
		t.Fatal("the same name in other case missed, or kept the old ID")
	}
	for name, k := range map[string]string{
		"direct":           dnsCacheKey(q, policy.Route{Action: policy.Direct}, false),
		"another exit":     dnsCacheKey(q, policy.Route{Action: policy.Proxy, Outbound: "x1"}, false),
		"domestic requery": dnsCacheKey(q, proxy, true),
		"AAAA":             dnsCacheKey(dcQuery(1, "www.example.test", 28), proxy, false),
		"another name":     dnsCacheKey(dcQuery(1, "api.example.test", 1), proxy, false),
	} {
		if k == key || c.get(k, 3, q, now) != nil {
			t.Errorf("%s shares the entry", name)
		}
	}
	noRecursion := append([]byte(nil), q...)
	noRecursion[2] = 0
	if dnsCacheKey(noRecursion, proxy, false) == key {
		t.Error("the query flags are not part of the key")
	}
	if c.get(key, 4, q, now) != nil || c.size() != 0 {
		t.Fatal("an answer from an older network was served")
	}
	c.put(key, 4, reply, now)
	if c.get(key, 4, q, now.Add(300*time.Second)) != nil {
		t.Fatal("an expired answer was served")
	}
	if dnsCacheKey(q[:10], proxy, false) != "" || dnsCacheKey(reply, proxy, false) != "" {
		t.Fatal("a malformed query or a reply got a key")
	}

	// Full: expired and older-network entries go first, then the one expiring soonest; never above the bound.
	var full dnsAnswerCache
	for i := 0; i < maxCachedAnswers; i++ {
		qi := dcQuery(1, fmt.Sprintf("n%d.example.test", i), 1)
		ttl := uint32(600 - i)
		full.put(dnsCacheKey(qi, proxy, false), 5, dcReply(qi, 0, false, dcRecord(1, ttl, []byte{198, 51, 100, 7})), now)
	}
	extra := dcQuery(1, "extra.example.test", 1)
	full.put(dnsCacheKey(extra, proxy, false), 5, dcReply(extra, 0, false, dcRecord(1, 600, []byte{198, 51, 100, 8})), now)
	last := dcQuery(1, fmt.Sprintf("n%d.example.test", maxCachedAnswers-1), 1)
	if full.size() != maxCachedAnswers || full.get(dnsCacheKey(last, proxy, false), 5, last, now) != nil ||
		full.get(dnsCacheKey(extra, proxy, false), 5, extra, now) == nil {
		t.Fatalf("bound or eviction order wrong: %d entries", full.size())
	}
}

// dcResolver serves DNS over TCP on in-memory pipes for a fake exit and counts the connections it got.
type dcResolver struct {
	mu                sync.Mutex
	conns             map[string]int
	rcode             byte
	received, replied chan struct{}
	hold              chan struct{}
	answerFor         func(name string) netip.Addr
}

func (r *dcResolver) dial(exit string) DialFunc {
	return func(_ context.Context, network, address string) (net.Conn, error) {
		r.mu.Lock()
		r.conns[exit]++
		r.mu.Unlock()
		client, server := net.Pipe()
		go func() {
			defer server.Close()
			var size [2]byte
			if _, err := io.ReadFull(server, size[:]); err != nil {
				return
			}
			q := make([]byte, binary.BigEndian.Uint16(size[:]))
			if _, err := io.ReadFull(server, q); err != nil {
				return
			}
			// A successful dial alone is not proof the resolver got the query.
			select {
			case r.received <- struct{}{}:
			default:
			}
			if r.hold != nil {
				<-r.hold
			}
			var reply []byte
			if r.rcode != 0 {
				reply = dcReply(q, r.rcode, false)
			} else {
				ip := r.answerFor("").As4()
				reply = dcReply(q, 0, false, dcRecord(1, 300, ip[:]))
			}

			_, _ = server.Write(append(binary.BigEndian.AppendUint16(nil, uint16(len(reply))), reply...))
			select {
			case r.replied <- struct{}{}:
			default:
			}
		}()
		return client, nil
	}
}

// holdQuestion pauses the first complete request. Release is safe on early test failure.
func (r *dcResolver) holdQuestion(t *testing.T) func() {
	r.received, r.replied = make(chan struct{}, 1), make(chan struct{}, 1)
	r.hold = make(chan struct{})
	release := sync.OnceFunc(func() { close(r.hold) })
	t.Cleanup(release)
	return release
}

func (r *dcResolver) waitQuestion(t *testing.T, e *Engine) {
	t.Helper()
	select {
	case <-r.received:
		if r.count("A") == 0 || e.Stats().Active == 0 {
			t.Fatal("untracked query at resolver")
		}
	case <-time.After(2 * time.Second):
		t.Fatal("resolver did not read the entire query")
	}
}

func (r *dcResolver) count(exit string) int {
	r.mu.Lock()
	defer r.mu.Unlock()
	return r.conns[exit]
}

func dcEngine(t *testing.T, r *dcResolver) *Engine {
	t.Helper()
	e, err := Open(Config{
		Default: policy.Proxy, ProxyDNS: netip.MustParseAddrPort("192.0.2.53:53"),
		Rules: []policy.Rule{{Action: policy.Proxy, Outbound: "x1", Suffixes: []string{"youtube.com"}}},
	}, Outbounds{Proxy: r.dial("A"), Direct: r.dial("direct"), Extra: map[string]DialFunc{"x1": r.dial("B")}})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = e.Close() })
	if err := e.UpdateNetwork("1/WIFI/wlan0", true); err != nil {
		t.Fatal(err)
	}
	return e
}

func TestRepeatedQueriesOpenOneResolverConnection(t *testing.T) {
	r := &dcResolver{conns: map[string]int{}, answerFor: func(string) netip.Addr { return netip.MustParseAddr("198.51.100.7") }}
	e := dcEngine(t, r)
	ctx := context.Background()
	for i := 0; i < 5; i++ {
		reply, err := e.ExchangeDNS(ctx, dcQuery(uint16(100+i), "www.example.test", 1))
		if err != nil || binary.BigEndian.Uint16(reply) != uint16(100+i) {
			t.Fatalf("query %d: %v", i, err)
		}
	}
	if r.count("A") != 1 {
		t.Fatalf("five sequential repeats opened %d connections through the node", r.count("A"))
	}
	if got := e.DNSCounters(); got.Queries != 5 || got.Cached != 4 || got.Upstream != 1 {
		t.Fatalf("counters %+v", got)
	}

	// Concurrent first queries for a new name share one exchange.
	r.hold = make(chan struct{})
	var wg sync.WaitGroup
	for i := 0; i < 8; i++ {
		wg.Add(1)
		go func(i int) {
			defer wg.Done()
			if _, err := e.ExchangeDNS(ctx, dcQuery(uint16(200+i), "api.example.test", 1)); err != nil {
				t.Errorf("concurrent %d: %v", i, err)
			}
		}(i)
	}
	time.Sleep(50 * time.Millisecond)
	close(r.hold)
	wg.Wait()
	r.hold = nil
	if r.count("A") != 2 {
		t.Fatalf("eight concurrent queries opened %d more connections", r.count("A")-1)
	}

	// Another exit has its own answers; a network change asks again.
	if _, err := e.ExchangeDNS(ctx, dcQuery(300, "www.youtube.com", 1)); err != nil || r.count("B") != 1 {
		t.Fatalf("B: %v, %d", err, r.count("B"))
	}
	if _, err := e.ExchangeDNS(ctx, dcQuery(301, "www.youtube.com", 1)); err != nil || r.count("B") != 1 || r.count("A") != 2 {
		t.Fatal("a repeat for B's name was not served from B's answer")
	}
	if err := e.UpdateNetwork("2/CELLULAR/rmnet0", true); err != nil {
		t.Fatal(err)
	}
	if _, err := e.ExchangeDNS(ctx, dcQuery(302, "www.example.test", 1)); err != nil || r.count("A") != 3 {
		t.Fatal("an answer from the old network was served on the new one")
	}

	// Failures are never kept: each repeat asks again.
	r.rcode = 2
	for i := 0; i < 3; i++ {
		_, _ = e.ExchangeDNS(ctx, dcQuery(uint16(400+i), "fail.example.test", 1))
	}
	if r.count("A") != 6 {
		t.Fatalf("failed answers: %d connections, want 3 more", r.count("A")-3)
	}
}
