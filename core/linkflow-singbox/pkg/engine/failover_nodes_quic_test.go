//go:build singbox && with_quic && linux

package engine

import (
	"net"
	"testing"
	"time"
)

func quicKind(kind string) tcpKind {
	q := miniNodeRequest{Protocol: kind, Name: "tls.example.test", Password: "synthetic password"}
	if kind == "tuic" {
		q.UUID, q.ALPN, q.Congestion, q.UDPRelay = testVLESSUUID, "h3", "bbr", "native"
	}
	return tcpKind{name: kind, document: kind, kind: kind, shared: true, mini: q}
}

// startQUICWay is a node over QUIC, and the way to it.
func startQUICWay(t *testing.T, kind string) (*tcpNode, *switchedPath) {
	t.Helper()
	n := &tcpNode{sleepNode: newSleepNode(t)}
	path := newSwitchedPath(t, n.serveQUIC(t, kind))
	n.port = path.front.LocalAddr().(*net.UDPAddr).Port
	return n, path
}

const nobody = 1 // a port

// The same as TestBackupTakesOverFromADeadNode for nodes over QUIC, to one of the same kind and to one over TCP.
func TestBackupTakesOverFromADeadQUICNode(t *testing.T) {
	eachFailoverQUICPhone(t, func(t *testing.T, p *nodesPhone, path, _ *switchedPath) {
		standing, _, idle := p.inUse(t)
		p.locked()
		path.target.Store(nobody)
		p.suspected()
		took := p.asks(t, "asked.while.locked.example.com", 11*time.Second)
		p.uses(t, 1, 1, 1)
		page := p.flow(t, echoTarget, "hello")
		comes(t, page, "hello", 3*time.Second)
		go func() { _, _ = standing.Write([]byte("a heartbeat")) }()
		a := told(t, standing, "the application that sends", 8*time.Second)
		b := told(t, idle, "the application that listens", 20*time.Second)
		t.Logf("an answer after %v, then the lost connections after %v and %v", took.Round(time.Millisecond), a.Round(time.Millisecond), (a + b).Round(time.Millisecond))
		before := path.clients.Load()
		says(t, page, "still there")
		time.Sleep(3 * time.Second)
		if n := path.clients.Load() - before; n != 0 {
			t.Errorf("the dead node was asked for %d more sessions", n)
		}
	})
}

// See TestQuestionIsAnsweredThoughItsConnectionIsGivenUp.
func TestQuestionIsAnsweredThoughItsQUICSessionIsGivenUp(t *testing.T) {
	eachFailoverQUICPhone(t, func(t *testing.T, p *nodesPhone, path, _ *switchedPath) {
		standing, _, _ := p.inUse(t)
		p.locked()
		path.target.Store(nobody)
		p.asksAfterAHeartbeat(t, standing)
	})
}

// See TestHeartbeatAloneBringsABackup.
func TestHeartbeatAloneBringsABackupForQUIC(t *testing.T) {
	eachFailoverQUICPhone(t, func(t *testing.T, p *nodesPhone, path, backup *switchedPath) {
		p.ask(t, "before.example.com", 5*time.Second)
		standing := p.flow(t, echoTarget, "standing")
		comes(t, standing, "standing", 5*time.Second)
		p.locked()
		time.Sleep(time.Second)
		path.target.Store(nobody)
		p.suspected()
		go func() { _, _ = standing.Write([]byte("a heartbeat")) }()
		took := told(t, standing, "the application", 25*time.Second)
		p.uses(t, 1, 1, 1)
		t.Logf("told after %v", took.Round(time.Millisecond))
		again := p.flow(t, echoTarget, "again")
		comes(t, again, "again", 3*time.Second)
	})
}

// A backup that was asked and is not needed goes back to sleep: a session nobody uses would send a packet every few
// seconds, all night.
func TestAskedQUICBackupKeepsNoSession(t *testing.T) {
	eachFailoverQUICPhone(t, func(t *testing.T, p *nodesPhone, path, backup *switchedPath) {
		if backup == nil {
			t.Skip("not over QUIC")
		}
		p.ask(t, "before.example.com", 5*time.Second)
		if n := backup.up.Load(); n != 0 {
			t.Errorf("%d datagrams to the backup before anything failed", n)
		}
		p.locked()
		if p.failover.check(t.Context(), 1) != nil {
			t.Fatal("the backup does not work")
		}
		time.Sleep(12 * time.Second) // mini-box keeps an unused connection for ten
		before := backup.up.Load()
		time.Sleep(miniQUICKeepAlive + time.Second)
		if n := backup.up.Load() - before; n != 0 || before == 0 {
			t.Errorf("%d datagrams in the time of a keepalive, %d before", n, before)
		}
	})
}

func eachFailoverQUICPhone(t *testing.T, run func(t *testing.T, p *nodesPhone, path, backup *switchedPath)) {
	t.Helper()
	miniTestProtector(t, func(int) int32 { return 0 })
	t.Run("nodes", func(t *testing.T) {
		for _, core := range []string{"sing-box", "mini-box"} {
			for _, kind := range []string{"hysteria2", "tuic"} {
				for _, to := range []string{kind, "trojan"} {
					t.Run(core+" "+kind+" to "+to, func(t *testing.T) {
						t.Parallel()
						n, path := startQUICWay(t, kind)
						kinds := []tcpKind{quicKind(kind), tcpKinds()[0]}
						var b *tcpNode
						var other *switchedPath
						if to == "trojan" {
							b = startTCPNode(t, kinds[1])
						} else {
							b, other = startQUICWay(t, to)
							kinds[1] = quicKind(to)
						}
						run(t, openPhoneWith(t, core, []*tcpNode{n, b}, kinds), path, other)
					})
				}
			}
		}
	})
}
