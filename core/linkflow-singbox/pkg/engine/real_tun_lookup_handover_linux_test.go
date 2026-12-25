//go:build singbox && linux

package engine

import (
	"crypto/tls"
	"crypto/x509"
	"fmt"
	"net"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	mdns "github.com/miekg/dns"
	M "github.com/sagernet/sing/common/metadata"
)

// The whole way of a page whose names are being looked up when the phone changes networks: every name is found on the new
// network, and no application has to ask again. The first lookups on a network need one connection to the resolver.
func TestRealTunLookupsOutliveAChangeOfNetworks(t *testing.T) {
	requireRealTun(t)
	const page = 12
	for _, core := range []string{"sing-box", "mini-box"} {
		t.Run(core, func(t *testing.T) {
			miniTestProtector(t, func(int) int32 { return 0 })
			fd, ip := realTun(t)
			ip("link", "set", "lo", "up")
			ip("route", "replace", "8.8.4.4/32", "dev", "lf-test0")

			var questions, thinking atomic.Int64
			kinds := tcpKinds()[:1] // Trojan
			n := &tcpNode{sleepNode: newSleepNode(t)}
			n.service.other = func(c net.Conn, to M.Socksaddr) {
				if to.String() != "8.8.8.8:853" {
					return
				}
				d := &mdns.Conn{Conn: tls.Server(c, &tls.Config{Certificates: []tls.Certificate{n.resolver}})}
				var writing sync.Mutex
				for {
					q, err := d.ReadMsg()
					if err != nil {
						return
					}
					questions.Add(1)
					time.AfterFunc(time.Duration(thinking.Load()), func() {
						reply := new(mdns.Msg).SetReply(q)
						rr, _ := mdns.NewRR(q.Question[0].Name + " 300 IN A 198.51.100.8")
						reply.Answer = append(reply.Answer, rr)
						writing.Lock()
						defer writing.Unlock()
						_ = d.WriteMsg(reply)
					})
				}
			}
			n.listen(t, kinds[0].serve(t, n))
			var backend Backend = &singBoxBackend{}
			document := n.documentOf(t, kinds[0].document, kinds[0].kind, n.port, nil)
			if core == "mini-box" {
				roots := x509.NewCertPool()
				n.trusted(t, roots)
				backend, document = loopbackMini{roots, miniFailoverDocument(t, []*tcpNode{n}, kinds, func(document map[string]any) {
					delete(document, "backups")
					delete(document, "tag")
				})}, validTestConfig
			}
			c := NewController(backend)
			if r := c.Start(StartParams{TunFd: fd, ConfigJSON: document, WorkDir: t.TempDir(), CacheDir: t.TempDir(),
				InitialBearer: "WIFI", InitialIface: "lo"}); !r.OK {
				t.Fatal(r.ErrorMessage)
			}
			defer c.Stop()
			names := 0
			open := func(when string, many int, meanwhile func()) (connections int, asked int64) {
				t.Helper()
				connections, asked = n.count(), questions.Load()
				begin := time.Now()
				var wait sync.WaitGroup
				var lost atomic.Int32
				for range many {
					names++
					question := new(mdns.Msg).SetQuestion(fmt.Sprintf("n%d.example.com.", names), mdns.TypeA)
					wait.Go(func() {
						client := &mdns.Client{Timeout: 5 * time.Second}
						if reply, _, err := client.Exchange(question, "8.8.4.4:53"); err != nil || len(reply.Answer) != 1 {
							lost.Add(1)
						}
					})
				}
				if meanwhile != nil {
					time.Sleep(300 * time.Millisecond)
					meanwhile()
				}
				wait.Wait()
				took := time.Since(begin)
				time.Sleep(200 * time.Millisecond) // nothing more comes
				connections, asked = n.count()-connections, questions.Load()-asked
				t.Logf("%s: %d names, %d not found, %d connections, %d questions, %v", when, many, lost.Load(), connections, asked, took.Round(10*time.Millisecond))
				if n := lost.Load(); n != 0 {
					t.Errorf("%s: %d of %d names were not found", when, n, many)
				}
				return
			}
			id := 0
			change := func(to string) func() {
				return func() {
					if to != "RESET" { // that is the same network
						id++
					}
					if r := c.NotifyNetworkChange(to, id, true); !r.OK {
						t.Error(r.ErrorMessage)
					}
				}
			}
			expect := func(when string, connections int, asked int64, most int, questions int64) {
				t.Helper()
				if connections > most || asked > questions {
					t.Errorf("%s: %d connections and %d questions, want at most %d and %d", when, connections, asked, most, questions)
				}
			}
			open("connected", 1, nil)
			open("a page", page, nil)
			change("CELLULAR|lo")()
			connections, asked := open("one name on another network", 1, nil)
			expect("one name on another network", connections, asked, 1, 1)
			change("WIFI|lo")()
			connections, asked = open("a page on another network", page, nil)
			expect("a page on another network", connections, asked, 1, page)
			thinking.Store(int64(700 * time.Millisecond))
			for _, step := range []struct{ when, to string }{{"the network changes under a page", "CELLULAR|lo"}, {"its servers change under a page", "RESET"}} {
				change("WIFI|lo")()
				connections, asked = open(step.when, page, change(step.to))
				expect(step.when, connections, asked, 3, 3*page) // sing-box may ask once in the middle of the change
			}

			// On the way out of a Wi-Fi: there is no network for a while.
			lose := func() {
				if r := c.NotifyNetworkChange("LOST", id, false); !r.OK {
					t.Error(r.ErrorMessage)
				}
			}
			connections, asked = open("the network goes under a page and another comes", page, func() {
				lose()
				time.Sleep(600 * time.Millisecond)
				change("CELLULAR|lo")()
			})
			expect("the network goes under a page and another comes", connections, asked, 2, 2*page)
			if asked != 2*page {
				t.Errorf("%d questions for %d names: the network was not gone", asked, page) // and this would prove nothing
			}
			lose()
			connections, asked = open("a page without a network, until one comes", page, change("WIFI|lo"))
			expect("a page without a network, until one comes", connections, asked, 1, page)
		})
	}
}
