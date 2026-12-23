//go:build singbox && with_quic

package engine

import (
	"fmt"
	"io"
	"net"
	"testing"
	"time"

	M "github.com/sagernet/sing/common/metadata"
)

// lostSession is a phone in use: a shared connection to the resolver, one application's standing connection, and a node
// that can forget both.
type lostSession struct {
	*sleepingCore
	n      *sleepNode
	path   *switchedPath
	first  int
	second int
	flow   net.Conn
}

func newLostSession(t *testing.T, kind string, prepare func(n *sleepNode)) *lostSession {
	t.Helper()
	t.Parallel()
	n := newSleepNode(t)
	if prepare != nil {
		prepare(n)
	}
	l := &lostSession{n: n, first: n.serveQUIC(t, kind), second: n.serveQUIC(t, kind)}
	l.path = newSwitchedPath(t, l.first)
	l.sleepingCore = openSleeping(t, n.document(t, kind, l.path.front.LocalAddr().(*net.UDPAddr).Port), nil)
	for i := range 3 { // see TestSuspendedDeviceDoesNotWaitForADeadSession
		l.ask(t, fmt.Sprintf("before%d.example.com", i))
		time.Sleep(100 * time.Millisecond)
	}
	l.flow = l.open(t, echoTarget)
	l.echo(t, l.flow, sleepHello)
	time.Sleep(time.Second)
	return l
}

func (l *lostSession) forget(silent bool) {
	l.path.silent.Store(silent)
	l.path.target.Store(int32(l.second))
}

// ends waits until a connection on which nothing comes any more is closed.
func ends(t *testing.T, conn net.Conn, limit time.Duration) time.Duration {
	t.Helper()
	begin := time.Now()
	_ = conn.SetReadDeadline(begin.Add(limit))
	if _, err := conn.Read(make([]byte, 1)); err != io.EOF {
		t.Errorf("after %v: %v, want the end of the connection", time.Since(begin).Round(time.Millisecond), err)
	}
	return time.Since(begin)
}

// The server restarts, or a NAT forgets the session, while the phone is in use. Every request waited 30 seconds for the
// dead session, and failed.
func TestLostSessionIsReplacedAtOnce(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	for _, tc := range []struct {
		name, kind string
		silent     bool
		noticed    time.Duration // a new name is there
		told       time.Duration // a request that was under way ends
	}{
		{"hysteria2 restarted", "hysteria2", false, 2 * time.Second, 4 * time.Second},
		{"hysteria2 silent", "hysteria2", true, 5 * time.Second, 14 * time.Second},
		{"tuic silent", "tuic", true, 5 * time.Second, 14 * time.Second},
	} {
		t.Run(tc.name+" a new name", func(t *testing.T) {
			l := newLostSession(t, tc.kind, nil)
			l.forget(tc.silent)
			begin := time.Now()
			if err := l.lookup("new.example.com", 10*time.Second); err != nil { // one question, asked once
				t.Fatal(err)
			}
			l.echo(t, l.open(t, echoTarget), sleepHello)
			took := time.Since(begin)
			t.Logf("a name and a page after %v", took.Round(time.Millisecond))
			if took > tc.noticed {
				t.Errorf("took %v", took)
			}
			ends(t, l.flow, tc.told)
			if c := l.path.clients.Load(); c != 2 {
				t.Errorf("%d sessions, want 2", c)
			}
		})
		t.Run(tc.name+" a request under way", func(t *testing.T) {
			l := newLostSession(t, tc.kind, nil)
			l.forget(tc.silent)
			page := l.open(t, echoTarget)
			go func() { _, _ = page.Write([]byte(sleepHello)) }()
			t.Logf("told after %v", ends(t, page, tc.told).Round(time.Millisecond)) // and nothing else asks for anything
			begin := time.Now()
			l.echo(t, l.open(t, echoTarget), sleepHello)
			if took := time.Since(begin); took > time.Second {
				t.Errorf("the next request took %v", took)
			}
			ends(t, l.flow, time.Second)
			if c := l.path.clients.Load(); c != 2 {
				t.Errorf("%d sessions, want 2", c)
			}
		})
	}
}

// A lift, a tunnel: for a few seconds nothing gets through. The session outlives that, and so do its connections.
func TestShortGapKeepsConnectionsInUse(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	for _, kind := range []string{"hysteria2", "tuic"} {
		for _, gap := range []time.Duration{4 * time.Second, 12 * time.Second} {
			t.Run(fmt.Sprintf("%s %v", kind, gap), func(t *testing.T) {
				l := newLostSession(t, kind, nil)
				l.path.target.Store(1) // nobody is there
				go func() { _, _ = l.flow.Write([]byte("during the gap")) }()
				time.Sleep(gap)
				l.path.target.Store(int32(l.first))
				got := make([]byte, len("during the gap"))
				if _, err := io.ReadFull(l.flow, got); err != nil {
					t.Fatalf("the connection did not survive: %v", err)
				}
				l.ask(t, "after.example.com")
				l.echo(t, l.open(t, echoTarget), sleepHello)
				time.Sleep(miniQUICMaxUnanswered + time.Second)
				l.echo(t, l.flow, "still the same connection")
			})
		}
	}
}

// Nobody waits for anything, so nothing is opened: the next request does that.
func TestUnusedLostSessionIsOnlyClosed(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	for _, kind := range []string{"hysteria2", "tuic"} {
		t.Run(kind, func(t *testing.T) {
			l := newLostSession(t, kind, nil)
			_ = l.flow.Close()
			l.forget(true)
			time.Sleep(miniQUICKeepAlive + 5*time.Second) // the library's next packet has left
			before := l.path.up.Load()
			time.Sleep(miniQUICKeepAlive + time.Second)
			if sent, c := l.path.up.Load()-before, l.path.clients.Load(); sent != 0 || c != 1 {
				t.Errorf("%d datagrams in the time of a keepalive, %d sessions, want none and 1", sent, c)
			}
			begin := time.Now()
			l.ask(t, "later.example.com")
			l.echo(t, l.open(t, echoTarget), sleepHello)
			if took := time.Since(begin); took > time.Second {
				t.Errorf("a name and a page took %v", took)
			}
		})
	}
}

// The phone is locked and an application waits for messages. It learns that its connection is gone, and what was opened to
// find that out does not stay.
func TestLostSessionWhileLocked(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	for _, kind := range []string{"hysteria2", "tuic"} {
		t.Run(kind, func(t *testing.T) {
			l := newLostSession(t, kind, nil)
			l.sleep.set(true)
			time.Sleep(4 * l.sleep.linger)
			l.forget(true)
			t.Logf("told after %v", ends(t, l.flow, 25*time.Second).Round(time.Millisecond))
			time.Sleep(4 * l.sleep.linger)
			before := l.path.up.Load()
			time.Sleep(miniQUICKeepAlive + time.Second)
			if sent, c := l.path.up.Load()-before, l.path.clients.Load(); sent != 0 || c > 3 {
				t.Errorf("%d datagrams in the time of a keepalive and %d sessions", sent, c)
			}
		})
	}
}

// The same while locked: the session that was only opened to find out whether the node answers must not go on beside the
// other, with keepalive packets of its own.
func TestShortGapWhileLockedLeavesOneSession(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	for _, kind := range []string{"hysteria2", "tuic"} {
		t.Run(kind, func(t *testing.T) {
			l := newLostSession(t, kind, nil)
			l.sleep.set(true)
			time.Sleep(4 * l.sleep.linger)
			l.path.target.Store(1)
			go func() { _, _ = l.flow.Write([]byte("during the gap")) }()
			time.Sleep(5 * time.Second)
			l.path.target.Store(int32(l.first))
			got := make([]byte, len("during the gap"))
			if _, err := io.ReadFull(l.flow, got); err != nil {
				t.Fatalf("the connection did not survive: %v", err)
			}
			const window = miniQUICKeepAlive + time.Second // one that lives sends something in it
			time.Sleep(window + 3*time.Second)
			if c, all := l.path.active(window), l.path.clients.Load(); c != 1 || all != 2 {
				t.Errorf("%d of %d sessions still send, want 1 of 2", c, all)
			}
		})
	}
}

// An answer that takes long is not a dead session: the node acknowledges what it gets.
func TestSlowDestinationIsNoLostSession(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	const slow = "203.0.113.9:80"
	for _, kind := range []string{"hysteria2", "tuic"} {
		t.Run(kind, func(t *testing.T) {
			l := newLostSession(t, kind, func(n *sleepNode) {
				other := n.service.other
				n.service.other = func(c net.Conn, to M.Socksaddr) {
					if to.String() != slow {
						other(c, to)
						return
					}
					b := make([]byte, 1024)
					for {
						read, err := c.Read(b)
						if err != nil {
							return
						}
						time.Sleep(7 * time.Second)
						if _, err := c.Write(b[:read]); err != nil {
							return
						}
					}
				}
			})
			thinking := l.open(t, slow)
			go func() { _, _ = thinking.Write([]byte(sleepHello)) }()
			for i := range 6 { // other requests meanwhile
				time.Sleep(time.Duration(i) * 400 * time.Millisecond)
				page := l.open(t, echoTarget)
				l.echo(t, page, sleepHello)
				_ = page.Close()
			}
			if _, err := io.ReadFull(thinking, make([]byte, len(sleepHello))); err != nil {
				t.Errorf("the slow answer did not arrive: %v", err)
			}
			l.echo(t, l.flow, "the standing connection")
			if c := l.path.clients.Load(); c != 1 {
				t.Errorf("%d sessions, want 1", c)
			}
		})
	}
}

// Nobody has asked for a name in a while, so the resolver's connection has to be opened anew, and that is what finds the
// session dead. The question must survive that: sing-box repeats only those it asked on an older connection.
func TestLostSessionFoundByAResolversHandshake(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	for _, tc := range []struct {
		name, kind string
		silent     bool
	}{{"hysteria2 restarted", "hysteria2", false}, {"hysteria2 silent", "hysteria2", true}, {"tuic silent", "tuic", true}} {
		t.Run(tc.name, func(t *testing.T) {
			l := newLostSession(t, tc.kind, nil)
			for _, r := range l.sleep.resolvers.Transports() {
				if k, ok := r.(interface{ CloseIdleConnections() }); ok {
					k.CloseIdleConnections()
				}
			}
			time.Sleep(300 * time.Millisecond)
			l.forget(tc.silent)
			begin := time.Now()
			l.ask(t, "new.example.com") // one question, asked once
			if took := time.Since(begin); took > 5*time.Second {
				t.Errorf("a name took %v", took)
			}
		})
	}
}
