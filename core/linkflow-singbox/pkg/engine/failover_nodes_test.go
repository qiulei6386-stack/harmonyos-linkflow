//go:build singbox && linux

package engine

import (
	"context"
	"crypto/x509"
	"encoding/json"
	"fmt"
	"io"
	"net"
	"runtime"
	"slices"
	"strings"
	"testing"
	"time"

	M "github.com/sagernet/sing/common/metadata"
	minibox "linkflow.local/mini-box"
)

// nodesPhone is a phone whose user has selected a node and named backups. Each is a node of its own on loopback; the
// selected one is the tcpPhone's.
type nodesPhone struct {
	*tcpPhone
	backups  []*tcpNode
	failover *nodeFailover
	service  func(t *testing.T, target string) net.Conn // opens a flow of the service whose own node is the selected one
}

func openNodesPhone(t *testing.T, core string, kinds ...tcpKind) *nodesPhone {
	t.Helper()
	var nodes []*tcpNode
	for _, k := range kinds {
		nodes = append(nodes, startTCPNode(t, k))
	}
	return openPhoneWith(t, core, nodes, kinds)
}

func openPhoneWith(t *testing.T, core string, nodes []*tcpNode, kinds []tcpKind) *nodesPhone {
	t.Helper()
	return openPhone(t, core, nodes, kinds, false)
}

// openPhone is openPhoneWith, and withService gives a service the selected node for its own.
func openPhone(t *testing.T, core string, nodes []*tcpNode, kinds []tcpKind, withService bool) *nodesPhone {
	t.Helper()
	p := &nodesPhone{tcpPhone: &tcpPhone{tcpNode: nodes[0], core: core}, backups: nodes[1:]}
	if core == "mini-box" {
		spec, ok := parseMini(miniFailoverDocument(t, nodes, kinds, nil))
		if !ok {
			t.Fatal("mini-box refuses the document")
		}
		roots := x509.NewCertPool()
		for _, n := range nodes {
			n.trusted(t, roots)
		}
		if withService {
			own := spec.primary()
			own.Tag = "x1"
			spec.Exits = []miniExit{own}
		}
		links := loopbackLinks()
		proxy, extra, err := links.outbounds(spec, roots, StartParams{})
		if err != nil {
			t.Fatal(err)
		}
		p.overMini(t, links, minibox.Outbounds{Proxy: proxy}, roots)
		p.failover = links.nodes
		p.service = func(t *testing.T, target string) net.Conn {
			t.Helper()
			c, err := extra["x1"](t.Context(), "tcp", target)
			if err != nil {
				t.Fatal(err)
			}
			t.Cleanup(func() { c.Close() })
			return c
		}
		return p
	}
	edit := func(document map[string]any) {
		const own = "proxy_node_0"
		dns, route := document["dns"].(map[string]any), document["route"].(map[string]any)
		dns["servers"] = append(dns["servers"].([]any), map[string]any{"type": "tls", "tag": "dns-own", "server": "8.8.8.8", "detour": own})
		route["rules"] = append(route["rules"].([]any), map[string]any{"port": 443, "outbound": own})
	}
	if !withService {
		edit = nil
	}
	c := openSleeping(t, failoverDocument(t, nodes, kinds, edit), nil)
	p.sing, p.look, p.open, p.failover, p.service = c, c.lookup, c.open, c.platform.failover, c.open
	return p
}

// failoverDocument is the App's document for the first node, with the others as its backups.
func failoverDocument(t *testing.T, nodes []*tcpNode, kinds []tcpKind, edit func(document map[string]any)) string {
	t.Helper()
	var document map[string]any
	var outbounds, tags, roots []any
	for i, n := range nodes {
		var one map[string]any
		if err := json.Unmarshal([]byte(n.documentOf(t, kinds[i].document, kinds[i].kind, n.port, kinds[i].change)), &one); err != nil {
			t.Fatal(err)
		}
		for _, o := range one["outbounds"].([]any) {
			switch o := o.(map[string]any); {
			case o["tag"] == "proxy":
				o["tag"] = fmt.Sprintf("proxy_node_%d", i)
				outbounds, tags = append(outbounds, o), append(tags, o["tag"])
			case i == 0:
				outbounds = append(outbounds, o)
			}
		}
		roots = append(roots, one["certificate"].(map[string]any)["certificate"].([]any)...)
		if i == 0 {
			document = one
		}
	}
	document["outbounds"] = append([]any{map[string]any{"type": "failover", "tag": "proxy", "outbounds": tags}}, outbounds...)
	document["certificate"].(map[string]any)["certificate"] = roots
	if edit != nil {
		edit(document)
	}
	text, err := json.Marshal(document)
	if err != nil {
		t.Fatal(err)
	}
	return string(text)
}

// miniFailoverDocument is the same for mini-box.
func miniFailoverDocument(t *testing.T, nodes []*tcpNode, kinds []tcpKind, edit func(document map[string]any)) string {
	t.Helper()
	var document map[string]any
	var backups []any
	for i, n := range nodes {
		q := kinds[i].mini
		q.Server, q.Port = "203.0.113.7", uint16(n.port)
		text, err := json.Marshal(q)
		if err != nil {
			t.Fatal(err)
		}
		var node map[string]any
		if err := json.Unmarshal(text, &node); err != nil {
			t.Fatal(err)
		}
		if node["tag"] = fmt.Sprintf("proxy_node_%d", i); i == 0 {
			document = node
		} else {
			backups = append(backups, node)
		}
	}
	document["linkflow_core"], document["policy"] = "mini-box", "global_proxy"
	document["dns_ip"], document["local_dns_ip"] = "8.8.8.8", "223.5.5.5"
	document["inbounds"] = []any{map[string]any{"type": "tun", "mtu": 1400, "address": []string{"10.88.0.2/24"}}}
	document["backups"] = backups
	if edit != nil {
		edit(document)
	}
	text, err := json.Marshal(document)
	if err != nil {
		t.Fatal(err)
	}
	return string(text)
}

// Nobody needs a check of a node any more, or the answer to a question, while the first of what comes back is just being read.
// The end does not wait for the reader, and two of the libraries' own Close look, without a lock, at what a Read sets then
// (endsBelow, miniEarlyStream.Close). Only the race detector can tell.
func TestChecksAndLookupsMayEndAtAnyTime(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	const method = "2022-blake3-aes-128-gcm"
	kinds := append(tcpKinds(), tcpKind{name: "shadowsocks 2022", document: "shadowsocks", kind: "shadowsocks",
		change: func(o map[string]any) { o["method"], o["password"] = method, testSS2022Key16 },
		mini:   miniNodeRequest{Protocol: "shadowsocks", Method: method, Password: testSS2022Key16},
		serve: func(t *testing.T, n *tcpNode) func(net.Conn) {
			server, err := shadowsocksServer(method, testSS2022Key16, n.service)
			if err != nil {
				t.Fatal(err)
			}
			return func(c net.Conn) { defer c.Close(); _ = server.NewConnection(context.Background(), c, M.Metadata{}) }
		}})
	t.Run("nodes", func(t *testing.T) {
		for _, k := range kinds {
			for _, core := range []string{"sing-box", "mini-box"} {
				if core == "mini-box" && k.mini.Protocol == "" {
					continue
				}
				t.Run(core+" "+k.name, func(t *testing.T) {
					t.Parallel()
					k, serve, ended := k, k.serve, make(chan struct{}, 9)
					k.serve = func(t *testing.T, n *tcpNode) func(net.Conn) {
						n.service.other = func(c net.Conn, _ M.Socksaddr) { // a resolver that says one byte, and no more
							if n, _ := c.Read(make([]byte, 2000)); n > 0 {
								_, _ = c.Write([]byte{0x16})
								_, _ = io.Copy(io.Discard, c)
								ended <- struct{}{}
							}
						}
						return serve(t, n)
					}
					p := openNodesPhone(t, core, k, k)
					alone := openTCPPhone(t, k, core) // without a backup nothing else orders the two
					const patience = 500 * time.Millisecond
					for name, ask := range map[string]func() error{
						"check": func() error {
							ctx, cancel := context.WithTimeout(t.Context(), patience)
							defer cancel()
							return p.failover.check(ctx, 1)
						},
						"lookup":        func() error { return alone.look("half.example.com", patience) },
						"with a backup": func() error { return p.look("half.example.com", patience) },
					} {
						if ask() == nil {
							t.Errorf("%s: half an answer is one", name)
						}
						select {
						case <-ended:
						case <-time.After(9 * time.Second):
							t.Errorf("%s: its connection is still open", name)
						}
					}
				})
			}
		}
	})
}

func (p *nodesPhone) locked() {
	if p.sing != nil {
		p.sing.sleep.set(true)
	}
}

// suspected: two requests have failed already, the first of them 20 seconds ago. What it takes to get there is tested on a
// virtual clock.
func (p *nodesPhone) suspected() {
	m := p.failover.memory
	m.mu.Lock()
	defer m.mu.Unlock()
	now := time.Now()
	m.dials = failureRun{2, now.Add(-20 * time.Second), now.Add(-time.Second)}
	m.lookups = m.dials
}

// moveOn: a trial has just found that the first backup works and the node in use does not.
func (p *nodesPhone) moveOn() {
	f, trial := p.failover, &nodeTrial{done: make(chan struct{}), stop: func() {}}
	f.memory.mu.Lock()
	f.trial = trial
	f.memory.mu.Unlock()
	f.decide(context.Background(), trial, 0, 1, nil)
}

// asks until there is an answer, as an application's resolver does. mini-box gives a question five seconds in all, so the
// one that starts the trial is answered only when it is asked again.
func (p *nodesPhone) asks(t *testing.T, name string, limit time.Duration) (took time.Duration) {
	t.Helper()
	begin := time.Now()
	var errs []error
	for range 2 {
		err := p.look(name, 10*time.Second)
		errs = append(errs, err)
		if took = time.Since(begin); err == nil {
			if took > limit {
				t.Errorf("%s took %v, want at most %v", name, took, limit)
			}
			return took
		}
		if p.core == "sing-box" {
			t.Errorf("%s: %v after %v", name, err, took)
		}
	}
	t.Errorf("%s: no answer after %v: %v", name, took, errs)
	return took
}

func (p *nodesPhone) uses(t *testing.T, node int, changes, trials uint64) *NodeFailoverReport {
	t.Helper()
	r := p.failover.stats()
	if p.failover.current() != node || r.Changes != changes || r.Trials != trials {
		t.Errorf("%+v, want node %d after %d changes and %d trials", *r, node, changes, trials)
	}
	return r
}

// hangUp: the node ends every connection it has, and says so.
func (n *tcpNode) hangUp() {
	n.mu.Lock()
	defer n.mu.Unlock()
	for _, c := range n.accepted {
		_ = c.SetLinger(0)
		_ = c.Close()
	}
}

// says sends text on a connection that has to live, and waits for the echo.
func says(t *testing.T, c net.Conn, text string) {
	t.Helper()
	go func() { _, _ = c.Write([]byte(text)) }()
	comes(t, c, text, 5*time.Second)
}

func eachFailoverPhone(t *testing.T, run func(t *testing.T, k tcpKind, p *nodesPhone)) {
	t.Helper()
	miniTestProtector(t, func(int) int32 { return 0 })
	t.Run("nodes", func(t *testing.T) {
		for _, k := range tcpKinds() {
			for _, core := range []string{"sing-box", "mini-box"} {
				if core == "mini-box" && k.mini.Protocol == "" {
					continue
				}
				t.Run(core+" "+k.name, func(t *testing.T) {
					t.Parallel()
					run(t, k, openNodesPhone(t, core, k, k))
				})
			}
		}
	})
}

// The phone is locked and the node dies. A question that is asked then gets its answer through the backup, and so does
// everything after it. Whoever waited on a connection through the dead node learns that it is gone, and connects again.
func TestBackupTakesOverFromADeadNode(t *testing.T) {
	eachFailoverPhone(t, func(t *testing.T, k tcpKind, p *nodesPhone) {
		standing, _, idle := p.inUse(t)
		if n := p.backups[0].count(); n != 0 {
			t.Fatalf("the backup got %d connections while the node worked", n)
		}
		p.locked()
		p.cut(t, nearSockets|farSockets|doorSocket)
		p.suspected()
		took := p.asks(t, "asked.while.locked.example.com", 10*time.Second)
		r := p.uses(t, 1, 1, 1)
		page := p.flow(t, echoTarget, "hello")
		comes(t, page, "hello", 3*time.Second)
		a := told(t, standing, "the application that sends", 8*time.Second)
		b := told(t, idle, "the application that listens", 8*time.Second)
		t.Logf("an answer after %v (%s), then the lost connections after %v and %v", took.Round(time.Millisecond), r.Reason, a.Round(time.Millisecond), (a + b).Round(time.Millisecond))
		again := p.flow(t, echoTarget, "again")
		comes(t, again, "again", 3*time.Second)
		if n := p.backups[0].count(); n == 0 {
			t.Error("nothing went through the backup")
		}
	})
}

// Another application has just sent something. That tells the core sooner that the way to the node is dead, and a question
// that was asked since is asked again on a new connection. Its time goes on all the same: sing-box gives a question ten
// seconds in all.
func TestQuestionIsAnsweredThoughItsConnectionIsGivenUp(t *testing.T) {
	eachFailoverPhone(t, func(t *testing.T, _ tcpKind, p *nodesPhone) {
		standing, _, _ := p.inUse(t)
		p.locked()
		p.cut(t, nearSockets|farSockets|doorSocket)
		p.asksAfterAHeartbeat(t, standing)
	})
}

func (p *nodesPhone) asksAfterAHeartbeat(t *testing.T, standing net.Conn) {
	t.Helper()
	p.suspected()
	go func() { _, _ = standing.Write([]byte("a heartbeat")) }()
	time.Sleep(time.Second)
	took := p.asks(t, "asked.while.locked.example.com", 9*time.Second)
	p.uses(t, 1, 1, 1)
	t.Logf("an answer after %v", took.Round(time.Millisecond))
}

// The node takes no new connections, but those it has go on: a load balancer in front of it has lost its way, or a
// provider lets the old ones run out. They are not cut, nor is an answer that takes long.
func TestLivingConnectionsStayWithTheOldNode(t *testing.T) {
	eachFailoverPhone(t, func(t *testing.T, k tcpKind, p *nodesPhone) {
		if k.shared {
			t.Skip("its requests need no new connection")
		}
		standing, waiting, idle := p.inUse(t)
		p.locked()
		p.cut(t, doorSocket)
		p.suspected()
		page := p.flow(t, echoTarget, "hello")
		comes(t, page, "hello", 12*time.Second)
		p.uses(t, 1, 1, 1)
		comes(t, waiting, "a hard question", 12*time.Second)
		time.Sleep(4 * time.Second) // the old connections have been asked by now
		says(t, idle, "a message after a while")
		says(t, standing, "and another")
	})
}

// The node takes every connection and carries nothing. Only the resolver can tell: that a site does not answer means
// nothing.
func TestBackupTakesOverFromANodeThatCarriesNothing(t *testing.T) {
	eachFailoverPhone(t, func(t *testing.T, k tcpKind, p *nodesPhone) {
		p.asksBefore(t)
		p.deaf.Store(true)
		p.hangUp() // what it carried before, it might go on carrying
		time.Sleep(50 * time.Millisecond)
		m := p.failover.memory
		m.mu.Lock()
		m.lookups = failureRun{2, time.Now().Add(-20 * time.Second), time.Now().Add(-time.Second)}
		m.mu.Unlock()
		silent := p.flow(t, echoTarget, "hello")
		time.Sleep(failoverSlow + time.Second)
		p.uses(t, 0, 0, 0)
		_ = silent.Close()
		p.asks(t, "asked.in.vain.example.com", 10*time.Second)
		if r := p.uses(t, 1, 1, 1); r.Reason != "answer" {
			t.Errorf("%+v", *r)
		}
		comes(t, p.flow(t, echoTarget, "hello"), "hello", 3*time.Second)
	})
}

// Nobody asks for anything. One application has a connection for its messages and sends a heartbeat on it now and then: that
// alone finds out that the node is dead, brings the backup, and has the application connect again.
func TestHeartbeatAloneBringsABackup(t *testing.T) {
	eachFailoverPhone(t, func(t *testing.T, k tcpKind, p *nodesPhone) {
		p.ask(t, "before.example.com", 5*time.Second)
		standing := p.flow(t, echoTarget, "standing")
		comes(t, standing, "standing", 5*time.Second)
		p.locked()
		time.Sleep(time.Second)
		p.cut(t, nearSockets|farSockets|doorSocket)
		p.suspected()
		go func() { _, _ = standing.Write([]byte("a heartbeat")) }()
		took := told(t, standing, "the application", 25*time.Second)
		if r := p.uses(t, 1, 1, 1); r.Reason != "connection" {
			t.Errorf("%+v", *r)
		}
		t.Logf("told after %v", took.Round(time.Millisecond))
		again := p.flow(t, echoTarget, "again")
		comes(t, again, "again", 3*time.Second)
	})
}

// Neither node can be reached: the phone is in a cellar. Everything stays, and works again when the network is back.
func TestNothingChangesWithoutANetwork(t *testing.T) {
	eachFailoverPhone(t, func(t *testing.T, k tcpKind, p *nodesPhone) {
		p.ask(t, "before.example.com", 5*time.Second)
		standing := p.flow(t, echoTarget, "standing")
		comes(t, standing, "standing", 5*time.Second)
		p.locked()
		all := []*tcpNode{p.tcpNode, p.backups[0]}
		for _, n := range all {
			n.cut(t, nearSockets|farSockets|doorSocket)
		}
		p.suspected()
		_ = p.look("in.the.cellar.example.com", 10*time.Second)
		time.Sleep(failoverSlow + time.Second)
		for _, n := range all {
			n.join(nearSockets | farSockets | doorSocket)
		}
		p.failover.changed(true) // what the App says when a network appears; here the connections outlive it
		for range 3 {
			if p.look("outside.again.example.com", 5*time.Second) == nil {
				break
			}
		}
		says(t, p.flow(t, echoTarget, ""), "a page")
		says(t, standing, "the same connection as before")
		if r := p.failover.stats(); r.Changes != 0 || r.Trials != 1 {
			t.Errorf("%+v", *r)
		}
	})
}

// A backup is not touched until it is needed, and keeps nothing open when it was only asked.
func TestAskedBackupKeepsNoConnection(t *testing.T) {
	eachFailoverPhone(t, func(t *testing.T, k tcpKind, p *nodesPhone) {
		p.ask(t, "before.example.com", 5*time.Second)
		b := p.backups[0]
		if n := b.count(); n != 0 {
			t.Errorf("%d connections to the backup before anything failed", n)
		}
		for _, locked := range []bool{false, true} { // sing-box closes what is idle when the phone is locked
			if locked {
				p.locked()
			} else if k.kind == "anytls" {
				continue // it makes no difference there
			}
			before := b.count()
			if err := p.failover.check(t.Context(), 1); err != nil {
				t.Fatal(err)
			}
			if b.count() == before {
				t.Error("the backup was not asked")
			}
			if k.kind == "anytls" {
				time.Sleep(12 * time.Second) // ten in mini-box, twice six at most in sing-box; 30 to 60 with the App's document
			}
			waitMini(t, fmt.Sprintf("the backup's connections to end, locked %v", locked), func() bool { return b.open.Load() == 0 })
		}
	})
}

// sing-box's library for AnyTLS wakes up every 30 seconds for as long as a client exists. A node that was never used has
// none.
func TestUnusedAnyTLSNodeDoesNotWakeUp(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	kinds := tcpKinds()
	k := kinds[slices.IndexFunc(kinds, func(k tcpKind) bool { return k.kind == "anytls" })]
	p := openNodesPhone(t, "sing-box", kinds[0], k)
	clients := func() int {
		stacks := make([]byte, 4<<20)
		return strings.Count(string(stacks[:runtime.Stack(stacks, true)]), "session.NewClient.func1(")
	}
	p.ask(t, "before.example.com", 5*time.Second)
	before := clients()
	if err := p.failover.check(t.Context(), 1); err != nil {
		t.Fatal(err)
	}
	if after := clients(); after != before+1 || before != 0 {
		t.Errorf("%d clients before the backup was asked, %d after", before, after)
	}
}

// A trial may be about to use a backup for the first time when the core ends. Nothing begins then that nobody would end.
func TestAnyTLSNodeDoesNotBeginAfterTheEnd(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	kinds := tcpKinds()
	k := kinds[slices.IndexFunc(kinds, func(k tcpKind) bool { return k.kind == "anytls" })]
	for _, used := range []bool{false, true} {
		p := openNodesPhone(t, "sing-box", kinds[0], k)
		if used {
			if err := p.failover.check(t.Context(), 1); err != nil {
				t.Fatal(err)
			}
		}
		before := p.backups[0].count()
		if err := p.sing.close(); err != nil {
			t.Fatal(err)
		}
		for range 2 {
			if err := p.failover.check(t.Context(), 1); err == nil {
				t.Errorf("used before %v: the node works after the end of the core", used)
			}
		}
		if n := p.backups[0].count() - before; n != 0 {
			t.Errorf("used before %v: %d connections after the end of the core", used, n)
		}
	}
}

// The App checks what it writes, but the core knows better what it can build. It refuses a node that cannot be built, and that
// is right for the one the user selected. A backup like that is only no use.
func TestBackupThatCannotBeBuilt(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	const user = "b831381d-6324-4d53-ad4f-8cda48b30811"
	tls := map[string]any{"enabled": true, "server_name": "tls.example.test"}
	for name, node := range map[string]map[string]any{
		"cipher":     {"type": "shadowsocks", "method": "rc4-none", "password": "x"},
		"plugin":     {"type": "shadowsocks", "method": "aes-128-gcm", "password": "x", "plugin": "kcptun"},
		"key length": {"type": "shadowsocks", "method": "2022-blake3-aes-128-gcm", "password": "AAAA"},
		"security":   {"type": "vmess", "uuid": user, "security": "rot13"},
		"flow":       {"type": "vless", "uuid": user, "flow": "xtls-rprx-direct", "tls": tls},
		"path":       {"type": "trojan", "password": "x", "tls": tls, "transport": map[string]any{"type": "ws", "path": "/%zz"}},
		"obfs":       {"type": "hysteria2", "password": "x", "tls": tls, "obfs": map[string]any{"type": "xor", "password": "x"}},
		"bandwidth":  {"type": "hysteria2", "password": "x", "tls": tls, "up_mbps": 12.5},
		"congestion": {"type": "tuic", "uuid": user, "password": "x", "tls": tls, "congestion_control": "fast"},
	} {
		t.Run(name, func(t *testing.T) {
			t.Parallel()
			kinds := []tcpKind{tcpKinds()[0], tcpKinds()[0], tcpKinds()[0]}
			nodes := []*tcpNode{startTCPNode(t, kinds[0]), startTCPNode(t, kinds[1]), startTCPNode(t, kinds[2])}
			broken := func(which int) string {
				return failoverDocument(t, nodes, kinds, func(d map[string]any) {
					list := d["outbounds"].([]any)
					for i, o := range list {
						if o := o.(map[string]any); o["tag"] == fmt.Sprintf("proxy_node_%d", which) {
							list[i] = map[string]any{"tag": o["tag"], "server": o["server"], "server_port": o["server_port"]}
							for key, value := range node {
								list[i].(map[string]any)[key] = value
							}
						}
					}
				})
			}
			if err := openDocument([]byte(broken(0))); err == nil || strings.Contains(err.Error(), "failover") {
				t.Errorf("the selected node: %v", err)
			}
			c := openSleeping(t, broken(1), nil)
			p := &nodesPhone{tcpPhone: &tcpPhone{tcpNode: nodes[0], core: "sing-box", sing: c, look: c.lookup, open: c.open}, backups: nodes[1:], failover: c.platform.failover}
			p.asks(t, "before.example.com", 5*time.Second)
			p.uses(t, 0, 0, 0)
			p.cut(t, nearSockets|farSockets|doorSocket)
			p.suspected()
			p.asks(t, "after.example.com", 10*time.Second)
			p.uses(t, 2, 1, 1)
		})
	}
}

// A service with a node of its own keeps it when the others move on, also when that node is the selected one. It is one
// node with one set of connections for all of them, nobody closes those because the others have left, and what the backup can
// do says nothing of the service's connections.
func TestServiceKeepsItsNodeWhenOthersMoveOn(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	for _, k := range tcpKinds() {
		if k.name != "trojan" && k.name != "vless grpc" && k.name != "anytls" {
			continue
		}
		for _, core := range []string{"sing-box", "mini-box"} {
			t.Run(core+" "+k.name, func(t *testing.T) {
				t.Parallel()
				p := openPhone(t, core, []*tcpNode{startTCPNode(t, k), startTCPNode(t, k)}, []tcpKind{k, k}, true)
				shared := k.name == "anytls" || k.shared && core == "sing-box" // what one has done with, the next takes up
				others := func() {
					t.Helper()
					c := p.open(t, bannerTarget)
					comes(t, c, "220 ready", 5*time.Second)
					_ = c.Close()
					time.Sleep(200 * time.Millisecond)
				}
				request := func(what string) {
					t.Helper()
					before := p.count()
					c := p.service(t, echoTarget)
					says(t, c, "hello")
					_ = c.Close()
					time.Sleep(200 * time.Millisecond)
					if n := p.count() - before; shared && n != 0 || !shared && n != 1 {
						t.Errorf("%s the service's request took %d new connections", what, n)
					}
				}
				others()
				request("after another's")
				standing := p.service(t, echoTarget)
				says(t, standing, "hello")
				others()
				p.moveOn()
				request("after the others have left the node,")
				if n := p.backups[0].count(); n != 0 {
					t.Errorf("the service made %d connections to the backup", n)
				}
				others()
				if p.backups[0].count() == 0 {
					t.Error("nothing went to the backup")
				}
				// Its node is silent for a while. The others are well, and do not have the service's connection cut off.
				p.locked()
				p.cut(t, nearSockets|farSockets|doorSocket)
				go func() { _, _ = standing.Write([]byte("a heartbeat")) }()
				time.Sleep(tcpLineSilence + 2500*time.Millisecond)
				p.join(nearSockets | farSockets | doorSocket)
				comes(t, standing, "a heartbeat", 10*time.Second)
				says(t, p.service(t, echoTarget), "hello again")
			})
		}
	}
}

// Nothing is prepared here: the node dies, applications ask for names and pages as they do, and time passes as it does.
func TestDeadNodeIsReplacedInRealTime(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	k := tcpKinds()[0]
	t.Run("nodes", func(t *testing.T) {
		for _, core := range []string{"sing-box", "mini-box"} {
			t.Run(core, func(t *testing.T) {
				t.Parallel()
				p := openNodesPhone(t, core, k, k)
				p.ask(t, "before.example.com", 5*time.Second)
				p.locked()
				p.cut(t, nearSockets|farSockets|doorSocket)
				begin := time.Now()
				for i := 0; ; i++ {
					err := p.look(fmt.Sprintf("try-%d.example.com", i), 5*time.Second)
					took := time.Since(begin)
					if err == nil {
						r := p.uses(t, 1, 1, 1)
						t.Logf("question %d is answered after %v (%s)", i+1, took.Round(100*time.Millisecond), r.Reason)
						break
					}
					if took > 40*time.Second {
						t.Fatal("no answer in 40 seconds")
					}
					time.Sleep(time.Second)
				}
				comes(t, p.flow(t, echoTarget, "hello"), "hello", 3*time.Second)
			})
		}
	})
}
