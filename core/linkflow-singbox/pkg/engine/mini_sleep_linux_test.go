//go:build singbox && linux

package engine

import (
	"context"
	"crypto/x509"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"slices"
	"syscall"
	"testing"
	"time"

	mdns "github.com/miekg/dns"
	"golang.org/x/sys/unix"

	minibox "linkflow.local/mini-box"
)

// lockedMini is mini-box as it runs on the phone, with one node on loopback. Everything goes through the node, except what
// a test sends over direct.
type lockedMini struct {
	*tcpNode
	*miniInstance
	direct minibox.DialFunc
}

func openLockedMini(t *testing.T, k tcpKind) *lockedMini {
	t.Helper()
	p := &lockedMini{tcpNode: startTCPNode(t, k)}
	q := k.mini
	q.Server, q.Port = "203.0.113.7", uint16(p.port)
	p.start(t, q)
	return p
}

func (p *lockedMini) start(t *testing.T, q miniNodeRequest) {
	t.Helper()
	node, ok := miniNode(q)
	if !ok {
		t.Fatal("no such node in mini-box")
	}
	roots := x509.NewCertPool()
	p.trusted(t, roots)
	links := loopbackLinks()
	proxy, err := links.outbound(node, roots)
	if err != nil {
		t.Fatal(err)
	}
	pair, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = syscall.Close(pair[1]) })
	spec := testMiniBackendSpec()
	spec.DNS = netip.MustParseAddrPort("8.8.8.8:853")
	inst, err := startMiniLinked(StartParams{TunFd: pair[0]}, spec, minibox.Outbounds{Proxy: proxy, Direct: miniProtectedDial}, roots, links)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = inst.Stop() })
	p.miniInstance = inst.(*miniInstance)
	p.direct = p.track(miniProtectedDial)
}

func (p *lockedMini) lookup(t *testing.T, name string) {
	t.Helper()
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	q, _ := new(mdns.Msg).SetQuestion(mdns.Fqdn(name), mdns.TypeA).Pack()
	if _, err := p.engine.ExchangeDNS(ctx, q); err != nil {
		t.Fatalf("%s: %v", name, err)
	}
}

// flow is an application's connection through the node, after its first answer.
func (p *lockedMini) flow(t *testing.T) net.Conn {
	t.Helper()
	c, err := p.engine.DialFlow(t.Context(), "tcp", netip.MustParseAddrPort(echoTarget), "")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { c.Close() })
	p.says(t, c, "hello")
	return c
}

// aside is one that does not go through the node, to a listener of its own.
func (p *lockedMini) aside(t *testing.T) *net.TCPConn {
	t.Helper()
	ln, err := net.Listen("tcp4", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	go func() {
		if c, err := ln.Accept(); err == nil {
			_, _ = io.Copy(c, c)
			_ = c.Close()
		}
	}()
	c, err := p.direct(t.Context(), "tcp", ln.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { c.Close() })
	p.says(t, c, "hello")
	return c.(*miniTrackedConn).Conn.(*net.TCPConn)
}

func (p *lockedMini) says(t *testing.T, c net.Conn, text string) {
	t.Helper()
	if _, err := c.Write([]byte(text)); err != nil {
		t.Fatal(err)
	}
	comes(t, c, text, 5*time.Second)
}

// toNode are the connections to the node, in any order.
func (p *lockedMini) toNode() (all []*net.TCPConn) {
	for _, n := range p.links.lines {
		n.mu.Lock()
		for _, peer := range n.peers {
			for l := range peer.lines {
				all = append(all, l.conn)
			}
		}
		n.mu.Unlock()
	}
	return all
}

func tcpInfo(t *testing.T, c *net.TCPConn) (sent uint32, keepIdle time.Duration) {
	t.Helper()
	socket, err := c.SyscallConn()
	if err == nil {
		err = socket.Control(func(fd uintptr) {
			if info, err := unix.GetsockoptTCPInfo(int(fd), unix.IPPROTO_TCP, unix.TCP_INFO); err == nil {
				sent = info.Segs_out
			}
			seconds, _ := unix.GetsockoptInt(int(fd), unix.IPPROTO_TCP, unix.TCP_KEEPIDLE)
			keepIdle = time.Duration(seconds) * time.Second
		})
	}
	if err != nil {
		t.Error(err)
	}
	return sent, keepIdle
}

// packets counts what each connection sends meanwhile.
func packets(t *testing.T, conns []*net.TCPConn, meanwhile func()) (sent []uint32) {
	t.Helper()
	for _, c := range conns {
		n, _ := tcpInfo(t, c)
		sent = append(sent, n)
	}
	meanwhile()
	for i, c := range conns {
		n, _ := tcpInfo(t, c)
		sent[i] = n - sent[i]
	}
	return sent
}

func all(counts []uint32, ok func(uint32) bool) bool {
	for _, n := range counts {
		if !ok(n) {
			return false
		}
	}
	return true
}

func trojanKind() tcpKind { return tcpKinds()[0] }

// soonAlive has the kernel ask after so much silence instead of five minutes.
func soonAlive(t *testing.T, idle time.Duration) {
	before := miniKeepAlive
	miniKeepAlive.Idle, miniKeepAlive.Interval = idle, idle
	t.Cleanup(func() { miniKeepAlive = before })
}

// A connection that waits for messages sent a keepalive packet every five minutes, each at another time. Every one switches
// the radio of a locked phone on.
func TestLockedPhoneSendsNothingByItself(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	soonAlive(t, 2*time.Second)
	p := openLockedMini(t, trojanKind())
	for range 3 {
		p.flow(t)
	}
	conns := append(p.toNode(), p.aside(t), p.aside(t))
	if len(conns) != 5 {
		t.Fatalf("%d connections", len(conns))
	}
	if sent := packets(t, conns, func() { time.Sleep(5500 * time.Millisecond) }); !all(sent, func(n uint32) bool { return n >= 2 }) {
		t.Fatalf("awake: %d packets, want keepalive ones: the test sees nothing", sent)
	}

	p.setAsleep(true)
	p.flow(t) // made while the phone is locked
	conns = append(p.toNode(), conns[3:]...)
	conns = append(conns, p.aside(t))
	if len(conns) != 7 {
		t.Fatalf("%d connections", len(conns))
	}
	time.Sleep(200 * time.Millisecond) // for the last acknowledgements
	if sent := packets(t, conns, func() { time.Sleep(5500 * time.Millisecond) }); !all(sent, func(n uint32) bool { return n == 0 }) {
		t.Errorf("locked: %d packets, want none", sent)
	}

	// Something else is on its way: now each of them is asked once, and answers.
	if sent := packets(t, conns, func() { p.lookup(t, "push.example.com"); time.Sleep(1500 * time.Millisecond) }); !all(sent, func(n uint32) bool { return n == 1 }) {
		t.Errorf("in company: %d packets, want one of each", sent)
	}
	time.Sleep(4 * time.Second)
	if sent := packets(t, conns, func() { time.Sleep(2500 * time.Millisecond) }); !all(sent, func(n uint32) bool { return n == 0 }) {
		t.Errorf("afterwards: %d packets, want none", sent)
	}

	p.setAsleep(false)
	for i, c := range conns {
		if _, idle := tcpInfo(t, c); idle != miniKeepAlive.Idle && idle != time.Second { // that of one being asked
			t.Errorf("unlocked: connection %d asks after %v", i, idle)
		}
	}
	time.Sleep(1500 * time.Millisecond)
	for i, c := range conns {
		if _, idle := tcpInfo(t, c); idle != miniKeepAlive.Idle {
			t.Errorf("unlocked for a while: connection %d asks after %v", i, idle)
		}
	}
}

// Traffic all night does not have them asked with every packet.
func TestSilentConnectionsAreAskedRarely(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	p := openLockedMini(t, trojanKind())
	p.flow(t)
	idle := p.toNode()
	busy := p.flow(t)
	time.Sleep(miniAskAnew + 200*time.Millisecond)
	p.setAsleep(true)
	if sent := packets(t, idle, func() {
		for range 20 {
			p.says(t, busy, "tick")
			time.Sleep(50 * time.Millisecond)
		}
	}); sent[0] != 0 {
		t.Errorf("%d packets in the first five minutes", sent)
	}
	before := p.toNode()
	p.flow(t)                          // heard just now: no need to ask
	time.Sleep(200 * time.Millisecond) // for the last acknowledgement
	conns := append(idle, slices.DeleteFunc(p.toNode(), func(c *net.TCPConn) bool { return slices.Contains(before, c) })...)
	p.later(5 * time.Minute)
	if sent := packets(t, conns, func() {
		for range 40 {
			p.says(t, busy, "tick")
			time.Sleep(50 * time.Millisecond)
		}
	}); !slices.Equal(sent, []uint32{1, 0}) {
		t.Errorf("%d packets after them, want one on the silent connection only", sent)
	}
	// The clock is set back an hour: that is no reason to wait until it has caught up.
	p.later(-time.Hour)
	p.says(t, busy, "tick")
	if left := time.Until(time.Unix(0, p.sleep.due.Load())); left > miniKeepAlive.Idle {
		t.Errorf("not asked again for %v after the clock was set back", left)
	}
}

// later has the device suspended for so long: the wall clock goes on, and neither Go nor the kernel notes it.
func (p *lockedMini) later(d time.Duration) {
	s := &p.sleep
	s.mu.Lock()
	defer s.mu.Unlock()
	s.wall = s.wall.Add(-d)
	s.due.Store(s.due.Load() - int64(d))
}

// The network forgets the connections that wait for messages. Nobody heard of it: the application waited on. The first traffic
// finds it out, while the radio is on, and so does whoever unlocks the phone.
func TestLostConnectionsAreFoundInCompany(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	t.Run("lost", testLostConnectionsAreFound) // together, before the protector goes
}

func testLostConnectionsAreFound(t *testing.T) {
	company := func(t *testing.T, p *lockedMini) { p.lookup(t, "push.example.com") }
	for name, find := range map[string]func(*testing.T, *lockedMini){
		"by a message":   company,
		"by the user":    func(_ *testing.T, p *lockedMini) { p.setAsleep(false) },
		"by a heartbeat": func(t *testing.T, p *lockedMini) { p.flow(t) },
	} {
		t.Run(name, func(t *testing.T) {
			t.Parallel()
			p := openLockedMini(t, trojanKind())
			lost := []net.Conn{p.flow(t), p.flow(t)}
			p.setAsleep(true)
			time.Sleep(200 * time.Millisecond)
			p.forget(t)
			living := p.flow(t)
			for _, c := range lost {
				_ = c.SetReadDeadline(time.Now().Add(1500 * time.Millisecond))
				if _, err := c.Read(make([]byte, 1)); err == nil || !isTimeout(err) {
					t.Fatalf("%v before anybody asked", err)
				}
			}
			time.Sleep(miniAskAnew) // the first ones have been silent for longer
			p.says(t, living, "still here")
			p.later(8 * time.Hour)
			find(t, p)
			for _, c := range lost {
				told(t, c, "a lost connection", 5*time.Second)
			}
			p.says(t, living, "and still")
		})
	}
	t.Run("not without a network", func(t *testing.T) {
		t.Parallel()
		p := openLockedMini(t, trojanKind())
		quiet := p.flow(t)
		p.setAsleep(true)
		time.Sleep(miniAskAnew + 200*time.Millisecond)
		p.cut(t, nearSockets|farSockets|doorSocket)
		p.later(8 * time.Hour)
		p.setAsleep(false)
		time.Sleep(5 * time.Second)
		p.join(nearSockets | farSockets | doorSocket)
		p.says(t, quiet, "nothing was lost")
	})
}

// Whatever is sent or arrives shows that the radio is on. A call that moves nothing does not. Direct connections are known
// for as long as they are open.
func TestWhatShowsThatTheRadioIsOn(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	p := openLockedMini(t, trojanKind())
	p.setAsleep(true)
	for _, end := range []string{"closed", "aborted"} {
		client, server, err := bufferedPipe()
		if err != nil {
			t.Fatal(err)
		}
		defer server.Close()
		c, err := p.track(func(context.Context, string, string) (net.Conn, error) { return client, nil })(t.Context(), "tcp", "198.51.100.1:443")
		if err != nil {
			t.Fatal(err)
		}
		for _, step := range []struct {
			what string
			do   func()
			want bool
		}{
			{"something was sent", func() { _, _ = c.Write([]byte("hello")) }, true},
			{"nothing was sent", func() { _, _ = c.Write(nil) }, false},
			{"something arrived", func() { _, _ = server.Write([]byte("hello")); _, _ = c.Read(make([]byte, 5)) }, true},
			{"the other side has finished", func() { _ = server.Close(); _, _ = c.Read(make([]byte, 5)) }, false},
		} {
			p.sleep.due.Store(0)
			if step.do(); (p.sleep.due.Load() != 0) != step.want {
				t.Errorf("%s: want %v", step.what, step.want)
			}
		}
		p.sleep.mu.Lock()
		before := len(p.sleep.direct)
		p.sleep.mu.Unlock()
		if end == "closed" {
			_ = c.Close()
		} else {
			_ = c.(interface{ Abort() error }).Abort()
		}
		p.sleep.mu.Lock()
		if after := len(p.sleep.direct); before != 1 || after != 0 {
			t.Errorf("%s: %d direct connections are known, %d afterwards", end, before, after)
		}
		p.sleep.mu.Unlock()
	}
}

func isTimeout(err error) bool {
	var e net.Error
	return errors.As(err, &e) && e.Timeout()
}

// After a request the connections that nobody needs any more end while the radio is still on, and not ten seconds later.
func TestLockedMiniClosesWhatNobodyUses(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	t.Run("nodes", func(t *testing.T) {
		for _, k := range tcpKinds() {
			if k.mini.Protocol == "" {
				continue
			}
			t.Run(k.name, func(t *testing.T) {
				t.Parallel()
				p := openLockedMini(t, k)
				after := time.Second // the time that connections wait for a next request, and this
				waits := 1
				if k.name == "anytls" {
					waits = 2 // the resolver's connection does, and then the one to the node that it was on
				}
				request := func(name string) {
					p.lookup(t, name)
					_ = p.flow(t).Close()
				}
				request("awake.example.com")
				time.Sleep(3 * time.Second)
				if p.open.Load() == 0 {
					t.Error("awake, the next request finds no connection open") // and this test would prove nothing
				}
				p.setAsleep(true) // what is there has been unused for longer
				p.empty(t, time.Duration(waits-1)*miniAsleepIdle+after)
				standing := p.flow(t)
				for i := range 2 {
					request(fmt.Sprintf("push%d.example.com", i))
					time.Sleep(time.Duration(waits)*miniAsleepIdle + after)
					if n := p.open.Load(); n != 1 {
						t.Errorf("%d connections to the node, want that in use", n)
					}
				}
				p.says(t, standing, "still here")
				_ = standing.Close()
				p.empty(t, time.Duration(waits)*miniAsleepIdle+after)
				p.setAsleep(false)
				request("again.example.com")
				time.Sleep(3 * time.Second)
				if p.open.Load() == 0 {
					t.Error("unlocked, the next request finds no connection open")
				}
				p.empty(t, time.Duration(waits)*10*time.Second)
			})
		}
	})
}

// empty waits until no connection to the node is left.
func (p *lockedMini) empty(t *testing.T, limit time.Duration) {
	t.Helper()
	for begin := time.Now(); p.open.Load() != 0; time.Sleep(20 * time.Millisecond) {
		if time.Since(begin) > limit {
			t.Errorf("%d connections to the node are left after %v", p.open.Load(), limit)
			return
		}
	}
}

// What a session leaves behind when it ends asleep is nothing.
func TestLockedMiniStops(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	p := openLockedMini(t, trojanKind())
	p.flow(t)
	direct := p.aside(t)
	p.setAsleep(true)
	p.lookup(t, "push.example.com")
	_ = p.Stop()
	p.setAsleep(false)
	p.setAsleep(true)
	p.used()
	if n := len(p.toNode()); n != 0 {
		t.Errorf("%d connections to the node", n)
	}
	_ = direct
	if len(p.sleep.direct) != 1 { // a test's own, that the engine knows nothing of
		t.Errorf("%d direct connections", len(p.sleep.direct))
	}
}
