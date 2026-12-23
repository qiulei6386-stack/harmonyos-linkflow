//go:build singbox && with_quic

package engine

import (
	"context"
	"crypto/x509"
	"errors"
	"io"
	"net"
	"net/netip"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	mdns "github.com/miekg/dns"
	M "github.com/sagernet/sing/common/metadata"

	minibox "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
)

// miniPhone is mini-box in use on a node over QUIC, in virtual time.
type miniPhone struct {
	*quicNode
	engine *minibox.Engine
	wire   *memoryNet
	flow   net.Conn     // an application's standing connection
	dns    atomic.Int32 // connections to the resolver
}

func withMiniPhone(t *testing.T, config quicNodeConfig, run func(t *testing.T, p *miniPhone)) {
	quicBubble(t, config, 0, func(t *testing.T, n *quicNode, wire *memoryNet) {
		resolver := newSleepNode(t)
		p := &miniPhone{quicNode: n, wire: wire}
		n.service.other = func(c net.Conn, to M.Socksaddr) {
			if to.String() == thinkingTarget {
				b := make([]byte, 100)
				k, _ := c.Read(b)
				time.Sleep(9 * time.Second)
				_, _ = c.Write(b[:k])
				return
			}
			p.dns.Add(1)
			resolver.service.other(c, to)
		}
		roots := x509.NewCertPool()
		certificate, err := x509.ParseCertificate(resolver.resolver.Certificate[0])
		if err != nil {
			t.Fatal(err)
		}
		roots.AddCert(certificate)
		e, err := minibox.Open(minibox.Config{Default: policy.Proxy, ProxyDNS: netip.MustParseAddrPort("8.8.8.8:853"), ProxyDNSTLS: true,
			IPv4Only: true, Roots: roots}, minibox.Outbounds{Proxy: n.connect, Direct: n.connect})
		if err != nil {
			t.Fatal(err)
		}
		defer e.Close()
		p.engine = e
		p.lookup(t, "before.example.com")
		p.flow = p.request(t, echoTarget, "the standing connection")
		p.answer(t, p.flow, "the standing connection", time.Second)
		time.Sleep(5 * time.Second)
		run(t, p)
	})
}

// lookup asks once: an application whose lookup fails gets no answer and waits several seconds before it asks again.
func (p *miniPhone) lookup(t *testing.T, name string) (took time.Duration) {
	t.Helper()
	begin := time.Now()
	q, _ := new(mdns.Msg).SetQuestion(mdns.Fqdn(name), mdns.TypeA).Pack()
	if _, err := p.engine.ExchangeDNS(t.Context(), q); err != nil {
		t.Fatalf("%s: %v after %v", name, err, time.Since(begin))
	}
	return time.Since(begin)
}

func (p *miniPhone) request(t *testing.T, target, text string) net.Conn {
	t.Helper()
	c, err := p.engine.DialFlow(context.Background(), "tcp", netip.MustParseAddrPort(target), "")
	if err != nil {
		t.Fatal(err)
	}
	if _, err := c.Write([]byte(text)); err != nil {
		t.Fatal(err)
	}
	return c
}

func (p *miniPhone) answer(t *testing.T, c net.Conn, text string, patience time.Duration) {
	t.Helper()
	_ = c.SetReadDeadline(time.Now().Add(patience))
	got := make([]byte, len(text))
	if _, err := io.ReadFull(c, got); err != nil || string(got) != text {
		t.Fatalf("%q %v", got, err)
	}
}

// ends waits for the end of a connection on which nothing comes any more.
func (p *miniPhone) ends(t *testing.T, c net.Conn, limit time.Duration) (took time.Duration) {
	t.Helper()
	begin := time.Now()
	_ = c.SetReadDeadline(begin.Add(limit))
	if _, err := c.Read(make([]byte, 100)); !errors.Is(err, net.ErrClosed) {
		t.Errorf("after %v: %v, want the end of the connection", time.Since(begin), err)
	}
	return time.Since(begin)
}

func (p *miniPhone) forget(resets bool) {
	p.wire.cutAll()
	p.wire.mu.Lock()
	p.wire.resets = resets
	p.wire.mu.Unlock()
}

func (p *miniPhone) away(away bool) {
	p.wire.mu.Lock()
	p.wire.away = away
	p.wire.mu.Unlock()
}

func (p *miniPhone) connections(t *testing.T, opened, open int) {
	t.Helper()
	synctest.Wait()
	_, sockets := p.wire.taken()
	p.mu.Lock()
	left := len(p.sessions)
	p.mu.Unlock()
	if sockets != opened || left != open {
		t.Errorf("%d connections opened and %d left, want %d and %d", sockets, left, opened, open)
	}
}

// The server restarts, or a NAT forgets the connection, while the phone is in use. New flows moved to a new connection
// after 3 seconds, but a request that was under way hung for 30, and a lookup failed twice before one went through.
func TestMiniRequestsOutliveALostSession(t *testing.T) {
	hysteria2, tuic := timedConfigs()[0], timedConfigs()[1]
	for _, tc := range []struct {
		name                     string
		config                   quicNodeConfig
		resets                   bool
		name1, request, standing time.Duration
	}{
		{"hysteria2 restarted", hysteria2, true, 1500 * time.Millisecond, 2 * time.Second, 8 * time.Second},
		{"hysteria2 silent", hysteria2, false, 4 * time.Second, 10 * time.Second, 20 * time.Second},
		{"tuic silent", tuic, false, 4 * time.Second, 10 * time.Second, 20 * time.Second},
	} {
		within := func(t *testing.T, what string, took, limit time.Duration) {
			t.Helper()
			t.Logf("%s: %v", what, took.Round(10*time.Millisecond))
			if took > limit {
				t.Errorf("%s took %v, want %v at most", what, took, limit)
			}
		}
		t.Run(tc.name+" a new name", func(t *testing.T) {
			withMiniPhone(t, tc.config, func(t *testing.T, p *miniPhone) {
				p.forget(tc.resets)
				within(t, "a new name", p.lookup(t, "new.example.com"), tc.name1)
				p.answer(t, p.request(t, echoTarget, "GET /"), "GET /", time.Second)
				p.connections(t, 2, 2)
				p.ends(t, p.flow, tc.request)
				p.connections(t, 2, 1)
			})
		})
		t.Run(tc.name+" a request under way", func(t *testing.T) {
			withMiniPhone(t, tc.config, func(t *testing.T, p *miniPhone) {
				p.forget(tc.resets)
				within(t, "a request under way", p.ends(t, p.request(t, echoTarget, "GET /"), time.Minute), tc.request)
				p.ends(t, p.flow, time.Millisecond)
				begin := time.Now()
				p.answer(t, p.request(t, echoTarget, "GET / again"), "GET / again", time.Second)
				within(t, "asked again", time.Since(begin), 100*time.Millisecond) // on the connection that found it out
				p.connections(t, 2, 1)
			})
		})
		t.Run(tc.name+" a standing connection", func(t *testing.T) {
			withMiniPhone(t, tc.config, func(t *testing.T, p *miniPhone) {
				p.forget(tc.resets)
				within(t, "a standing connection", p.ends(t, p.flow, time.Minute), tc.standing)
				time.Sleep(miniQUICLinger + time.Second) // nobody asks for anything
				p.connections(t, 2, 0)
				time.Sleep(time.Second)
				p.wire.taken()
				time.Sleep(time.Hour)
				if up, _ := p.wire.taken(); up != 0 {
					t.Errorf("%d packets in an hour without a flow", up)
				}
			})
		})
	}
}

// For some seconds nothing gets through. The connection outlives that, and so do its flows.
func TestMiniShortGapKeepsFlows(t *testing.T) {
	for _, config := range timedConfigs() {
		for _, gap := range []time.Duration{2 * time.Second, 4 * time.Second, 7 * time.Second, 12 * time.Second} {
			t.Run(config.name+" "+gap.String(), func(t *testing.T) {
				withMiniPhone(t, config, func(t *testing.T, p *miniPhone) {
					p.away(true)
					if _, err := p.flow.Write([]byte("during the gap")); err != nil {
						t.Fatal(err)
					}
					time.Sleep(gap)
					p.away(false)
					p.answer(t, p.flow, "during the gap", 15*time.Second)
					p.lookup(t, "after.example.com")
					c := p.request(t, echoTarget, "GET /")
					p.answer(t, c, "GET /", time.Second)
					_ = c.Close()
					time.Sleep(time.Minute)
					if _, err := p.flow.Write([]byte("still the same")); err != nil {
						t.Fatal(err)
					}
					p.answer(t, p.flow, "still the same", time.Second)
					p.mu.Lock()
					defer p.mu.Unlock()
					if len(p.sessions) != 1 {
						t.Errorf("%d connections kept, want only the one in use", len(p.sessions))
					}
				})
			})
		}
	}
}

// QUIC repeats a packet at growing intervals. After a longer gap the next attempt can come so late that the server has
// already given the connection up, 30 seconds after it last heard from it. So a flow may survive or not, but it does not
// hang, and new requests do not wait for the outcome.
func TestMiniLongGapEndsInTime(t *testing.T) {
	for _, config := range timedConfigs() {
		for _, gap := range []time.Duration{16 * time.Second, 20 * time.Second, 26 * time.Second, 40 * time.Second} {
			t.Run(config.name+" "+gap.String(), func(t *testing.T) {
				withMiniPhone(t, config, func(t *testing.T, p *miniPhone) {
					p.away(true)
					if _, err := p.flow.Write([]byte("during the gap")); err != nil {
						t.Fatal(err)
					}
					time.Sleep(gap)
					p.away(false)
					p.lookup(t, "after.example.com") // within the time a lookup has
					p.answer(t, p.request(t, echoTarget, "GET /"), "GET /", time.Second)
					_ = p.flow.SetReadDeadline(time.Now().Add(20 * time.Second))
					got := make([]byte, 100)
					switch n, err := p.flow.Read(got); {
					case err == nil && string(got[:n]) == "during the gap":
						t.Log("survived")
					case errors.Is(err, net.ErrClosed):
						t.Log("ended")
					default:
						t.Errorf("the flow hangs: %q %v", got[:n], err)
					}
				})
			})
		}
	}
}

// Nobody waits for anything, so nothing is opened: the next request does that.
func TestMiniUnusedLostSessionIsOnlyClosed(t *testing.T) {
	for _, config := range timedConfigs() {
		t.Run(config.name, func(t *testing.T) {
			withMiniPhone(t, config, func(t *testing.T, p *miniPhone) {
				p.lookup(t, "last.example.com") // the resolver's connection is still open
				_ = p.flow.Close()
				p.forget(false)
				time.Sleep(time.Minute)
				p.connections(t, 1, 0)
				if took := p.lookup(t, "later.example.com"); took > time.Second {
					t.Errorf("a name took %v", took)
				}
			})
		})
	}
}

// An answer that takes long is no lost session: the node acknowledges what it gets.
func TestMiniSlowDestinationIsNoLostSession(t *testing.T) {
	for _, config := range timedConfigs() {
		t.Run(config.name, func(t *testing.T) {
			withMiniPhone(t, config, func(t *testing.T, p *miniPhone) {
				slow := p.request(t, thinkingTarget, "a hard question")
				for i := range 7 { // other requests meanwhile
					time.Sleep(time.Duration(i) * 300 * time.Millisecond)
					c := p.request(t, echoTarget, "GET /")
					p.answer(t, c, "GET /", time.Second)
					_ = c.Close()
				}
				p.answer(t, slow, "a hard question", 10*time.Second)
				p.connections(t, 1, 1)
			})
		})
	}
}

// A resolver that closes shared connections at work gets one for each lookup. One that was lost with its session must not
// count as that, however often it happens.
func TestMiniLostSessionsAreNotTheResolversFault(t *testing.T) {
	withMiniPhone(t, timedConfigs()[0], func(t *testing.T, p *miniPhone) {
		for _, name := range []string{"v", "w", "x", "y", "z"} {
			p.forget(true)
			p.lookup(t, name+".example.com")
			time.Sleep(2 * time.Second)
		}
		before := p.dns.Load()
		for _, name := range []string{"a", "b", "c", "d", "e"} {
			p.lookup(t, name+".example.com")
		}
		if opened := p.dns.Load() - before; opened > 1 {
			t.Errorf("%d connections for 5 lookups, want one at most", opened)
		}
	})
}

// The device slept, and the server has restarted. The first packet it sends to the old connection cannot be told from an
// answer. New requests must not go back there for it, and the old flows must not wait for 30 seconds because of it.
func TestMiniFirstResetIsNoSignOfLife(t *testing.T) {
	slept := func(t *testing.T, run func(t *testing.T, p *miniPhone)) {
		withMiniPhone(t, timedConfigs()[0], func(t *testing.T, p *miniPhone) {
			time.Sleep(11 * time.Second) // the resolver's connection is gone
			p.forget(true)
			p.mu.Lock()
			p.current.path.heard.Add(-int64(time.Hour))
			p.mu.Unlock()
			run(t, p)
			if took := p.ends(t, p.flow, time.Minute); took > 5*time.Second {
				t.Errorf("the standing connection ended after %v", took)
			}
			p.connections(t, 2, 1)
		})
	}
	t.Run("before the new connection answers", func(t *testing.T) {
		slept(t, func(t *testing.T, p *miniPhone) {
			for range 2 { // a reset arrives 20 ms after each packet, the first answer after 40 ms
				if _, err := p.flow.Write([]byte("anybody there?")); err != nil {
					t.Fatal(err)
				}
				time.Sleep(5 * time.Millisecond)
			}
			first := p.request(t, echoTarget, "GET /1")
			time.Sleep(20 * time.Millisecond)
			second := p.request(t, echoTarget, "GET /2")
			p.answer(t, first, "GET /1", time.Second)
			p.answer(t, second, "GET /2", time.Second)
		})
	})
	t.Run("after the new connection answered", func(t *testing.T) {
		slept(t, func(t *testing.T, p *miniPhone) {
			p.answer(t, p.request(t, echoTarget, "GET /1"), "GET /1", time.Second)
			time.Sleep(time.Second)
			if _, err := p.flow.Write([]byte("anybody there?")); err != nil {
				t.Fatal(err)
			}
			time.Sleep(time.Second)
			p.answer(t, p.request(t, echoTarget, "GET /2"), "GET /2", time.Second)
		})
	})
}

type packetFeed struct {
	net.Conn
	next []byte
}

func (f *packetFeed) Read(p []byte) (int, error) { return copy(p, f.next), nil }

// On a path that was given up, two packets that end differently show that it is back, and two that end alike that it is not.
func TestResetWatchTellsLifeFromResets(t *testing.T) {
	feed, path := &packetFeed{}, new(miniQUICPath)
	conn := watchQUIC(feed, path)
	arrive := func(end string) {
		t.Helper()
		feed.next = append(make([]byte, 30), end...)
		if _, err := conn.Read(make([]byte, 1500)); err != nil {
			t.Fatal(err)
		}
	}
	for _, tc := range []struct {
		name string
		ends []string
		back bool
		lost bool
	}{
		{"one packet", []string{"0123456789abcdef"}, false, false},
		{"two answers", []string{"0123456789abcdef", "0123456789ABCDEF"}, true, false},
		{"two resets", []string{"of this session.", "of this session."}, false, true},
	} {
		arrive("before the end 1")
		path.asked.Store(0)
		path.gaveUp.Store(time.Now().UnixNano())
		for _, end := range tc.ends {
			arrive(end)
		}
		if back, lost := path.back(time.Now()), path.asked.Load() != 0; back != tc.back || lost != tc.lost {
			t.Errorf("%s: back %t, lost %t", tc.name, back, lost)
		}
		path.gaveUp.Store(0)
		path.asked.Store(0)
		time.Sleep(time.Millisecond)
	}
}
