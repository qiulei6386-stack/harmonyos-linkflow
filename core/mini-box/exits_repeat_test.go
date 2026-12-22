package minibox_test

import (
	"context"
	"net/netip"
	"strings"
	"sync"
	"testing"

	minibox "linkflow.local/mini-box"
)

// One address, two services on two exits (exits_test.go: www.google.com through the primary node A,
// rr1.googlevideo.com through proxy-x1, node B). A flow that names nothing follows the last valid resolution
// of the address, whether the resolver or the DNS cache answered it: a repeat re-binds the address to its own
// exit (a primary-node answer takes it back from B), exactly as a fresh lookup would. Synthetic names and
// addresses; in-memory pipes only.

var repeatNames = map[byte]string{'A': "www.google.com", 'B': "rr1.googlevideo.com"}

// repeatEngine is exitsEngine where both names resolve to addr, with dial: the exit one address-only flow
// left through ("" when it failed or left through more than one).
func repeatEngine(t *testing.T, addr netip.Addr) (*minibox.Engine, func(network string, dst netip.AddrPort) string) {
	t.Helper()
	r := newExitsRecorder()
	for _, name := range repeatNames {
		r.answers[name] = addr
	}
	e := exitsEngine(t, r, nil)
	dial := func(network string, dst netip.AddrPort) string {
		before := map[string]int{"A": len(r.seen("A")), "B": len(r.seen("B")), "direct": len(r.seen("direct"))}
		c, err := e.DialFlow(context.Background(), network, dst, "")
		if err != nil {
			t.Fatalf("%s %s: %v", network, dst, err)
		}
		_ = c.Close()
		used := ""
		for exit, n := range before {
			if len(r.seen(exit)) == n+1 {
				if used != "" {
					return ""
				}
				used = exit
			}
		}
		return used
	}
	return e, dial
}

func TestRepeatedResolutionsRebindASharedAddress(t *testing.T) {
	dest := netip.MustParseAddrPort("203.0.113.72:443")
	for _, order := range []string{"ABA", "BAB", "AAA", "BBB", "AB", "BA", "ABAB", "BABA"} {
		for _, network := range []string{"tcp", "udp"} {
			t.Run(order+"_"+network, func(t *testing.T) {
				distinct := uint64(0)
				for _, who := range "AB" {
					if strings.ContainsRune(order, who) {
						distinct++
					}
				}
				for round := 0; round < 10; round++ {
					e, dial := repeatEngine(t, dest.Addr())
					for i := range len(order) {
						if _, err := e.ExchangeDNS(context.Background(), exitsQuery(uint16(1+i), repeatNames[order[i]])); err != nil {
							t.Fatal(err)
						}
					}
					// Every repeat was answered from memory: no resolver connection beyond one per name.
					if c := e.DNSCounters(); c.Upstream != distinct || c.Cached != uint64(len(order))-distinct {
						t.Fatalf("round %d: %+v", round, c)
					}
					want := string(order[len(order)-1])
					if got := dial(network, dest); got != want {
						t.Fatalf("round %d: the last resolution was %s, the flow left through %q", round, want, got)
					}
					if s := e.Stats(); s.Active != s.SharedDNS || s.SharedDNS > int(distinct) || s.Pending != 0 {
						t.Fatalf("round %d: %+v", round, s)
					}
				}
			})
		}
	}
}

// Without a name, two services resolved to one shared address at the same moment cannot be told apart: the
// answer that settles last decides, both transports then follow it, and the flow never goes direct. Which one
// wins is not specified; that it is one of the two proxy exits, the same for TCP and UDP, is.
func TestConcurrentResolutionsOfASharedAddressPickOneProxyExit(t *testing.T) {
	dest := netip.MustParseAddrPort("203.0.113.73:443")
	for round := 0; round < 20; round++ {
		e, dial := repeatEngine(t, dest.Addr())
		var wg sync.WaitGroup
		for i, who := range []byte{'A', 'B'} {
			wg.Add(1)
			go func(id uint16, name string) {
				defer wg.Done()
				if _, err := e.ExchangeDNS(context.Background(), exitsQuery(id, name)); err != nil {
					t.Error(err)
				}
			}(uint16(round*2+i+1), repeatNames[who])
		}
		wg.Wait()
		tcp, udp := dial("tcp", dest), dial("udp", dest)
		if (tcp != "A" && tcp != "B") || tcp != udp {
			t.Fatalf("round %d: tcp left through %q, udp through %q", round, tcp, udp)
		}
	}
}

// A local answer is never bound to a proxy exit, fresh or repeated from the cache: the flow stays direct.
func TestRepeatedLocalAnswersStayLocal(t *testing.T) {
	local := netip.MustParseAddrPort("192.168.1.20:443")
	e, dial := repeatEngine(t, local.Addr())
	for i := 0; i < 3; i++ {
		if _, err := e.ExchangeDNS(context.Background(), exitsQuery(uint16(1+i), repeatNames['B'])); err != nil {
			t.Fatal(err)
		}
	}
	if c := e.DNSCounters(); c.Upstream != 1 || c.Cached != 2 {
		t.Fatalf("%+v", c)
	}
	for _, network := range []string{"tcp", "udp"} {
		if got := dial(network, local); got != "direct" {
			t.Fatalf("a local address left through %q over %s", got, network)
		}
	}
}
