//go:build singbox && linux

package engine

import (
	"context"
	"crypto/tls"
	"fmt"
	"net"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	mdns "github.com/miekg/dns"
	"github.com/sagernet/sing-box/adapter"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
)

// talkingNode is a node that counts connections to itself and questions to the resolver behind it.
type talkingNode struct {
	*tcpNode
	core      *sleepingCore
	questions atomic.Int32
	thinking  atomic.Int64 // how long the resolver takes
	stuck     atomic.Int32 // where connections that come now get no further
	once      bool         // the resolver takes one question on each connection
	names     int
	ask       func(name string, patience time.Duration) error
}

const (
	atTheNode = 1 + iota
	atTheResolver
)

func openTalking(t *testing.T, k tcpKind, once bool) *talkingNode {
	t.Helper()
	miniTestProtector(t, func(int) int32 { return 0 })
	n := &talkingNode{tcpNode: &tcpNode{sleepNode: newSleepNode(t)}, once: once}
	n.service.other = func(c net.Conn, to M.Socksaddr) {
		if to.String() != "8.8.8.8:853" {
			return
		}
		if n.stuck.Load() == atTheResolver {
			<-t.Context().Done()
			return
		}
		d := &mdns.Conn{Conn: tls.Server(c, &tls.Config{Certificates: []tls.Certificate{n.resolver}})}
		var writing sync.Mutex
		for {
			q, err := d.ReadMsg()
			if err != nil {
				return
			}
			n.questions.Add(1)
			answer := func() {
				reply := new(mdns.Msg).SetReply(q)
				rr, _ := mdns.NewRR(q.Question[0].Name + " 300 IN A 198.51.100.8")
				reply.Answer = append(reply.Answer, rr)
				writing.Lock()
				defer writing.Unlock()
				_ = d.WriteMsg(reply)
			}
			if once {
				answer()
				return
			}
			time.AfterFunc(time.Duration(n.thinking.Load()), answer)
		}
	}
	serve := k.serve(t, n.tcpNode)
	n.listen(t, func(c net.Conn) {
		if n.stuck.Load() == atTheNode {
			<-t.Context().Done()
			_ = c.Close()
			return
		}
		serve(c)
	})
	n.core = openSleeping(t, n.documentOf(t, k.document, k.kind, n.port, k.change), nil)
	n.ask = n.core.lookup
	return n
}

// askAsync asks as sing-box does for an application: what fails is held for the next network.
func (n *talkingNode) askAsync(name string, patience time.Duration) error {
	ctx, cancel := context.WithTimeout(adapter.WithContext(context.Background(), &adapter.InboundContext{Inbound: "tun-in", InboundType: "tun"}), patience)
	defer cancel()
	done := make(chan error, 1)
	n.core.dns.ExchangeAsync(ctx, new(mdns.Msg).SetQuestion(mdns.Fqdn(name), mdns.TypeA), adapter.DNSQueryOptions{}, func(_ *mdns.Msg, err error) { done <- err })
	return <-done
}

// lookups asks for names at the same time, does something meanwhile, and returns what it took.
func (n *talkingNode) lookups(t *testing.T, names int, meanwhile func()) (connections, questions int) {
	t.Helper()
	connections, questions = n.count(), int(n.questions.Load())
	var wait sync.WaitGroup
	for range names {
		n.names++
		name := fmt.Sprintf("n%d.example.com", n.names)
		wait.Go(func() {
			if err := n.ask(name, 4*time.Second); err != nil {
				t.Errorf("%s: %v", name, err)
			}
		})
	}
	if meanwhile != nil {
		time.Sleep(100 * time.Millisecond)
		meanwhile()
	}
	wait.Wait()
	time.Sleep(100 * time.Millisecond) // sing-box's own questions
	return n.count() - connections, int(n.questions.Load()) - questions
}

// known has sing-box find out, and two lookups share a connection.
func (n *talkingNode) known(t *testing.T) {
	t.Helper()
	n.lookups(t, 1, nil)
	waitMini(t, "sing-box's own questions", func() bool { return n.questions.Load() == 3 && n.connections(t) == 0 })
	n.lookups(t, 2, nil)
	if c := n.connections(t); c != 1 {
		t.Fatalf("%d connections are remembered", c)
	}
}

func (n *talkingNode) expect(t *testing.T, what string, names, connections, questions int, meanwhile func()) {
	t.Helper()
	if c, q := n.lookups(t, names, meanwhile); c != connections || q != questions {
		t.Errorf("%s: %d connections and %d questions for %d names, want %d and %d", what, c, q, names, connections, questions)
	}
}

func (n *talkingNode) way() *resolverWay {
	r, _ := n.core.resolvers.Transport("dns-remote")
	return r.(tunnelResolver).resolver.(sharingResolver).way
}

// connections are those to the resolver that the core knows of.
func (n *talkingNode) connections(t *testing.T) int {
	t.Helper()
	way := n.way()
	way.mu.Lock()
	defer way.mu.Unlock()
	return len(way.open)
}

// resets are the occasions on which the resolvers' connections are given up.
func (n *talkingNode) resets() map[string]func() {
	return map[string]func(){
		"a change of networks": n.core.router.ResetNetwork,
		"a suspension": func() {
			n.core.sleep.mu.Lock()
			n.core.sleep.wall = n.core.sleep.wall.Add(-time.Hour)
			n.core.sleep.ran = n.core.sleep.ran.Add(-time.Second)
			n.core.sleep.mu.Unlock()
			n.core.sleep.look(time.Now())
		},
	}
}

// A lookup after a change of networks or a suspension takes one connection and one question, and so does a whole page.
func TestResolverStaysKnownAsOneThatShares(t *testing.T) {
	for _, occasion := range []string{"a change of networks", "a suspension"} {
		t.Run(occasion, func(t *testing.T) {
			n := openTalking(t, tcpKinds()[0], false)
			reset := n.resets()[occasion]
			n.known(t)
			n.expect(t, "a page", 12, 0, 12, nil)
			for i := range 3 {
				reset()
				n.expect(t, fmt.Sprintf("one name after %s, %d", occasion, i), 1, 1, 1, nil)
				reset()
				n.expect(t, fmt.Sprintf("a page after %s, %d", occasion, i), 12, 1, 12, nil)
			}
			if c := n.connections(t); c != 1 {
				t.Errorf("%d connections are remembered", c)
			}
			reset()
			waitMini(t, "the end of the connections", func() bool { return n.open.Load() == 0 && n.connections(t) == 0 })
		})
	}
}

// What a node makes of the context of a dial differs from kind to kind, and so does whether connections share one to the node.
func TestResolverStaysKnownBehindEveryKindOfNode(t *testing.T) {
	for _, k := range tcpKinds() {
		t.Run(k.name, func(t *testing.T) {
			n := openTalking(t, k, false)
			n.known(t)
			for range 2 {
				n.resets()["a suspension"]()
				before := n.connections(t)
				if _, q := n.lookups(t, 12, nil); q != 12 || before != 0 || n.connections(t) != 1 {
					t.Errorf("%d questions for 12 names, and from %d connections to %d", q, before, n.connections(t))
				}
			}
		})
	}
}

// Lookups under way are asked again on a new connection, whether theirs was open or still being opened.
func TestLookupsSurviveTheEndOfTheirConnection(t *testing.T) {
	for state, stuck := range map[string]int32{"open": 0, "being opened at the node": atTheNode, "being opened at the resolver": atTheResolver} {
		t.Run(state, func(t *testing.T) {
			n := openTalking(t, tcpKinds()[0], false)
			n.known(t)
			reset := n.resets()["a suspension"]
			if stuck == 0 {
				n.thinking.Store(int64(400 * time.Millisecond))
				n.expect(t, state, 12, 1, 24, reset) // the first connection is that of the lookups before
				return
			}
			reset()
			n.stuck.Store(stuck)
			begin := time.Now()
			n.expect(t, state, 12, 2, 12, func() {
				n.stuck.Store(0)
				reset()
			})
			if took := time.Since(begin); took > 2*time.Second {
				t.Errorf("after %v", took)
			}
		})
	}
}

// sing-box stops sharing for a minute after three connections in a row that broke under a question. A phone at the edge of a
// Wi-Fi changes networks more often than that while a page loads, and some of them lead nowhere.
func TestResolverStaysKnownAfterManyChangesUnderAPage(t *testing.T) {
	for _, nowhere := range []int{0, 2} {
		t.Run(fmt.Sprintf("%d lead nowhere", nowhere), func(t *testing.T) {
			n := openTalking(t, tcpKinds()[0], false)
			n.ask = n.askAsync
			n.known(t)
			n.thinking.Store(int64(300 * time.Millisecond))
			const pages = 6
			connections := 0
			for i := range pages {
				c, q := n.lookups(t, 12, func() {
					for range nowhere {
						n.stuck.Store(atTheResolver)
						n.core.router.ResetNetwork()
						time.Sleep(50 * time.Millisecond)
					}
					n.stuck.Store(0)
					n.core.router.ResetNetwork()
				})
				if connections += c - nowhere; c > nowhere+2 || q != 24 {
					t.Errorf("page %d: %d connections and %d questions for 12 names", i+1, c, q)
				}
			}
			if connections > pages*3/2 {
				t.Errorf("%d connections for %d pages, and some that led nowhere", connections, pages)
			}
			n.thinking.Store(0)
			if c, q := n.lookups(t, 12, nil); c > 1 || q != 12 {
				t.Errorf("a page afterwards: %d connections and %d questions for 12 names", c, q)
			}
		})
	}
}

// lateDialer opens connections whose end sing-box notices late, as on a busy phone.
type lateDialer struct {
	N.Dialer
	mu   sync.Mutex
	open []net.Conn
}

func (d *lateDialer) DialContext(ctx context.Context, network string, to M.Socksaddr) (net.Conn, error) {
	c, err := d.Dialer.DialContext(ctx, network, to)
	if err != nil {
		return nil, err
	}
	d.mu.Lock()
	defer d.mu.Unlock()
	d.open = append(d.open, c)
	return lateConn{c}, nil
}

// giveUp closes the connections as their node's watch does when it finds the way there dead.
func (d *lateDialer) giveUp() {
	d.mu.Lock()
	defer d.mu.Unlock()
	for _, c := range d.open {
		_ = c.Close()
	}
}

type lateConn struct{ net.Conn }

func (c lateConn) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	if err != nil {
		time.Sleep(200 * time.Millisecond)
	}
	return n, err
}

func (c lateConn) Write(p []byte) (int, error) {
	n, err := c.Conn.Write(p)
	if err != nil {
		time.Sleep(20 * time.Millisecond) // meanwhile all of a page's lookups have come
	}
	return n, err
}

// Until sing-box has noticed that a connection has ended, it asks new questions on it. They fail there, and take those along
// that wait for an answer. All of them are asked again, but once only: a connection at rest must not cost them that.
func TestLookupsSurviveAnEndThatIsNoticedLate(t *testing.T) {
	open := func(t *testing.T) (*talkingNode, *lateDialer) {
		n := openTalking(t, tcpKinds()[0], false)
		way := n.way()
		late := &lateDialer{Dialer: way.Dialer}
		way.Dialer = late
		n.known(t)
		return n, late
	}
	t.Run("at rest", func(t *testing.T) {
		n, _ := open(t)
		for i := range 3 {
			n.core.router.ResetNetwork()
			n.expect(t, fmt.Sprintf("a page right after a change, %d", i), 12, 1, 12, nil)
		}
	})
	for _, here := range []bool{true, false} {
		t.Run(fmt.Sprintf("under a page, given up here %t", here), func(t *testing.T) {
			n, late := open(t)
			end, connections := late.giveUp, 1
			if here { // the phone wakes up for the page, and then changes networks under it
				n.core.router.ResetNetwork()
				end, connections = n.core.router.ResetNetwork, 2
			}
			n.thinking.Store(int64(300 * time.Millisecond))
			n.expect(t, "a page before the end and one right after it", 12, connections, 36, func() {
				end()
				var next sync.WaitGroup
				for i := range 12 {
					next.Go(func() {
						if err := n.ask(fmt.Sprintf("next%d.example.com", i), 4*time.Second); err != nil {
							t.Errorf("right after the end: %v", err)
						}
					})
				}
				next.Wait()
			})
		})
	}
}

// awayDialer reaches nothing, and that shows when something is sent.
type awayDialer struct {
	N.Dialer
	dials atomic.Int32
}

func (d *awayDialer) DialContext(context.Context, string, M.Socksaddr) (net.Conn, error) {
	d.dials.Add(1)
	near, far := net.Pipe()
	_ = far.Close()
	return near, nil
}

// Asking again is for lookups whose connection has worked. While a node is away, each of them dials once.
func TestLookupsDialOnceWhileTheNodeIsAway(t *testing.T) {
	n := openTalking(t, tcpKinds()[0], false)
	n.known(t)
	n.core.router.ResetNetwork()
	way := n.way()
	working, away := way.Dialer, new(awayDialer)
	way.Dialer = away
	for i := range 3 {
		if err := n.ask(fmt.Sprintf("away%d.example.com", i), time.Second); err == nil {
			t.Fatal("it was answered")
		}
	}
	if dials := away.dials.Load(); dials != 3 {
		t.Errorf("%d dials for 3 names", dials)
	}
	way.Dialer = working
	n.expect(t, "a page when it is back", 12, 1, 12, nil)
}

type pipeDialer struct {
	N.Dialer
	far net.Conn
}

func (d *pipeDialer) DialContext(context.Context, string, M.Socksaddr) (near net.Conn, _ error) {
	near, d.far = net.Pipe()
	return near, nil
}

// sing-box counts the connections that broke under a question, and so does the way: one more closes the connection at rest.
// On a busy phone an end at rest may be noticed when the next question has been asked. It is at rest all the same.
func TestOnlyBreaksUnderAQuestionCount(t *testing.T) {
	for _, k := range []struct {
		who  string
		end  func(w *resolverWay, near, far net.Conn)
		late bool // it is known here before the reading ends
	}{
		{"given up here", func(w *resolverWay, _, _ net.Conn) { w.end() }, true},
		{"closed by sing-box", func(_ *resolverWay, near, _ net.Conn) { _ = near.Close() }, true},
		{"broken by the other side", func(_ *resolverWay, _, far net.Conn) { _ = far.Close() }, false},
	} {
		for _, atRest := range []bool{true, false} {
			t.Run(fmt.Sprintf("%s, at rest %t", k.who, atRest), func(t *testing.T) {
				d := new(pipeDialer)
				w := &resolverWay{Dialer: d, shared: true}
				for i := range breaksInARow - 1 {
					first := w.begin()
					c, err := w.DialContext(t.Context(), "tcp", M.Socksaddr{})
					if err != nil {
						t.Fatal(err)
					}
					w.over(first, nil)
					next := new(wayLookup)
					ask, end := func() { next = w.begin() }, func() { k.end(w, c, d.far) }
					read := func() {
						if _, err := c.Read(make([]byte, 1)); err == nil {
							t.Fatal("it is still open")
						}
					}
					switch {
					case !atRest:
						ask()
						end()
						read()
					case k.late:
						end()
						ask()
						read()
					default:
						end()
						read()
						ask()
					}
					if tooMany := w.over(next, nil); tooMany != (!atRest && i == breaksInARow-2) {
						t.Errorf("after %d: one more is too many: %t", i+1, tooMany)
					}
				}
			})
		}
	}
}

// A lookup without an answer tells neither that lookups share connections nor that the open one works.
func TestFailedLookupTellsNothingOfTheResolver(t *testing.T) {
	w := &resolverWay{Dialer: new(pipeDialer)}
	c, err := w.DialContext(t.Context(), "tcp", M.Socksaddr{})
	if err != nil {
		t.Fatal(err)
	}
	for _, answered := range []bool{false, true} {
		l := w.begin()
		err = nil
		if !answered {
			err = context.DeadlineExceeded
		}
		w.over(l, err)
		if works, shares := w.worked(c.(*wayConn)), w.end(); works != answered || shares != answered {
			t.Errorf("after a lookup, answered %t: the connection works %t, the resolver shares %t", answered, works, shares)
		}
	}
}

// Before lookups have shared a connection, sing-box goes on finding out by itself, and with a resolver that takes a single
// question on each connection it never stops. Those are found all the same.
func TestResolverThatIsNotKnownToShare(t *testing.T) {
	t.Run("not yet", func(t *testing.T) {
		n := openTalking(t, tcpKinds()[0], false)
		for range 3 {
			n.expect(t, "the first name", 1, 2, 3, nil)
			n.core.router.ResetNetwork()
		}
	})
	t.Run("never", func(t *testing.T) {
		n := openTalking(t, tcpKinds()[0], true)
		for range 3 {
			if c, q := n.lookups(t, 12, nil); c < 12 || q < 12 {
				t.Errorf("%d connections and %d questions for 12 names: the resolver shares", c, q)
			}
			n.core.router.ResetNetwork()
		}
	})
}
