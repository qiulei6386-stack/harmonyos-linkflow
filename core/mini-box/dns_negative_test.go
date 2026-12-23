package minibox

import (
	"context"
	"encoding/binary"
	"io"
	"net"
	"net/netip"
	"strings"
	"sync/atomic"
	"testing"
	"time"

	"linkflow.local/mini-box/policy"
)

// A browser asks for a site's HTTPS record next to its addresses, and most sites have none. Every such question used
// to go to the resolver again, through the node.

// dnZone adds the zone's SOA record to a reply: how long "there is none" may be believed.
func dnZone(m []byte, ttl, minimum uint32) []byte {
	data := make([]byte, 22) // two root names and five numbers
	binary.BigEndian.PutUint32(data[18:], minimum)
	m = append(m, dcRecord(6, ttl, data)...)
	m[9]++
	return m
}

func dnService(ttl uint32) []byte { return dcRecord(65, ttl, []byte{0, 1, 0, 0, 1, 0, 3, 2, 'h', '2'}) }

func TestAnswerLifetimeOfServiceAndNegativeAnswers(t *testing.T) {
	q := dcQuery(7, "www.example.test", 65)
	alias := dcRecord(5, 40, []byte{3, 'c', 'd', 'n', 0xc0, 12})
	address := dcRecord(1, 300, []byte{198, 51, 100, 7})
	extended := dcReply(q, 0, true, dnService(300))
	extended[len(extended)-6] = 1 // BADVERS and above: the rest of the code is in the OPT record
	for _, c := range []struct {
		name string
		m    []byte
		want time.Duration
	}{
		{"HTTPS", dcReply(q, 0, false, dnService(300)), 300 * time.Second},
		{"HTTPS behind an alias", dcReply(q, 0, false, alias, dnService(300)), 40 * time.Second},
		{"HTTPS, capped", dcReply(q, 0, false, dnService(86400)), maxCachedAnswerTTL},
		{"no such record", dnZone(dcReply(q, 0, false), 300, 30), 30 * time.Second},
		{"the SOA's own lifetime is shorter", dnZone(dcReply(q, 0, false), 20, 900), 20 * time.Second},
		{"no such record, capped", dnZone(dcReply(q, 0, false), 3600, 3600), maxNegativeTTL},
		{"no such record behind an alias", dnZone(dcReply(q, 0, false, alias), 300, 300), 40 * time.Second},
		{"no such name", dnZone(dcReply(q, 3, false), 300, 30), 30 * time.Second},
		{"not to be kept", dnZone(dcReply(q, 3, false), 300, 0), 0},
		{"no such name, and the zone does not say for how long", dcReply(q, 3, false), 0},
		{"an alias to nowhere", dcReply(q, 0, false, alias), 0},
		{"server failure with a zone", dnZone(dcReply(q, 2, false), 300, 300), 0},
		{"refused with a zone", dnZone(dcReply(q, 5, false), 300, 300), 0},
		{"no such name, yet an address", dnZone(dcReply(q, 3, false, address), 300, 300), 0},
		{"an extended error", extended, 0},
	} {
		if got := answerLifetime(c.m); got != c.want {
			t.Errorf("%s: %v, want %v", c.name, got, c.want)
		}
	}
	cut := dnZone(dcReply(q, 3, false), 300, 30)
	if answerLifetime(cut[:len(cut)-1]) != 0 || answerLifetime(append(cut, 0)) != 0 {
		t.Error("a malformed negative answer was kept")
	}
}

func TestServiceAndNegativeAnswersAreAskedOnce(t *testing.T) {
	var asked atomic.Int32
	failing := atomic.Bool{}
	dial := func(context.Context, string, string) (net.Conn, error) {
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
			asked.Add(1)
			var reply []byte
			switch kind := q[len(q)-3]; {
			case failing.Load():
				reply = dcReply(q, 2, false)
			case kind == 65:
				reply = dcReply(q, 0, false, dnService(300))
			case kind == 28:
				reply = dnZone(dcReply(q, 0, false), 300, 300)
			default:
				reply = dnZone(dcReply(q, 3, false), 300, 300)
			}
			_, _ = server.Write(append(binary.BigEndian.AppendUint16(nil, uint16(len(reply))), reply...))
		}()
		return client, nil
	}
	e, err := Open(Config{Default: policy.Proxy, ProxyDNS: netip.MustParseAddrPort("192.0.2.53:53")}, Outbounds{Proxy: dial, Direct: dial})
	if err != nil {
		t.Fatal(err)
	}
	defer e.Close()
	ask := func(name string, kind uint16) int32 {
		t.Helper()
		before := asked.Load()
		for id := uint16(1); id <= 4; id++ {
			reply, err := e.ExchangeDNS(context.Background(), dcQuery(id, name, kind))
			if err == nil && binary.BigEndian.Uint16(reply) != id {
				t.Errorf("type %d: the reply to %d has the ID %d", kind, id, binary.BigEndian.Uint16(reply))
			}
		}
		return asked.Load() - before
	}
	for _, network := range []string{"1/WIFI/wlan0", "2/CELLULAR/rmnet0"} {
		if err := e.UpdateNetwork(network, true); err != nil {
			t.Fatal(err)
		}
		for kind, what := range map[uint16]string{65: "HTTPS record", 28: "no IPv6 address", 1: "no such name"} {
			if n := ask("www.example.test", kind); n != 1 {
				t.Errorf("%s, %s: asked %d times for 4 questions", network, what, n)
			}
		}
	}
	failing.Store(true)
	if n := ask("fail.example.test", 1); n != 4 {
		t.Errorf("a failing resolver was asked %d times for 4 questions", n)
	}
}

// Go's monotonic clock stops while the device sleeps. A time that carries it is compared by it, so an answer stored
// that way looks as young after a night as it was when the screen went off.
func TestStoredAnswersAgeWhileTheDeviceSleeps(t *testing.T) {
	var c dnsAnswerCache
	q := dcQuery(1, "www.example.test", 1)
	key := dnsCacheKey(q, policy.Route{Action: policy.Proxy}, false)
	now := time.Now()
	c.put(key, 1, dcReply(q, 0, false, dcRecord(1, 300, []byte{198, 51, 100, 7})), now)
	a := c.entries[key]
	for name, at := range map[string]time.Time{"stored": a.stored, "expires": a.expires} {
		if strings.Contains(at.String(), " m=") {
			t.Errorf("%s is measured on a clock that stops with the device", name)
		}
	}
	if c.get(key, 1, q, now.Add(-time.Second)) == nil {
		t.Error("a reader that was a moment slower lost the answer")
	}
	if c.get(key, 1, q, now.Add(-time.Hour)) != nil {
		t.Error("an answer from the future was served after the clock was set back")
	}
}
