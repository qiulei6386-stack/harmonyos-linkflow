package minibox

import (
	"encoding/binary"
	"math"
	"strings"
	"sync"
	"sync/atomic"
	"time"

	"linkflow.local/mini-box/policy"
)

// A repeated query within its answer's lifetime is answered from memory instead of opening another resolver
// connection (for the node: a TCP connection and a TLS handshake through it, every time). The cache is
// bounded, swept only when full and never by a timer, and isolated the way the answers are: per DNS
// epoch (invalidated on both network changes and same-network DNS resets), per exit (direct, the primary
// node or another node) and per engine (a rule pack or core change builds a new engine). Complete positive
// answers are kept for the shortest record lifetime capped by the address memory, and "there is no such
// record" for as long as the zone says, a minute at most. Failures are never kept. Lifetimes are on the wall
// clock: Go's monotonic clock stops while the device sleeps, the records do not. Served copies carry the
// asker's ID and remaining lifetimes. Concurrent identical queries are coalesced by batchDNS.

const (
	maxCachedAnswers    = 128
	maxCachedAnswerSize = 1232
	maxCachedAnswerTTL  = minProxiedTTL
	maxNegativeTTL      = time.Minute
	// A clock set back further than this makes what was stored before it unusable.
	maxClockStepBack = time.Minute
)

// DNSCounters counts an engine's DNS work since it opened: queries asked, those answered from memory, the
// resolver connections opened for the rest (a UDP socket each, or through a node one connection that many
// lookups share, dns_share.go), and the answers written to memory (once per shared exchange, never once per
// waiter).
type DNSCounters struct {
	Queries, Cached, Upstream, Stored uint64
}

func (e *Engine) DNSCounters() DNSCounters {
	return DNSCounters{Queries: e.dnsQueries.Load(), Cached: e.dnsCached.Load(), Upstream: e.dnsUpstream.Load(),
		Stored: e.answers.stored.Load()}
}

type cachedAnswer struct {
	reply           []byte
	generation      uint64
	stored, expires time.Time
	// How the answer was settled when it was resolved: whether its addresses were kept as proxied routes,
	// and for which exit ("" the primary node). A hit settles them again the same way (settleCached).
	keep bool
	exit string
}

// dnsAnswerCache is usable as its zero value. gen is the newest DNS epoch any caller has used:
// entries of older generations are dropped as soon as a newer one is seen, and a caller still on an older
// generation (a read or write delayed across a network change, even one waiting for this lock) is refused
// without touching anything: it can neither read, delete nor overwrite what the newer generation stored.
type dnsAnswerCache struct {
	mu      sync.Mutex
	entries map[string]cachedAnswer
	gen     uint64
	stored  atomic.Uint64
}

// currentLocked admits a caller on generation: false for an older one; a newer one first drops every entry,
// which all belong to older generations.
func (c *dnsAnswerCache) currentLocked(generation uint64) bool {
	if generation < c.gen {
		return false
	}
	if generation > c.gen {
		c.gen = generation
		clear(c.entries)
	}
	return true
}

// dnsCacheKey identifies what an answer may be reused for: the route, whether the domestic re-query applied,
// the query's flags, its question (the name compared without case) and any additional records it carried
// (EDNS options). "" for a query that is not a plain single question.
func dnsCacheKey(query []byte, route policy.Route, requery bool) string {
	if len(query) < 12 || query[4] != 0 || query[5] != 1 || query[6]|query[7]|query[8]|query[9] != 0 {
		return ""
	}
	end := skipName(query, 12)
	if end < 0 || end+4 > len(query) || (end >= 2 && query[end-2]&0xc0 == 0xc0) {
		return ""
	}
	var b strings.Builder
	b.WriteString(string(route.Action))
	b.WriteByte('|')
	b.WriteString(route.Outbound)
	b.WriteByte('|')
	if requery {
		b.WriteByte('r')
	}
	b.WriteByte('|')
	b.Write(query[2:4])
	for i := 12; i < end; i++ {
		c := query[i]
		if c >= 'A' && c <= 'Z' {
			c += 'a' - 'A' // label lengths are at most 63, never in this range
		}
		b.WriteByte(c)
	}
	b.Write(query[end:])
	return b.String()
}

// answerLifetime is how long a reply may be reused: the shortest TTL among its records (an OPT record's
// field holds flags, not a lifetime), at most maxCachedAnswerTTL. It must be a complete NOERROR answer to one
// question with at least one address or HTTPS/SVCB record. Without one, NOERROR and NXDOMAIN are reusable only
// with the zone's SOA record, which says for how long (RFC 2308), at most maxNegativeTTL. 0 for everything
// else: failures, extended error codes, replies cut short, too large or malformed.
func answerLifetime(m []byte) time.Duration {
	if len(m) < 12 || len(m) > maxCachedAnswerSize || m[2]&0x80 == 0 || m[2]&0x02 != 0 || m[4] != 0 || m[5] != 1 {
		return 0
	}
	code := m[3] & 0x0f
	if code != 0 && code != 3 {
		return 0
	}
	answers, authorities := int(binary.BigEndian.Uint16(m[6:])), int(binary.BigEndian.Uint16(m[8:]))
	records := answers + authorities + int(binary.BigEndian.Uint16(m[10:]))
	off := skipName(m, 12)
	if off < 0 || off+4 > len(m) {
		return 0
	}
	off += 4
	lowest, zone := uint32(math.MaxUint32), uint32(0)
	positive := false
	for i := 0; i < records; i++ {
		if off = skipName(m, off); off < 0 || off+10 > len(m) {
			return 0
		}
		typ := binary.BigEndian.Uint16(m[off:])
		ttl := binary.BigEndian.Uint32(m[off+4:])
		size := int(binary.BigEndian.Uint16(m[off+8:]))
		off += 10
		if off+size > len(m) {
			return 0
		}
		switch {
		case typ == 41:
			if ttl>>24 != 0 {
				return 0 // the upper bits of an extended error code
			}
			off += size
			continue
		case i < answers:
			positive = positive || typ == 1 || typ == 28 || typ == 64 || typ == 65
		case i < answers+authorities && typ == 6 && size >= 22:
			zone = binary.BigEndian.Uint32(m[off+size-4:])
		}
		lowest = min(lowest, ttl)
		off += size
	}
	if off != len(m) {
		return 0
	}
	if positive {
		if code != 0 {
			return 0
		}
		return min(time.Duration(lowest)*time.Second, maxCachedAnswerTTL)
	}
	return min(time.Duration(min(lowest, zone))*time.Second, maxNegativeTTL)
}

// agedAnswer is a copy of reply for query: the query's ID, and every lifetime reduced by elapsed seconds.
// reply passed answerLifetime when it was stored.
func agedAnswer(reply, query []byte, elapsed uint32) []byte {
	out := append([]byte(nil), reply...)
	out[0], out[1] = query[0], query[1]
	records := int(binary.BigEndian.Uint16(out[6:])) + int(binary.BigEndian.Uint16(out[8:])) + int(binary.BigEndian.Uint16(out[10:]))
	off := skipName(out, 12) + 4
	for i := 0; i < records; i++ {
		off = skipName(out, off)
		if binary.BigEndian.Uint16(out[off:]) != 41 {
			ttl := binary.BigEndian.Uint32(out[off+4:])
			binary.BigEndian.PutUint32(out[off+4:], ttl-min(ttl, elapsed))
		}
		off += 10 + int(binary.BigEndian.Uint16(out[off+8:]))
	}
	return out
}

// lookup returns the live entry for key on generation, judged at the time clock gives once this lock is held
// (not when the caller started: a reader may have waited for the lock or been suspended), and that time.
// Only an entry that has expired by then is removed. A caller on an older generation finds nothing and
// removes nothing, and an entry stored after the caller's clock reading (another request refreshed it
// meanwhile) is live, never deleted.
func (c *dnsAnswerCache) lookup(key string, generation uint64, clock func() time.Time) (cachedAnswer, time.Time, bool) {
	if key == "" {
		return cachedAnswer{}, time.Time{}, false
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	now := clock()
	if !c.currentLocked(generation) {
		return cachedAnswer{}, now, false
	}
	a, ok := c.entries[key]
	if !ok || a.generation != generation {
		return cachedAnswer{}, now, false
	}
	if !now.Before(a.expires) || a.stored.Sub(now) > maxClockStepBack {
		delete(c.entries, key)
		return cachedAnswer{}, now, false
	}
	return a, now, true
}

// answerAge is how long ago a was stored, at now; never negative.
func answerAge(a cachedAnswer, now time.Time) uint32 {
	if now.Before(a.stored) {
		return 0
	}
	return uint32(now.Sub(a.stored) / time.Second)
}

// get is lookup at a fixed time, with the served copy (the query's ID and the remaining lifetimes).
func (c *dnsAnswerCache) get(key string, generation uint64, query []byte, now time.Time) []byte {
	a, at, ok := c.lookup(key, generation, func() time.Time { return now })
	if !ok {
		return nil
	}
	return agedAnswer(a.reply, query, answerAge(a, at))
}

// put is putSettled for an answer whose addresses were not kept.
func (c *dnsAnswerCache) put(key string, generation uint64, reply []byte, now time.Time) {
	c.putSettled(key, generation, reply, false, "", now)
}

// putSettled stores reply as settled at now (when it was received, never when a slow waiter got it: a late
// write cannot restart a lifetime), with how it was settled. A write on an older generation is refused: it
// can neither overwrite nor evict what a newer generation stored.
func (c *dnsAnswerCache) putSettled(key string, generation uint64, reply []byte, keep bool, exit string, now time.Time) {
	life := answerLifetime(reply)
	if key == "" || life <= 0 {
		return
	}
	c.mu.Lock()
	defer c.mu.Unlock()
	if !c.currentLocked(generation) {
		return
	}
	if c.entries == nil {
		c.entries = make(map[string]cachedAnswer)
	}
	if _, known := c.entries[key]; !known && len(c.entries) >= maxCachedAnswers {
		// Full: drop what expired; if nothing did, the entry expiring first.
		oldest, oldestAt := "", time.Time{}
		for k, a := range c.entries {
			if !now.Before(a.expires) {
				delete(c.entries, k)
			} else if oldest == "" || a.expires.Before(oldestAt) {
				oldest, oldestAt = k, a.expires
			}
		}
		if len(c.entries) >= maxCachedAnswers {
			delete(c.entries, oldest)
		}
	}
	now = now.Round(0) // the wall clock alone: it goes on while the device sleeps
	c.entries[key] = cachedAnswer{reply: append([]byte(nil), reply...), generation: generation, stored: now,
		expires: now.Add(life), keep: keep, exit: exit}
	c.stored.Add(1)
}

func (c *dnsAnswerCache) size() int {
	c.mu.Lock()
	defer c.mu.Unlock()
	return len(c.entries)
}
