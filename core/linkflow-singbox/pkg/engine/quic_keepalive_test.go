//go:build singbox && with_quic

package engine

import (
	"net"
	"testing"
	"time"
)

// A server ends a session it has not heard from for a while, and says so when the session begins. That of TUIC's authors
// waits ten seconds. A push message connection says nothing for minutes: something has to be sent in time, whatever the
// server's patience is.
func TestStandingConnectionOutlivesTheServersPatience(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	for _, kind := range []string{"hysteria2", "tuic"} {
		t.Run(kind, func(t *testing.T) {
			t.Parallel()
			n := newSleepNode(t)
			n.patience = 3 * time.Second
			c := openSleeping(t, n.document(t, kind, n.serveQUIC(t, kind)), nil)
			flow := c.open(t, echoTarget)
			c.echo(t, flow, sleepHello)
			time.Sleep(3 * n.patience)
			c.echo(t, flow, sleepHello)
		})
	}
}

// Every packet of a phone in a pocket costs seconds of its radio. One standing connection must not cause more of them than
// the server's patience asks for.
func TestStandingConnectionIsKeptWithFewPackets(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	for _, kind := range []string{"hysteria2", "tuic"} {
		t.Run(kind, func(t *testing.T) {
			t.Parallel()
			n := newSleepNode(t)
			path := newSwitchedPath(t, n.serveQUIC(t, kind))
			c := openSleeping(t, n.document(t, kind, path.front.LocalAddr().(*net.UDPAddr).Port), nil)
			flow := c.open(t, echoTarget)
			c.echo(t, flow, sleepHello)
			_ = flow.SetDeadline(time.Now().Add(time.Minute))
			c.sleep.set(true)
			time.Sleep(2 * time.Second)
			var times []time.Duration
			begin, seen := time.Now(), path.up.Load()
			for time.Since(begin) < 31*time.Second {
				time.Sleep(100 * time.Millisecond)
				if now := path.up.Load(); now != seen {
					if at := time.Since(begin).Round(100 * time.Millisecond); len(times) == 0 || at-times[len(times)-1] > time.Second {
						times = append(times, at)
					}
					seen = now
				}
			}
			t.Logf("sent at %v", times)
			if len(times) > 2 {
				t.Errorf("the radio was woken %d times in 31 s, want 2", len(times))
			}
			c.echo(t, flow, sleepHello)
		})
	}
}

// A time that the document names is the user's.
func TestNamedKeepAliveTimesAreKept(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	for _, named := range [][2]string{{"hysteria2", "keep_alive_period"}, {"tuic", "keep_alive_period"}, {"tuic", "heartbeat"}} {
		kind, key := named[0], named[1]
		t.Run(kind+" "+key, func(t *testing.T) {
			t.Parallel()
			n := newSleepNode(t)
			path := newSwitchedPath(t, n.serveQUIC(t, kind))
			document := n.documentOf(t, kind, kind, path.front.LocalAddr().(*net.UDPAddr).Port, func(node map[string]any) { node[key] = "1s" })
			c := openSleeping(t, document, nil)
			c.echo(t, c.open(t, echoTarget), sleepHello)
			time.Sleep(time.Second)
			before := path.up.Load()
			time.Sleep(6 * time.Second)
			if sent := path.up.Load() - before; sent < 4 {
				t.Errorf("%d packets in 6 s, want one a second", sent)
			}
		})
	}
}
