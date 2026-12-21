package minibox

import (
	"net/netip"
	"testing"
	"time"
)

// routeReply is a response for a.test/A with the given answer records and RCODE.
func routeReply(rcode byte, records ...[]byte) []byte {
	m := []byte{0, 1, 0x81, 0x80 | rcode, 0, 1, 0, byte(len(records)), 0, 0, 0, 0,
		1, 'a', 4, 't', 'e', 's', 't', 0, 0, 1, 0, 1}
	for _, r := range records {
		m = append(m, r...)
	}
	return m
}

// routeRecord is an IN record owned by the question name.
func routeRecord(typ uint16, ttl uint32, data []byte) []byte {
	r := []byte{0xc0, 12, byte(typ >> 8), byte(typ), 0, 1,
		byte(ttl >> 24), byte(ttl >> 16), byte(ttl >> 8), byte(ttl), byte(len(data) >> 8), byte(len(data))}
	return append(r, data...)
}

func answerAddrs(reply []byte) map[netip.Addr]uint32 {
	addrs := make(map[netip.Addr]uint32)
	collectAnswerAddrs(reply, addrs)
	return addrs
}

func TestAnswerAddrs(t *testing.T) {
	cname := routeRecord(5, 300, []byte{3, 'c', 'd', 'n', 0xc0, 12})
	a := routeRecord(1, 120, []byte{203, 0, 113, 99})
	aaaa := routeRecord(28, 60, netip.MustParseAddr("2001:db8:cc00::77").AsSlice())
	got := answerAddrs(routeReply(0, cname, a, aaaa))
	if len(got) != 2 || got[netip.MustParseAddr("203.0.113.99")] != 120 || got[netip.MustParseAddr("2001:db8:cc00::77")] != 60 {
		t.Fatalf("wrong address lifetimes: %v", got)
	}
	query := routeReply(0, a)
	query[2] = 1 // not a response
	chaos := routeRecord(1, 60, []byte{192, 0, 2, 1})
	chaos[5] = 3
	for name, m := range map[string][]byte{
		"name error":    routeReply(3, a),
		"query":         query,
		"short":         routeReply(0, a)[:10],
		"wrong size":    routeReply(0, routeRecord(1, 60, []byte{1, 2, 3})),
		"another class": routeReply(0, chaos),
	} {
		if got := answerAddrs(m); len(got) != 0 {
			t.Errorf("%s: %v", name, got)
		}
	}
	// A record cut short keeps what came before it, nothing after.
	cut := routeReply(0, a, aaaa)
	if got := answerAddrs(cut[:len(cut)-3]); len(got) != 1 {
		t.Fatalf("truncated: %v", got)
	}
}

func (r *addrRoutes) learn(reply []byte, now time.Time) bool {
	r.mu.Lock()
	defer r.mu.Unlock()
	records := make(map[netip.Addr]uint32)
	collectAnswerAddrs(reply, records)
	return r.storeLocked(records, now)
}

func TestAddrRoutesLifetimeAndBound(t *testing.T) {
	now := time.Unix(1_800_000_000, 0)
	a := netip.MustParseAddr("203.0.113.99")
	var r addrRoutes
	r.learn(routeReply(0, routeRecord(1, 30, a.AsSlice())), now)
	if !r.proxied(a, now.Add(minProxiedTTL-time.Second)) {
		t.Fatal("a short TTL must still keep the address for the minimum time")
	}
	if r.proxied(a, now.Add(minProxiedTTL)) || len(r.until) != 0 {
		t.Fatal("an expired answer was kept")
	}
	r.learn(routeReply(0, routeRecord(1, 86400, a.AsSlice())), now)
	if r.proxied(a, now.Add(maxProxiedTTL)) {
		t.Fatal("a long TTL must be capped")
	}

	// Full of live answers: nothing live is forgotten to make room.
	full := &addrRoutes{until: make(map[netip.Addr]time.Time, maxProxiedAddrs)}
	for i := range maxProxiedAddrs {
		full.until[netip.AddrFrom4([4]byte{10, byte(i >> 16), byte(i >> 8), byte(i)})] = now.Add(time.Hour)
	}
	b := netip.MustParseAddr("198.51.100.7")
	for k := range full.until {
		full.until[k] = now.Add(time.Second)
		break
	}
	if full.learn(routeReply(0, routeRecord(1, 600, b.AsSlice())), now) || full.proxied(b, now) || len(full.until) != maxProxiedAddrs {
		t.Fatal("a full table made room by forgetting a live answer")
	}
	// An expired answer makes room on the next admission, with no timer.
	now = now.Add(time.Second)
	full.learn(routeReply(0, routeRecord(1, 600, b.AsSlice())), now)
	if !full.proxied(b, now) || len(full.until) != maxProxiedAddrs {
		t.Fatal("an expired entry did not make room")
	}
}
