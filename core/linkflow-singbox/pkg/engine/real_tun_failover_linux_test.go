//go:build singbox && linux

package engine

import (
	"crypto/x509"
	"encoding/json"
	"io"
	"net"
	"strings"
	"testing"
	"time"

	mdns "github.com/miekg/dns"

	minibox "linkflow.local/mini-box"
)

// loopbackMini is mini-box behind the controller, with nodes and certificates of the test. The controller starts the App's
// mini-box itself, so it gets to see a document of the other core.
type loopbackMini struct {
	roots    *x509.CertPool
	document string
}

func (loopbackMini) IsLinked() bool { return true }

func (b loopbackMini) Start(params StartParams) (Instance, error) {
	params.ConfigJSON = b.document
	spec, ok := parseMini(params.ConfigJSON)
	if !ok {
		return nil, minibox.ErrConfig
	}
	links := loopbackLinks()
	proxy, extra, err := links.outbounds(spec, b.roots, params)
	if err != nil {
		return nil, err
	}
	return startMiniLinked(params, spec, minibox.Outbounds{Proxy: proxy, Direct: miniProtectedDial, Extra: extra}, b.roots, links)
}

// The whole way of a night in which the node dies: applications' own sockets, the TUN, the document, the controller with
// the phone's power profile, and what the VPN process says and hears.
func TestRealTunBackupTakesOverWhileLocked(t *testing.T) {
	requireRealTun(t)
	restorePowerAfter(t)
	kinds := tcpKinds()[:1] // Trojan
	for _, k := range tcpKinds() {
		if k.kind == "vmess" && len(kinds) == 1 {
			kinds = append(kinds, k)
		}
	}
	for _, core := range []string{"sing-box", "mini-box"} {
		t.Run(core, func(t *testing.T) {
			miniTestProtector(t, func(int) int32 { return 0 })
			fd, ip := realTun(t)
			ip("link", "set", "lo", "up")
			ip("route", "replace", "198.51.100.0/24", "dev", "lf-test0")
			ip("route", "replace", "8.8.4.4/32", "dev", "lf-test0")
			nodes := []*tcpNode{startTCPNode(t, kinds[0]), startTCPNode(t, kinds[1])}
			var backend Backend = &singBoxBackend{}
			document := failoverDocument(t, nodes, kinds, nil)
			if core == "mini-box" {
				roots := x509.NewCertPool()
				for _, n := range nodes {
					n.trusted(t, roots)
				}
				backend, document = loopbackMini{roots, miniFailoverDocument(t, nodes, kinds, nil)}, validTestConfig
			}
			c := NewController(backend)
			start := func() {
				t.Helper()
				if r := c.Start(StartParams{TunFd: fd, ConfigJSON: document, WorkDir: t.TempDir(), CacheDir: t.TempDir(),
					InitialBearer: "WIFI", InitialIface: "lo"}); !r.OK {
					t.Fatal(r.ErrorMessage)
				}
			}
			tell := func(message string) {
				t.Helper()
				if r := c.NotifyNetworkChange(message, 0, true); !r.OK {
					t.Fatal(r.ErrorMessage)
				}
			}
			// What the App reads: the metrics as JSON.
			uses := func(node string, changes, backups float64) {
				t.Helper()
				text, err := json.Marshal(c.Metrics())
				if err != nil {
					t.Fatal(err)
				}
				var m struct{ NodeFailover map[string]any }
				if err := json.Unmarshal(text, &m); err != nil {
					t.Fatal(err)
				}
				if f := m.NodeFailover; f["node"] != node || f["changes"] != changes || f["backups"] != backups {
					t.Errorf("%v, want %s, %v changes and %v backups", f, node, changes, backups)
				}
			}
			ask := func(name string, patience time.Duration) error {
				client := &mdns.Client{Timeout: patience}
				_, _, err := client.Exchange(new(mdns.Msg).SetQuestion(strings.ReplaceAll(name, " ", "-")+".example.com.", mdns.TypeA), "8.8.4.4:53")
				return err
			}
			open := func(patience time.Duration) (net.Conn, error) {
				conn, err := net.DialTimeout("tcp", echoTarget, patience)
				if err != nil {
					return nil, err
				}
				t.Cleanup(func() { conn.Close() })
				_ = conn.SetDeadline(time.Now().Add(patience))
				_, _ = io.WriteString(conn, sleepHello)
				_, err = io.ReadFull(conn, make([]byte, len(sleepHello)))
				return conn, err
			}
			works := func(what string) {
				t.Helper()
				if err := ask(what, 3*time.Second); err != nil {
					t.Errorf("%s: a name: %v", what, err)
				}
				if _, err := open(3 * time.Second); err != nil {
					t.Errorf("%s: a page: %v", what, err)
				}
				call, err := net.Dial("udp", "198.51.100.8:9")
				if err != nil {
					t.Fatal(err)
				}
				defer call.Close()
				_ = call.SetDeadline(time.Now().Add(3 * time.Second))
				_, _ = io.WriteString(call, what)
				got := make([]byte, 64)
				if n, err := call.Read(got); err != nil || string(got[:n]) != what {
					t.Errorf("%s: a datagram: %q %v", what, got[:n], err)
				}
			}

			tell("NODES|*") // the user connects
			start()
			defer c.Stop()
			works("before")
			uses("proxy_node_0", 0, 1)
			chat, err := open(3 * time.Second)
			if err != nil {
				t.Fatal(err)
			}
			c.UpdatePowerMode(PowerModeScreenOff + ":nofree")
			if n := nodes[1].count(); n != 0 {
				t.Errorf("%d connections to the backup before anything failed", n)
			}

			nodes[0].cut(t, nearSockets|farSockets|doorSocket)
			(&nodesPhone{failover: &nodeFailover{memory: c.nodes.memory}}).suspected()
			begin := time.Now()
			for ask("locked", 5*time.Second) != nil && time.Since(begin) < 20*time.Second {
			}
			t.Logf("a name after %v", time.Since(begin).Round(time.Millisecond))
			works("on the backup")
			uses("proxy_node_1", 1, 1)
			told(t, chat, "the chat", 8*time.Second)

			// The VPN process recovers the connection with a new core, as it does after a fault: the dead node is not tried
			// again, and what the user has decided meanwhile holds.
			before := len(nodes[0].accepted)
			c.Stop()
			start()
			works("after a recovery")
			uses("proxy_node_1", 1, 1)
			if n := len(nodes[0].accepted); n != before {
				t.Error("the dead node was used again")
			}
			tell("NODES|") // the user turns the failover off: the connection stays as it is
			uses("proxy_node_1", 1, 0)
			works("turned off")
			tell("NODES|proxy_node_0,proxy_node_1,proxy_node_gone")
			uses("proxy_node_1", 1, 1)

			// Another network: what failed before says nothing.
			(&nodesPhone{failover: &nodeFailover{memory: c.nodes.memory}}).suspected()
			if r := c.NotifyNetworkChange("CELLULAR|r0", 9, true); !r.OK {
				t.Fatal(r.ErrorMessage)
			}
			if m := c.nodes.memory; m.dials.count != 0 || m.lookups.count != 0 {
				t.Errorf("failures from another network: %+v %+v", m.dials, m.lookups)
			}
			works("on another network")

			// The user connects again, to the node that is selected. It is back.
			c.Stop()
			nodes[0].join(nearSockets | farSockets | doorSocket)
			tell("NODES|*")
			start()
			works("connected again")
			uses("proxy_node_0", 0, 1)
			if n := nodes[0].count(); n == before {
				t.Error("the selected node was not used")
			}
		})
	}
}
