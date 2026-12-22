package minibox

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"net/netip"
	"slices"
	"testing"
	"time"

	"linkflow.local/mini-box/policy"
)

// Both upstreams are in-memory net.Pipe stand-ins. No DNS packet leaves this process.
func TestRequeryRequiresConsistentRoutes(t *testing.T) {
	home := netip.MustParseAddr("114.2.3.4")
	near := netip.MustParseAddr("114.7.8.9")
	other := netip.MustParseAddr("203.0.113.5")
	lan := netip.MustParseAddr("10.0.0.4")
	v6 := netip.MustParseAddr("2400:3200::4")
	public6 := netip.MustParseAddr("2001:db8::8")
	for _, tc := range []struct {
		name             string
		typ              uint16
		remote, direct   []netip.Addr
		retry, useDirect bool
	}{
		{"both_direct", 1, []netip.Addr{home, near}, []netip.Addr{near}, true, true},
		{"both_direct_v6", 28, []netip.Addr{v6}, []netip.Addr{v6}, true, true},
		{"mixed", 1, []netip.Addr{home, other}, []netip.Addr{near}, false, false},
		{"reverse_mixed", 1, []netip.Addr{other, home}, []netip.Addr{near}, false, false},
		{"mixed_v6", 28, []netip.Addr{public6, v6}, []netip.Addr{v6}, false, false},
		{"mixed_lan", 1, []netip.Addr{home, lan}, []netip.Addr{near}, false, false},
		{"wrong_remote_family", 1, []netip.Addr{v6}, []netip.Addr{near}, false, false},
		{"unrelated_type", 65, []netip.Addr{home}, []netip.Addr{near}, false, false},
		{"wrong_direct_family", 1, []netip.Addr{home}, []netip.Addr{v6}, true, false},
		{"direct_private", 1, []netip.Addr{home}, []netip.Addr{lan}, true, false},
		{"direct_loopback", 1, []netip.Addr{home}, []netip.Addr{netip.MustParseAddr("127.0.0.1")}, true, false},
		{"direct_public_other_policy", 1, []netip.Addr{home}, []netip.Addr{other}, true, false},
		{"direct_mixed", 1, []netip.Addr{home}, []netip.Addr{near, other}, true, false},
		{"direct_mixed_v6", 28, []netip.Addr{v6}, []netip.Addr{v6, public6}, true, false},
		{"direct_empty", 1, []netip.Addr{home}, nil, true, false},
		{"all_foreign", 1, []netip.Addr{other}, []netip.Addr{near}, false, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			e, r := domesticEngine(t, true)
			r.respond = func(via string, q []byte) []byte {
				if via == "direct" {
					return domesticReply(q, 0, tc.direct...)
				}
				return domesticReply(q, 0, tc.remote...)
			}
			q := domesticQuery("shop.example", tc.typ)
			got, err := e.ExchangeDNS(context.Background(), q)
			want := tc.remote
			if tc.useDirect {
				want = tc.direct
			}
			asked := []string{"proxy:shop.example"}
			if tc.retry {
				asked = append(asked, "direct:shop.example")
			}
			if err != nil || !bytes.Equal(got, domesticReply(q, 0, want...)) || !slices.Equal(asked, r.askedNow()) {
				t.Fatalf("asked %v, returned %v err=%v; want %v and %v", r.askedNow(), domesticAnswerAddrs(t, got), err, asked, want)
			}
			if tc.retry && exitOf(t, e, r, want[0].String()) != "direct" {
				t.Fatal("domestic flow changed outbound")
			}
			if dnsLeftover(e) {
				t.Fatal("leftover work")
			}
		})
	}
}

// Encode a canonical name and use a compressed owner for its address.
func requeryCNAME(q []byte, alias string, ip netip.Addr) []byte {
	wire := domesticQuery(alias, 1)
	wire = wire[12 : len(wire)-4]
	p := domesticReply(q, 0)
	p[7] = 2
	p = append(p, 0xc0, 0x0c, 0, 5, 0, 1, 0, 0, 0, 60, 0, byte(len(wire)))
	pos := len(p)
	p = append(p, wire...)
	p = binary.BigEndian.AppendUint16(p, 0xc000|uint16(pos))
	p = append(p, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4)
	return append(p, ip.AsSlice()...)
}

func TestRequeryChecksAnswerOwners(t *testing.T) {
	home := netip.MustParseAddr("114.2.3.4")
	near := netip.MustParseAddr("114.7.8.9")
	for _, mode := range []string{"unrelated", "direct_unrelated", "compressed_alias", "alias_explicit_proxy", "direct_alias_explicit_proxy", "alias_loop", "alias_wrong_target", "extended_error"} {
		t.Run(mode, func(t *testing.T) {
			e, r := domesticEngine(t, true)
			r.respond = func(via string, q []byte) []byte {
				if via == "direct" {
					switch mode {
					case "direct_unrelated":
						p := domesticReply(q, 0, near)
						p[len(q)+1] = 17
						return p
					case "direct_alias_explicit_proxy":
						return requeryCNAME(q, "chatgpt.com", near)
					}
					return domesticReply(q, 0, near)
				}
				p := domesticReply(q, 0, home)
				switch mode {
				case "unrelated":
					p[len(q)+1] = 17 // owner is example, not shop.example
				case "compressed_alias":
					return requeryCNAME(q, "static.example", home)
				case "alias_explicit_proxy":
					return requeryCNAME(q, "chatgpt.com", home)
				case "alias_loop":
					return requeryCNAME(q, "shop.example", home)
				case "alias_wrong_target":
					p = requeryCNAME(q, "static.example", home)
					p[len(p)-15] = 12
				case "extended_error":
					p[11] = 1
					p = append(p, 0, 0, 41, 4, 208, 1, 0, 0, 0, 0, 0)
				}
				return p
			}
			q := domesticQuery("shop.example", 1)
			reply, err := e.ExchangeDNS(context.Background(), q)
			want := r.respond("proxy", q)
			n := 1
			if mode == "compressed_alias" {
				want = domesticReply(q, 0, near)
				n = 2
			}
			if mode == "direct_unrelated" || mode == "direct_alias_explicit_proxy" {
				n = 2
			}
			if err != nil || len(r.askedNow()) != n || !bytes.Equal(reply, want) {
				t.Fatalf("wrong resolution: %v, err=%v", r.askedNow(), err)
			}
		})
	}
}

func TestRequeryTransportRulesAreNotGeography(t *testing.T) {
	ip := netip.MustParseAddr("114.2.3.4")
	for _, mode := range []string{"tls_port", "restricted_host", "restricted_address"} {
		t.Run(mode, func(t *testing.T) {
			rules := []policy.Rule{{Action: policy.Direct, Network: "tcp", Ports: []uint16{443}}}
			if mode != "tls_port" {
				proxy := policy.Rule{Action: policy.Proxy, Network: "tcp", Domains: []string{"shop.example"}}
				if mode == "restricted_address" {
					proxy = policy.Rule{Action: policy.Proxy, Network: "udp", Ports: []uint16{443}, CIDRs: []string{"114.2.0.0/16"}}
				}
				rules = []policy.Rule{proxy, {Action: policy.Direct, CIDRs: []string{"114.0.0.0/8"}}}
			}
			cfg := Config{Default: policy.Proxy, RequeryDomesticAnswers: true, DirectDNS: netip.MustParseAddrPort(domesticDirectDNS), Rules: rules}
			e, d := guardedEngine(t, cfg, routeRecord(1, 60, ip.AsSlice()))
			_, err := e.ExchangeDNS(context.Background(), domesticQuery("shop.example", 1))
			if err != nil || d.direct.Load() != 0 || !e.routes.proxied(ip, time.Now()) {
				t.Fatalf("err=%v direct queries=%d kept=%t", err, d.direct.Load(), e.routes.proxied(ip, time.Now()))
			}
		})
	}
}

func TestRequeryKeepsLimitedSpaceForNecessaryRoutes(t *testing.T) {
	for _, mode := range []string{"normal", "saturated", "must_keep", "mixed_protected", "refresh"} {
		t.Run(mode, func(t *testing.T) {
			e, r := domesticEngine(t, true)
			other := netip.MustParseAddr("203.0.113.10")
			shared := netip.MustParseAddr("114.2.3.4")
			answer := []netip.Addr{other}
			switch mode {
			case "saturated":
				fillGuard(&e.routes, maxProxiedAddrs, time.Now().Add(time.Hour))
			case "must_keep":
				fillGuard(&e.routes, maxProxiedAddrs, time.Now().Add(time.Hour))
				answer = []netip.Addr{shared}
			case "mixed_protected":
				fillGuard(&e.routes, maxProxiedAddrs-1, time.Now().Add(time.Hour))
				answer = append(answer, shared)
			case "refresh":
				fillGuard(&e.routes, maxProxiedAddrs-1, time.Now().Add(time.Hour))
				answer = []netip.Addr{shared}
			}
			r.respond = func(_ string, q []byte) []byte { return domesticReply(q, 0, answer...) }
			for range 2 {
				got, err := e.ExchangeDNS(context.Background(), domesticQuery("chatgpt.com", 1))
				if mode == "must_keep" {
					if !errors.Is(err, ErrRouteLimit) || got != nil {
						t.Fatal("could not protect a required route yet returned it")
					}
					continue
				}
				if err != nil || got == nil {
					t.Fatalf("ordinary proxy-only address denied: %v", err)
				}
				if e.routes.proxied(other, time.Now()) {
					t.Fatal("stored an address whose outbound is always the node")
				}
				for _, ip := range answer {
					if exitOf(t, e, r, ip.String()) != "proxy" {
						t.Fatal("wrong outbound")
					}
				}
			}
		})
	}
}

// Signal only after batchDNS has registered each waiter and armed its select.
// This makes the cancellation and network-change interleavings deterministic.
type requeryClientContext struct {
	context.Context
	joined chan struct{}
}

func (c *requeryClientContext) Done() <-chan struct{} {
	select {
	case c.joined <- struct{}{}:
	default:
	}
	return c.Context.Done()
}

func TestRequerySingleFlightOnWake(t *testing.T) {
	const clients = 32
	for _, mode := range []string{"resume", "cancel_all", "network_change", "close"} {
		t.Run(mode, func(t *testing.T) {
			e, r := domesticEngine(t, true)
			requery := make(chan struct{}, clients)
			release := make(chan struct{})
			defer func() {
				if release != nil {
					close(release)
				}
			}()
			gate := release
			home := netip.MustParseAddr("114.2.3.4")
			near := netip.MustParseAddr("114.7.8.9")
			r.respond = func(via string, q []byte) []byte {
				if via == "proxy" {
					return domesticReply(q, 0, home)
				}
				requery <- struct{}{}
				<-gate
				return domesticReply(q, 0, near)
			}
			var output [clients]<-chan batchResult
			var cancels [clients]context.CancelFunc
			for i := range clients {
				c, cancel := context.WithCancel(context.Background())
				defer cancel()
				cancels[i] = cancel
				client := &requeryClientContext{c, make(chan struct{}, 1)}
				q := domesticQuery("same.example", 1)
				binary.BigEndian.PutUint16(q, uint16(i+1))
				output[i] = batchAsk(client, e, q)
				batchNext(t, client.joined)
				if i == 0 {
					batchNext(t, requery)
				}
			}
			e.mu.Lock()
			pending := e.dnsBatch[string(domesticQuery("same.example", 1)[2:])]
			e.mu.Unlock()
			if pending == nil {
				t.Fatal("no pending requery")
			}
			for i := 0; i < clients/2; i++ {
				cancels[i]()
				if v := batchNext(t, output[i]); v.packet != nil || !errors.Is(v.err, context.Canceled) {
					t.Fatal("cancelled caller received result")
				}
			}
			var wantErr error
			switch mode {
			case "cancel_all":
				for _, cancel := range cancels[clients/2:] {
					cancel()
				}
				wantErr = context.Canceled
			case "network_change":
				if err := e.UpdateNetwork("replacement", true); err != nil {
					t.Fatal(err)
				}
				wantErr = ErrChanged
			case "close":
				if err := e.Close(); err != nil {
					t.Fatal(err)
				}
				wantErr = ErrChanged
			case "resume":
				close(release)
				release = nil
			}
			for i := clients / 2; i < clients; i++ {
				v := batchNext(t, output[i])
				if wantErr != nil {
					if !errors.Is(v.err, wantErr) || v.packet != nil {
						t.Fatal("published superseded reply")
					}
				} else {
					q := domesticQuery("same.example", 1)
					binary.BigEndian.PutUint16(q, uint16(i+1))
					if v.err != nil || !bytes.Equal(v.packet, domesticReply(q, 0, near)) {
						t.Fatal("lost reply or mixed up callers")
					}
				}
			}
			batchNext(t, pending.done)
			// A cancelled lookup's connection is closed on a goroutine of its own, which may still be counting it
			// off. One that is never released fails below.
			for limit := time.Now().Add(time.Second); dnsLeftover(e) && time.Now().Before(limit); {
				time.Sleep(time.Millisecond)
			}
			if got := r.askedNow(); !slices.Equal(got, []string{"proxy:same.example", "direct:same.example"}) {
				t.Fatalf("unexpected duplicate work: %v", got)
			}
			if s := e.Stats(); dnsLeftover(e) || wantErr == ErrChanged && s.Active != 0 || s.Opened != 2 {
				t.Fatalf("connections: %+v", s)
			}
			e.mu.Lock()
			inFlight := len(e.dnsBatch)
			e.mu.Unlock()
			if inFlight != 0 {
				t.Fatal("pending batch left behind")
			}
		})
	}
}

// A second website using the same IP may update the resolver's answer but
// must not remove protection for a previously observed node-bound service.
func TestRequeryDoesNotEraseSharedMapping(t *testing.T) {
	e, r := domesticEngine(t, true)
	shared := netip.MustParseAddr("114.6.7.8")
	r.remote["chatgpt.com"] = shared
	r.remote["shop.example"] = shared
	r.direct["shop.example"] = shared
	for _, name := range []string{"chatgpt.com", "shop.example"} {
		if _, err := e.ExchangeDNS(context.Background(), domesticQuery(name, 1)); err != nil {
			t.Fatal(err)
		}
	}
	if !slices.Equal(r.askedNow(), []string{"proxy:chatgpt.com", "proxy:shop.example", "direct:shop.example"}) {
		t.Fatal("wrong query sequence")
	}
	for i := range 2 {
		if i == 1 {
			if err := e.UpdateNetwork("other", true); err != nil {
				t.Fatal(err)
			}
		}
		if exitOf(t, e, r, shared.String()) != "proxy" {
			t.Fatal("lost guard for unnamed destination")
		}
		c, err := e.DialFlow(context.Background(), "tcp", netip.AddrPortFrom(shared, 443), "shop.example")
		if err != nil {
			t.Fatal(err)
		}
		_ = c.Close()
		r.mu.Lock()
		last := r.flows[len(r.flows)-1]
		r.mu.Unlock()
		if last != "direct:"+shared.String()+":443" {
			t.Fatal("guard overrode a named domestic flow")
		}
	}
}
