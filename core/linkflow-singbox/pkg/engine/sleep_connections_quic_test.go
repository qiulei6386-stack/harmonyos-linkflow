//go:build singbox && with_quic

package engine

import (
	"context"
	"crypto/tls"
	"fmt"
	"io"
	"net"
	"net/netip"
	"sync"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	"github.com/sagernet/sing-box/adapter"
	M "github.com/sagernet/sing/common/metadata"
)

// countingSocket is the node's own socket.
type countingSocket struct {
	net.PacketConn
	n *sleepNode
}

func (s countingSocket) ReadFrom(p []byte) (int, net.Addr, error) {
	n, from, err := s.PacketConn.ReadFrom(p)
	if err == nil {
		s.n.datagrams.Add(1)
		s.n.sessions.Store(from.String(), true)
	}
	return n, from, err
}

func (n *sleepNode) serveQUIC(t *testing.T, kind string) (port int) {
	t.Helper()
	socket, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { socket.Close() })
	node := hysteria2Config(kind, miniHysteria2Options{}, nil)
	if kind == "tuic" {
		node = tuicConfig(kind, miniTUICOptions{Congestion: "bbr", UDPRelay: "native"})
	}
	server := quicServerTLS{&miniQUICTLS{config: &tls.Config{Certificates: []tls.Certificate{n.certificate}}}}
	if n.quiet {
		node.serve(t, t.Context(), countingSocket{socket, n}, silentServerTLS{server}, n.service, n.patience)
	} else {
		node.serve(t, t.Context(), countingSocket{socket, n}, server, n.service, n.patience)
	}
	return socket.LocalAddr().(*net.UDPAddr).Port
}

// The session of a node over QUIC sent a packet every ten seconds for as long as the VPN was on, used or not.
func TestSleepingSingBoxLetsTheQUICSessionGo(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	for _, kind := range []string{"hysteria2", "tuic"} {
		t.Run(kind, func(t *testing.T) {
			t.Parallel()
			n := newSleepNode(t)
			c := openSleeping(t, n.document(t, kind, n.serveQUIC(t, kind)), nil)
			testSleepingNode(t, c, func(t *testing.T) bool {
				time.Sleep(4 * c.sleep.linger)
				before := n.datagrams.Load()
				time.Sleep(miniQUICKeepAlive + time.Second)
				sent := n.datagrams.Load() - before
				t.Logf("%d datagrams in the time of a keepalive", sent)
				return sent != 0
			})
			sessions := 0
			n.sessions.Range(func(any, any) bool { sessions++; return true })
			if sessions != 3 { // before the sleep, for both messages, and after it
				t.Errorf("%d sessions, want 3", sessions)
			}
		})
	}
}

// switchedPath leads to a node on loopback, and from forget on to another that knows nothing of the first one's sessions:
// what a session finds whose server has given it up.
type switchedPath struct {
	front   *net.UDPConn
	target  atomic.Int32
	silent  atomic.Bool  // sessions of another node get no answer at all, not even that they are unknown
	clients atomic.Int32 // sockets seen
	up      atomic.Int64 // datagrams from them
	last    sync.Map     // client to the time of its last one
}

func newSwitchedPath(t *testing.T, port int) *switchedPath {
	t.Helper()
	front, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	p := &switchedPath{front: front}
	p.target.Store(int32(port))
	type way struct {
		client netip.AddrPort
		node   int32
	}
	ways := map[way]net.Conn{}
	home := map[netip.AddrPort]int32{} // the node a client started with
	done := make(chan struct{})
	t.Cleanup(func() {
		front.Close()
		<-done
		for _, c := range ways {
			c.Close()
		}
	})
	go func() {
		defer close(done)
		b := make([]byte, 65535)
		for {
			n, from, err := front.ReadFromUDPAddrPort(b)
			if err != nil {
				return
			}
			w := way{from, p.target.Load()}
			p.up.Add(1)
			p.last.Store(from, time.Now())
			if _, known := home[from]; !known {
				home[from] = w.node
				p.clients.Add(1)
			}
			if p.silent.Load() && home[from] != w.node {
				continue
			}
			c := ways[w]
			if c == nil {
				if c, err = net.DialUDP("udp", nil, &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: int(w.node)}); err != nil {
					return
				}
				ways[w] = c
				go func() {
					b := make([]byte, 65535)
					for {
						n, err := c.Read(b)
						if err != nil {
							return
						}
						if p.target.Load() == w.node {
							_, _ = front.WriteToUDPAddrPort(b[:n], from)
						}
					}
				}()
			}
			_, _ = c.Write(b[:n])
		}
	}()
	return p
}

// active counts the clients that sent something in this last while.
func (p *switchedPath) active(while time.Duration) (clients int) {
	p.last.Range(func(_, at any) bool {
		if time.Since(at.(time.Time)) < while {
			clients++
		}
		return true
	})
	return clients
}

// suspend is an hour in which the device did nothing at all: only the wall clock went on.
func (s *singBoxSleep) suspend() {
	s.mu.Lock()
	s.wall = s.wall.Add(-time.Hour)
	s.mu.Unlock()
	for _, n := range s.nodes.Outbounds() {
		if n, ok := n.(*restartingQUIC); ok {
			for _, q := range n.sessions() {
				if q.path.heard.Load() != 0 {
					q.path.heard.Add(-int64(time.Hour))
				}
			}
		}
	}
}

// After a night in the pocket the session is gone at the server and looks a second old here. Every request waited 30
// seconds for it, and failed.
func TestSuspendedDeviceDoesNotWaitForADeadSession(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	for _, kind := range []string{"hysteria2", "tuic"} {
		for _, unlocked := range []bool{true, false} {
			t.Run(kind+map[bool]string{true: " unlocked", false: " a message while locked"}[unlocked], func(t *testing.T) {
				t.Parallel()
				n := newSleepNode(t)
				first, second := n.serveQUIC(t, kind), n.serveQUIC(t, kind)
				path := newSwitchedPath(t, first)
				c := openSleeping(t, n.document(t, kind, path.front.LocalAddr().(*net.UDPAddr).Port), nil)
				c.sleep.linger = time.Minute // the device was suspended before the sweep
				c.sleep.set(true)
				// sing-box keeps the resolver's connection only once a first question has shown that the resolver allows it.
				for i := range 3 {
					c.ask(t, fmt.Sprintf("evening%d.example.com", i))
					time.Sleep(100 * time.Millisecond)
				}
				flow := c.open(t, echoTarget) // an application's standing connection
				c.echo(t, flow, sleepHello)

				path.target.Store(int32(second))
				c.sleep.suspend()
				if unlocked {
					c.sleep.set(false)
				}
				begin := time.Now()
				c.ask(t, "morning.example.com")
				c.echo(t, c.open(t, echoTarget), sleepHello)
				took := time.Since(begin)
				t.Logf("answered after %v", took.Round(time.Millisecond))
				if took > 3*time.Second {
					t.Errorf("a name and a page took %v", took)
				}
				time.Sleep(time.Second)
				_, _ = flow.Write([]byte("anybody there?")) // unless it has been told already
				t.Logf("the standing connection ended after %v", ends(t, flow, 14*time.Second).Round(time.Millisecond))
			})
		}
	}
}

// A suspension the server did not notice, or a clock set by hand, must not cost a connection in use anything.
func TestSuspensionKeepsConnectionsInUse(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	for _, kind := range []string{"hysteria2", "tuic"} {
		t.Run(kind, func(t *testing.T) {
			t.Parallel()
			n := newSleepNode(t)
			c := openSleeping(t, n.document(t, kind, n.serveQUIC(t, kind)), nil)
			c.sleep.set(true)
			c.ask(t, "www.example.com")
			old := c.open(t, echoTarget)
			c.echo(t, old, sleepHello)
			for i := range 4 {
				c.sleep.suspend()
				if i%2 == 0 { // else the node starts over first
					c.echo(t, old, "still the same connection")
				}
				c.ask(t, "www.example.com")
				fresh := c.open(t, echoTarget)
				c.echo(t, fresh, sleepHello)
				c.echo(t, old, "beside a new one")
				_ = fresh.Close()
			}
			_ = old.Close()
			time.Sleep(4 * c.sleep.linger)
			before := n.datagrams.Load()
			time.Sleep(miniQUICKeepAlive + time.Second)
			if sent := n.datagrams.Load() - before; sent != 0 {
				t.Errorf("%d datagrams in the time of a keepalive: a session was left behind", sent)
			}
		})
	}
}

type keptNode struct {
	singBoxQUIC
	keep   bool
	opened int
	closed int
	dialed func() net.Conn
}

func (n *keptNode) DialContext(context.Context, string, M.Socksaddr) (net.Conn, error) {
	return n.dialed(), nil
}

func (n *keptNode) ListenPacket(context.Context, M.Socksaddr) (net.PacketConn, error) {
	n.opened++
	return nil, net.ErrClosed
}
func (n *keptNode) InterfaceUpdated(context.Context) { n.closed++ }

func (n *keptNode) SetKeepIdleConnections(keep bool) { n.keep = keep }

// sing-box keeps idle sessions of the selected node only. A session that replaces another is no exception.
func TestRestartedNodeKeepsWhatItWasTold(t *testing.T) {
	for _, keep := range []bool{true, false} {
		o := &restartingQUIC{}
		o.open = func() (*quicSession, error) {
			s := newQUICSession(o)
			s.singBoxQUIC = &keptNode{keep: true}
			return s, nil
		}
		kept := func(s *quicSession) bool { return s.singBoxQUIC.(*keptNode).keep }
		first, _ := o.open()
		o.current = first
		o.SetKeepIdleConnections(keep)
		if o.session() != first {
			t.Fatal("started over without a reason")
		}
		first.path.heard.Store(time.Now().Add(-miniQUICMaxQuiet - time.Second).UnixNano())
		next := o.session()
		if next == first || kept(next) != keep || kept(first) || o.session() != next {
			t.Errorf("keep=%t: the new session has %t, the old one %t", keep, kept(next), kept(first))
		}
	}
}

// The network was away and comes back. That the new session gets through first proves nothing about the old one, whose
// last packet was still lost: only what it sends from then on counts.
func TestOldSessionGetsAnotherChance(t *testing.T) {
	for _, alive := range []bool{true, false} {
		synctest.Test(t, func(t *testing.T) {
			o := &restartingQUIC{asleep: func() bool { return false }}
			o.open = func() (*quicSession, error) {
				s := newQUICSession(o)
				s.singBoxQUIC = &keptNode{}
				return s, nil
			}
			pass := func(d time.Duration) {
				time.Sleep(d)
				synctest.Wait()
			}
			connect := func(s *quicSession) {
				s.mu.Lock()
				s.sockets = 1
				s.mu.Unlock()
			}
			node := func(s *quicSession) *keptNode { return s.singBoxQUIC.(*keptNode) }
			old, _ := o.open()
			o.current = old
			connect(old)
			old.path.received(time.Now())
			pass(time.Second)
			old.path.sent(time.Now()) // the network is gone
			pass(3500 * time.Millisecond)
			next := o.sessions()[0]
			if next == old || node(next).opened != 1 || node(old).closed != 0 {
				t.Fatalf("opened %d, closed %d, want a new session beside the old one", node(next).opened, node(old).closed)
			}
			old.path.sent(time.Now()) // still gone
			pass(2 * time.Second)
			connect(next)
			next.path.received(time.Now()) // it is back
			pass(4 * time.Second)
			if node(old).closed != 0 {
				t.Fatal("closed for a packet that was lost before the network was back")
			}
			old.path.sent(time.Now())
			if alive {
				pass(time.Second)
				old.path.received(time.Now())
			}
			pass(time.Minute)
			if closed := node(old).closed != 0; closed == alive {
				t.Errorf("alive=%t, closed=%t", alive, closed)
			}
		})
	}
}

// The old session is back before the new one got through. The next request must not wait for the new one's handshake,
// whose next attempt may be seconds away or already too late.
func TestOldSessionThatIsBackIsUsedAgain(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		o := &restartingQUIC{asleep: func() bool { return false }, keep: true}
		o.open = func() (*quicSession, error) {
			s := newQUICSession(o)
			s.singBoxQUIC = &keptNode{}
			return s, nil
		}
		old, _ := o.open()
		o.current, old.sockets = old, 1
		old.path.received(time.Now())
		time.Sleep(time.Second)
		old.path.sent(time.Now())
		time.Sleep(3100 * time.Millisecond)
		synctest.Wait()
		next := o.session()
		if next == old {
			t.Fatal("a request went to a session that does not answer")
		}
		old.path.sent(time.Now())
		time.Sleep(time.Second)
		old.path.received(time.Now())
		if o.session() != old || !old.singBoxQUIC.(*keptNode).keep || next.singBoxQUIC.(*keptNode).keep {
			t.Error("the next request waits for the new session")
		}
		next.path.received(time.Now()) // too late: nobody needs it any more
		if o.session() != old {
			t.Error("requests move without a reason")
		}
		time.Sleep(time.Minute)
	})
}

// A lookup gets the session just before it is given up. It must not be left waiting there.
func TestLookupOnASessionJustGivenUp(t *testing.T) {
	near, far := net.Pipe()
	defer far.Close()
	o := &restartingQUIC{}
	o.open = func() (*quicSession, error) {
		s := newQUICSession(o)
		s.singBoxQUIC = &keptNode{dialed: func() net.Conn { // at the worst moment
			s.path.heard.Store(time.Now().Add(-miniQUICMaxQuiet - time.Second).UnixNano())
			o.session()
			return near
		}}
		return s, nil
	}
	o.current, _ = o.open()
	if _, err := o.DialContext(adapter.ContextWithDNSTransportTag(t.Context(), "dns-remote"), "tcp", M.Socksaddr{}); err != nil {
		t.Fatal(err)
	}
	_ = near.SetDeadline(time.Now().Add(100 * time.Millisecond))
	if _, err := near.Write([]byte("a question")); err != io.ErrClosedPipe {
		t.Errorf("the lookup's connection is still open: %v", err)
	}
}
