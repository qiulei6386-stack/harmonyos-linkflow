//go:build go1.25

package minibox

import (
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"math/rand/v2"
	"net"
	"net/netip"
	"testing"
	"testing/synctest"
	"time"

	"linkflow.local/mini-box/policy"
)

// The exit of a nameless flow, checked against an independent model over random histories: four exits share
// three addresses, answers change, repeat from the cache and expire at their own times, DNS is reset, the
// network switches and exits fail. Only exported Engine methods run, on virtual time.
//
// The model is the whole rule: each exit holds an address until its own answer's lifetime ends (ten minutes
// to an hour, never restarted by a cache hit); the exit resolved last among those still holding it wins; with
// none, the default applies. A failed exit fails the flow: no other exit and no direct dial is tried.
//
// Shared is modelled apart, from the raw history: a nameless flow counts when at least two exits have, on the
// network in use, an answer for that address whose own lifetime is not over. Earlier networks never count.
func TestSharedAddressExitsMatchTheModel(t *testing.T) {
	seeds := uint64(60)
	if testing.Short() {
		seeds = 8
	}
	for _, fallback := range []policy.Action{policy.Direct, policy.Proxy} {
		for seed := range seeds {
			t.Run(fmt.Sprintf("%s/%d", fallback, seed), func(t *testing.T) {
				synctest.Test(t, func(t *testing.T) { runExitModel(t, fallback, seed) })
			})
		}
	}
}

func runExitModel(t *testing.T, fallback policy.Action, seed uint64) {
	rng := rand.New(rand.NewPCG(seed, 1222))
	exits := []string{"", "b", "c", "d"} // "" is the primary node
	resolver := netip.MustParseAddrPort("192.0.2.53:53")
	addrs := []netip.Addr{netip.MustParseAddr("198.51.100.1"), netip.MustParseAddr("198.51.100.2"), netip.MustParseAddr("198.51.100.3")}
	type record struct {
		ip  netip.Addr
		ttl uint32
		at  time.Time
	}
	next := map[string]*record{}  // what the name's resolver answers now
	fresh := map[string]*record{} // the answer a cache hit repeats
	var names []string
	var rules []policy.Rule
	for i, exit := range exits {
		for _, s := range []string{"one", "two"} {
			name := fmt.Sprintf("%s%d.example.test", s, i)
			names = append(names, name)
			rules = append(rules, policy.Rule{Action: policy.Proxy, Outbound: exit, Domains: []string{name}})
			next[name] = &record{ip: addrs[rng.IntN(3)], ttl: uint32(30 + rng.IntN(5000))}
		}
	}
	exitOf := func(name string) string { return exits[int(name[3]-'0')] }

	var dialed []string
	down := map[string]bool{}
	errDown := errors.New("exit unreachable")
	dial := func(exit string) DialFunc {
		return func(_ context.Context, _, target string) (net.Conn, error) {
			dns := target == resolver.String()
			if !dns {
				dialed = append(dialed, exit)
				if down[exit] {
					return nil, errDown
				}
			}
			c, p := net.Pipe()
			if !dns {
				_ = p.Close()
				return c, nil
			}
			go func() {
				defer p.Close()
				var size [2]byte
				if _, err := io.ReadFull(p, size[:]); err != nil {
					return
				}
				q := make([]byte, binary.BigEndian.Uint16(size[:]))
				if _, err := io.ReadFull(p, q); err != nil {
					return
				}
				r := next[string(q[13:13+q[12]])+".example.test"]
				reply := dcReply(q, 0, false, dcRecord(1, r.ttl, r.ip.AsSlice()))
				_, _ = p.Write(append(binary.BigEndian.AppendUint16(nil, uint16(len(reply))), reply...))
			}()
			return c, nil
		}
	}
	e, err := Open(Config{Default: fallback, ProxyDNS: resolver, Rules: rules},
		Outbounds{Direct: dial("direct"), Proxy: dial(""), Extra: map[string]DialFunc{"b": dial("b"), "c": dial("c"), "d": dial("d")}})
	if err != nil {
		t.Fatal(err)
	}
	defer e.Close()

	type lease struct {
		exit  string
		until time.Time
	}
	model := map[netip.Addr][]lease{}
	type heard struct {
		ip      netip.Addr
		exit    string
		network int
		until   time.Time
	}
	var history []heard // every delivered answer, as it was first resolved
	shared, contested := uint64(0), 0
	ctx := context.Background()
	cached, faults, network := uint64(0), 0, 0
	for step := range 400 {
		switch op := rng.IntN(100); {
		case op < 30:
			name := names[rng.IntN(len(names))]
			reply, err := e.ExchangeDNS(ctx, dcQuery(uint16(step), name, 1))
			if err != nil {
				t.Fatalf("step %d: %v", step, err)
			}
			if c := e.DNSCounters().Cached; c != cached {
				cached = c // the original answer again, with its original time
			} else {
				r := *next[name]
				r.at = time.Now()
				fresh[name] = &r
			}
			r := fresh[name]
			if got, _ := netip.AddrFromSlice(reply[len(reply)-4:]); got != r.ip {
				t.Fatalf("step %d: %s answered %v, want %v", step, name, got, r.ip)
			}
			held := lease{exitOf(name), r.at.Add(min(max(time.Duration(r.ttl)*time.Second, 10*time.Minute), time.Hour))}
			var rest []lease
			for _, l := range model[r.ip] {
				if l.exit != held.exit {
					rest = append(rest, l)
				} else if l.until.After(held.until) {
					held.until = l.until
				}
			}
			model[r.ip] = append(rest, held)
			history = append(history, heard{r.ip, held.exit, network, r.at.Add(min(max(time.Duration(r.ttl)*time.Second, 10*time.Minute), time.Hour))})
		case op < 65:
			ip := addrs[rng.IntN(3)]
			want := "direct"
			if fallback == policy.Proxy {
				want = ""
			}
			for _, l := range model[ip] {
				if time.Now().Before(l.until) {
					want = l.exit
				}
			}
			holders := map[string]bool{}
			for _, h := range history {
				if h.ip == ip && h.network == network && time.Now().Before(h.until) {
					holders[h.exit] = true
				}
			}
			if len(holders) >= 2 {
				shared++
				contested++
			}
			dialed = nil
			c, err := e.DialFlow(ctx, []string{"tcp", "udp"}[rng.IntN(2)], netip.AddrPortFrom(ip, 443), "")
			if len(dialed) != 1 || dialed[0] != want {
				t.Fatalf("step %d: nameless flow to %v dialed %q, want only %q", step, ip, dialed, want)
			}
			if down[want] != (err != nil) {
				t.Fatalf("step %d: exit %q down=%t, error %v", step, want, down[want], err)
			}
			if got := e.RouteCounters().Shared; got != shared {
				t.Fatalf("step %d: flow to %v held by %d exits on this network: Shared=%d, want %d", step, ip, len(holders), got, shared)
			}
			if err != nil {
				faults++
			} else {
				_ = c.Close()
			}
		case op < 75:
			// The flow's own name always decides, whatever shares its address.
			name := names[rng.IntN(len(names))]
			dialed = nil
			c, err := e.DialFlow(ctx, "tcp", netip.AddrPortFrom(addrs[rng.IntN(3)], 443), name)
			if want := exitOf(name); len(dialed) != 1 || dialed[0] != want || down[want] != (err != nil) {
				t.Fatalf("step %d: %s dialed %q (%v), want %q", step, name, dialed, err, want)
			}
			if c != nil {
				_ = c.Close()
			}
		case op < 80:
			next[names[rng.IntN(len(names))]] = &record{ip: addrs[rng.IntN(3)], ttl: uint32(30 + rng.IntN(5000))}
		case op < 83:
			e.ResetDNS()
		case op < 86:
			network++
			if err := e.UpdateNetwork(fmt.Sprint(network), true); err != nil {
				t.Fatal(err)
			}
		case op < 90:
			exit := []string{"", "b", "c", "d", "direct"}[rng.IntN(5)]
			down[exit] = !down[exit]
		default:
			time.Sleep(time.Duration(rng.IntN(900)) * time.Second)
		}
	}
	time.Sleep(dnsShareIdle + time.Second) // the connections lookups share end by themselves
	synctest.Wait()
	if s := e.Stats(); s.Active != 0 || s.Pending != 0 {
		t.Fatalf("leftover flows: %+v", s)
	}
	for a, leases := range e.routes.exits {
		if len(leases) > len(exits) {
			t.Fatalf("%v holds %d leases for %d exits", a, len(leases), len(exits))
		}
	}
	if cached == 0 || faults == 0 || contested == 0 {
		t.Logf("seed covered cached=%d faults=%d contested=%d", cached, faults, contested)
	}
}
