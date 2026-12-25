//go:build singbox && with_quic && linux

package engine

import (
	"testing"
	"time"
)

// A node over QUIC: when nobody uses the connection any more, not one packet more is sent on it.
func TestLockedMiniLetsTheQUICSessionGo(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	for _, kind := range []string{"hysteria2", "tuic"} {
		t.Run(kind, func(t *testing.T) {
			n := newSleepNode(t)
			p := &lockedMini{tcpNode: &tcpNode{sleepNode: n}}
			q := miniNodeRequest{Protocol: kind, Server: "203.0.113.7", Port: uint16(n.serveQUIC(t, kind)), Name: "tls.example.test", Password: "synthetic password"}
			if kind == "tuic" {
				q.UUID, q.Congestion, q.UDPRelay, q.ALPN = testVLESSUUID, "bbr", "native", "h3"
			}
			p.start(t, q)
			sessions := func() (open int) {
				o := p.links.quic[0]
				o.mu.Lock()
				defer o.mu.Unlock()
				return len(o.sessions)
			}
			request := func() { p.lookup(t, "www.example.com"); _ = p.flow(t).Close() }
			request()
			time.Sleep(5 * time.Second)
			if sessions() != 1 {
				t.Fatal("awake, the next request finds no session") // and this test would prove nothing
			}
			p.setAsleep(true) // the resolver's connection goes, and then what it was on
			time.Sleep(miniAsleepIdle + time.Second)
			if n := sessions(); n != 0 {
				t.Errorf("%d sessions after the phone was locked", n)
			}
			p.engine.ResetDNS() // the answer is known
			request()
			time.Sleep(2*miniAsleepIdle + time.Second)
			before := n.datagrams.Load()
			time.Sleep(2 * time.Second)
			if sent := n.datagrams.Load() - before; sent != 0 || sessions() != 0 {
				t.Errorf("%d packets and %d sessions after a message", sent, sessions())
			}
			used := p.flow(t)
			time.Sleep(2*miniAsleepIdle + time.Second)
			p.says(t, used, "still here")
			if n := sessions(); n != 1 {
				t.Errorf("%d sessions for a connection in use", n)
			}
		})
	}
}
