//go:build singbox && linux

package engine

import (
	"crypto/tls"
	"crypto/x509"
	"net"
	"os"
	"path/filepath"
	"sync/atomic"
	"testing"
	"time"

	mdns "github.com/miekg/dns"
	M "github.com/sagernet/sing/common/metadata"
)

// The whole way of an application's question about a domestic site that is on no list: its own socket, the TUN, the App's
// document, the controller, a node with the resolver behind it, and the domestic resolver at its own address. The site
// stays reachable when the network changes, when the node dies, and when the VPN process recovers with a new core.
func TestRealTunKnownDomesticSiteNeedsNoNode(t *testing.T) {
	requireRealTun(t)
	const (
		site, abroad       = "shop.example.test.", "news.example.test."
		nodeSays, homeSays = "114.114.114.114", "114.5.6.7"
	)
	for _, core := range []string{"sing-box", "mini-box"} {
		t.Run(core, func(t *testing.T) {
			miniTestProtector(t, func(int) int32 { return 0 })
			fd, ip := realTun(t)
			ip("link", "set", "lo", "up")
			ip("addr", "replace", "223.5.5.5/32", "dev", "lo")
			ip("route", "replace", "8.8.4.4/32", "dev", "lf-test0")

			var atNode, atHome atomic.Int32
			answer := func(asked *atomic.Int32, address string) mdns.HandlerFunc {
				return func(w mdns.ResponseWriter, q *mdns.Msg) {
					reply := new(mdns.Msg).SetReply(q)
					if q.Question[0].Name == abroad {
						address = "198.51.100.8"
					}
					asked.Add(1)
					rr, _ := mdns.NewRR(q.Question[0].Name + " 300 IN A " + address)
					reply.Answer = append(reply.Answer, rr)
					_ = w.WriteMsg(reply)
				}
			}
			home, err := net.ListenPacket("udp4", "223.5.5.5:53")
			if err != nil {
				t.Fatal(err)
			}
			server := &mdns.Server{PacketConn: home, Handler: answer(&atHome, homeSays)}
			go server.ActivateAndServe()
			defer server.Shutdown()

			kinds := tcpKinds()[:1] // Trojan
			n := &tcpNode{sleepNode: newSleepNode(t)}
			n.service.other = func(c net.Conn, to M.Socksaddr) {
				if to.String() == "8.8.8.8:853" {
					behind := &mdns.Server{Handler: answer(&atNode, nodeSays), Listener: &oneConn{Conn: tls.Server(c, &tls.Config{Certificates: []tls.Certificate{n.resolver}})}}
					_ = behind.ActivateAndServe()
				}
			}
			n.listen(t, kinds[0].serve(t, n))
			var backend Backend = &singBoxBackend{}
			document := n.documentOf(t, smartDocument, kinds[0].kind, n.port, nil)
			if core == "mini-box" {
				roots := x509.NewCertPool()
				n.trusted(t, roots)
				lists := t.TempDir()
				for name, text := range map[string]string{"cn_domains.json": testRuleSets[testCNDomains], "cn_ip.json": `{"version":3,"rules":[{"ip_cidr":["114.0.0.0/8"]}]}`} {
					if err := os.WriteFile(filepath.Join(lists, name), []byte(text), 0o600); err != nil {
						t.Fatal(err)
					}
				}
				document = miniFailoverDocument(t, []*tcpNode{n}, kinds, func(document map[string]any) {
					plan := testPlan()
					plan["cn_domains_file"], plan["cn_ip_file"] = filepath.Join(lists, "cn_domains.json"), filepath.Join(lists, "cn_ip.json")
					delete(document, "backups")
					delete(document, "tag")
					document["policy"], document["routing"] = plan["policy"], plan
				})
				backend, document = loopbackMini{roots, document}, validTestConfig
			}
			c := NewController(backend)
			start := func() {
				t.Helper()
				if r := c.Start(StartParams{TunFd: fd, ConfigJSON: document, WorkDir: t.TempDir(), CacheDir: t.TempDir(),
					InitialBearer: "WIFI", InitialIface: "lo"}); !r.OK {
					t.Fatal(r.ErrorMessage)
				}
			}
			ask := func(name string, patience time.Duration) (string, error) {
				client := &mdns.Client{Timeout: patience}
				reply, _, err := client.Exchange(new(mdns.Msg).SetQuestion(name, mdns.TypeA), "8.8.4.4:53")
				if err != nil || len(reply.Answer) != 1 {
					return "", err
				}
				return reply.Answer[0].(*mdns.A).A.String(), nil
			}
			works := func(when string, node, home int32) {
				t.Helper()
				begin, n, h := time.Now(), atNode.Load(), atHome.Load()
				got, err := ask(site, 4*time.Second)
				t.Logf("%s: %s after %v", when, got, time.Since(begin).Round(time.Millisecond))
				if err != nil || got != homeSays {
					t.Errorf("%s: %q, %v", when, got, err)
				}
				waitMini(t, when+": the questions behind the node", func() bool { return atNode.Load()-n >= node })
				if n, h = atNode.Load()-n, atHome.Load()-h; n != node || h != home {
					t.Errorf("%s: %d questions behind the node and %d at home, want %d and %d", when, n, h, node, home)
				}
			}
			change := func(bearer string, id int) {
				t.Helper()
				if r := c.NotifyNetworkChange(bearer, id, true); !r.OK {
					t.Fatal(r.ErrorMessage)
				}
			}
			start()
			defer c.Stop()
			first := int32(2) // the second one is what a visitor from home would ask
			if core == "sing-box" {
				first = 1 + 2 // of its own: it finds out whether the resolver shares connections
			}
			works("the first time", first, 1)
			works("from memory", 0, 0)
			change("CELLULAR|lo", 9)
			works("on another network", 0, 1)
			before := atNode.Load()
			if got, err := ask(abroad, 4*time.Second); err != nil || got != "198.51.100.8" {
				t.Errorf("a site abroad: %q, %v", got, err)
			}
			waitMini(t, "the questions about a site abroad", func() bool { return atNode.Load()-before >= first })

			n.cut(t, nearSockets|farSockets|doorSocket)
			change("WIFI|lo", 10)
			works("with a dead node", 0, 1)
			if got, err := ask(abroad, time.Second); err == nil && got != "" {
				t.Errorf("a site abroad was found without the node: %q", got) // and this test would prove nothing
			}
			c.Stop()
			start()
			works("with a new core", 0, 1)
		})
	}
}

// oneConn is a listener with one connection.
type oneConn struct {
	net.Conn
	taken atomic.Bool
}

func (l *oneConn) Accept() (net.Conn, error) {
	if l.taken.Swap(true) {
		return nil, net.ErrClosed
	}
	return l.Conn, nil
}
func (l *oneConn) Addr() net.Addr { return l.LocalAddr() }
