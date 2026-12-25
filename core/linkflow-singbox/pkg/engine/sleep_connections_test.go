//go:build singbox

package engine

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"encoding/pem"
	"fmt"
	"io"
	"math/big"
	"net"
	"net/http"
	"net/netip"
	"os"
	"path/filepath"
	"slices"
	"sync"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	mdns "github.com/miekg/dns"
	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/adapter/outbound"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	"github.com/sagernet/sing/service"
)

const thinkingTarget = "203.0.113.9:80" // answers after nine seconds

// sleepNode is a node on loopback that also reaches the App's remote resolver, and what was seen of it from outside.
type sleepNode struct {
	service     *nodeService
	certificate tls.Certificate
	resolver    tls.Certificate
	datagrams   atomic.Int64  // from the client
	sessions    sync.Map      // the client's addresses: each session over QUIC has its own
	open        atomic.Int32  // TCP connections
	resolving   atomic.Int32  // connections to the resolver so far
	deaf        atomic.Bool   // it takes what it gets, and carries nothing
	patience    time.Duration // how long a session over QUIC may be silent, unless it is zero
	unused      time.Duration // how long the resolver keeps a connection that asks nothing, unless it is zero
	quiet       bool          // over QUIC it sends no keepalive packets, as the servers of the protocols' authors do
}

func newSleepNode(t *testing.T) *sleepNode {
	t.Helper()
	n := &sleepNode{service: &nodeService{}}
	n.service.deaf = n.deaf.Load
	n.certificate, _ = testCertificate(t, "tls.example.test")
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	template := &x509.Certificate{SerialNumber: big.NewInt(2), IPAddresses: []net.IP{net.IPv4(8, 8, 8, 8)}, NotBefore: time.Now().Add(-time.Hour),
		NotAfter: time.Now().Add(1000 * time.Hour), IsCA: true, BasicConstraintsValid: true, KeyUsage: x509.KeyUsageCertSign | x509.KeyUsageDigitalSignature}
	der, err := x509.CreateCertificate(rand.Reader, template, template, &key.PublicKey, key)
	if err != nil {
		t.Fatal(err)
	}
	n.resolver = tls.Certificate{Certificate: [][]byte{der}, PrivateKey: key}
	n.service.other = func(c net.Conn, to M.Socksaddr) {
		if to.String() != "8.8.8.8:853" {
			return
		}
		n.resolving.Add(1)
		d := &mdns.Conn{Conn: tls.Server(c, &tls.Config{Certificates: []tls.Certificate{n.resolver}})}
		for {
			if n.unused > 0 {
				_ = d.SetReadDeadline(time.Now().Add(n.unused))
			}
			q, err := d.ReadMsg()
			if err != nil {
				return
			}
			reply := new(mdns.Msg).SetReply(q)
			if rr, err := mdns.NewRR(q.Question[0].Name + " 300 IN A 198.51.100.8"); err == nil {
				reply.Answer = append(reply.Answer, rr)
			}
			if d.WriteMsg(reply) != nil {
				return
			}
		}
	}
	return n
}

// document is the App's own document for a kind of node, with this one in it. documentOf has change edit the node.
func (n *sleepNode) document(t *testing.T, kind string, port int) string {
	t.Helper()
	return n.documentOf(t, kind, kind, port, nil)
}

func (n *sleepNode) documentOf(t *testing.T, name, kind string, port int, change func(node map[string]any)) string {
	t.Helper()
	raw, err := os.ReadFile(filepath.Join("testdata", "app_documents.json"))
	if err != nil {
		t.Fatal(err)
	}
	var documents []struct {
		Name     string
		Document map[string]any
	}
	if err := json.Unmarshal(raw, &documents); err != nil {
		t.Fatal(err)
	}
	for _, d := range documents {
		if d.Name != name {
			continue
		}
		for _, o := range d.Document["outbounds"].([]any) {
			if o := o.(map[string]any); o["type"] == kind {
				o["server"], o["server_port"] = "127.0.0.1", port
				if o["password"] != nil {
					o["password"] = "synthetic password"
				}
				if o["uuid"] != nil {
					o["uuid"] = testVLESSUUID
				}
				for _, extra := range []string{"obfs", "up_mbps", "down_mbps", "transport"} {
					delete(o, extra)
				}
				if secure, ok := o["tls"].(map[string]any); ok {
					secure["server_name"] = "tls.example.test"
				}
				if change != nil {
					change(o)
				}
			}
		}
		var roots []string
		for _, c := range []tls.Certificate{n.certificate, n.resolver} {
			roots = append(roots, string(pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: c.Certificate[0]})))
		}
		d.Document["certificate"] = map[string]any{"store": "none", "certificate": roots}
		text, err := json.Marshal(d.Document)
		if err != nil {
			t.Fatal(err)
		}
		return string(text)
	}
	t.Fatalf("no document %q", name)
	return ""
}

// sleepingCore is sing-box as the App runs it, without a TUN: requests come from the test.
type sleepingCore struct {
	router   adapter.Router
	dns      adapter.DNSRouter
	sleep    *singBoxSleep
	platform *ohosPlatformAdapter
	close    func() error

	resolvers adapter.DNSTransportManager
}

func openSleeping(t *testing.T, document string, prepare func(*outbound.Registry)) *sleepingCore {
	t.Helper()
	ctx := service.ContextWithDefaultRegistry(context.Background())
	platform := newOhosPlatformAdapter(-1, "", "", nil)
	ctx = service.ContextWith[adapter.PlatformInterface](singBoxContext(ctx), platform)
	if prepare != nil {
		prepare(service.FromContext[adapter.OutboundRegistry](ctx).(*outbound.Registry))
	}
	options, err := readDocument(ctx, document)
	if err != nil {
		t.Fatal(err)
	}
	platform.follow(options, StartParams{})
	ctx = withBackups(ctx, options, platform.behind)
	options.Inbounds = nil
	instance, err := box.New(box.Options{Options: options, Context: ctx})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = instance.Close() })
	tracker := trackSingBox(ctx, instance, options.Outbounds, nil)
	tracker.sleep.linger = 300 * time.Millisecond
	if err := instance.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { tracker.sleep.set(false) })
	return &sleepingCore{instance.Router(), service.FromContext[adapter.DNSRouter](ctx), tracker.sleep, platform, instance.Close,
		service.FromContext[adapter.DNSTransportManager](ctx)}
}

func (c *sleepingCore) ask(t *testing.T, name string) {
	t.Helper()
	if err := c.lookup(name, 10*time.Second); err != nil {
		t.Fatalf("%s: %v", name, err)
	}
}

func (c *sleepingCore) lookup(name string, patience time.Duration) error {
	c.sleep.used(time.Now()) // the packet of the question
	ctx, cancel := context.WithTimeout(adapter.WithContext(context.Background(), &adapter.InboundContext{Inbound: "tun-in", InboundType: "tun"}), patience)
	defer cancel()
	reply, err := c.dns.Exchange(ctx, new(mdns.Msg).SetQuestion(mdns.Fqdn(name), mdns.TypeA), adapter.DNSQueryOptions{})
	if err == nil && len(reply.Answer) != 1 {
		err = fmt.Errorf("%d answers", len(reply.Answer))
	}
	return err
}

func (c *sleepingCore) open(t *testing.T, address string) net.Conn {
	t.Helper()
	client, server := net.Pipe()
	t.Cleanup(func() { client.Close() })
	go c.router.RouteConnectionEx(context.Background(), server, adapter.InboundContext{
		Inbound: "tun-in", InboundType: "tun", Network: N.NetworkTCP,
		Source: M.ParseSocksaddr("10.88.0.2:40000"), Destination: M.SocksaddrFromNetIP(netip.MustParseAddrPort(address)),
	}, func(error) { _ = server.Close() })
	_ = client.SetDeadline(time.Now().Add(30 * time.Second))
	return client
}

func (c *sleepingCore) echo(t *testing.T, conn net.Conn, text string) {
	t.Helper()
	c.sleep.used(time.Now()) // its packets
	go func() { _, _ = conn.Write([]byte(text)) }()
	got := make([]byte, len(text))
	if _, err := io.ReadFull(conn, got); err != nil || string(got) != text {
		t.Fatalf("%q %v", got, err)
	}
}

const sleepHello = "GET / HTTP/1.1\r\nHost: www.example.com\r\n\r\n"

// testSleepingNode is one phone, one node and one night: what stays open when nobody uses it, what does not close while
// somebody does, and that a message that arrives meanwhile gets through. quiet waits and tells what went on.
func testSleepingNode(t *testing.T, c *sleepingCore, quiet func(t *testing.T) (busy bool)) {
	c.ask(t, "www.example.com")
	flow := c.open(t, echoTarget)
	c.echo(t, flow, sleepHello)
	_ = flow.Close()
	time.Sleep(50 * time.Millisecond)
	c.sleep.set(true) // and not a packet more
	if quiet(t) {
		t.Error("a sleeping session kept a connection nobody used")
	}

	for i := range 2 { // a message arrives, twice
		c.ask(t, fmt.Sprintf("push%d.example.com", i))
		flow = c.open(t, echoTarget)
		c.echo(t, flow, sleepHello)
		if i == 0 {
			_ = flow.Close()
		}
	}
	time.Sleep(3 * c.sleep.linger)
	c.echo(t, flow, "a connection in use outlives the sweep")
	time.Sleep(3 * c.sleep.linger)
	c.echo(t, flow, "and the next one")
	time.Sleep(3 * c.sleep.linger)
	_ = flow.Close() // nothing else tells that it ended
	if quiet(t) {
		t.Error("what a message opened stayed open")
	}

	c.sleep.set(false)
	c.ask(t, "awake.example.com")
	flow = c.open(t, echoTarget)
	c.echo(t, flow, sleepHello)
	_ = flow.Close()
	if !quiet(t) {
		t.Error("awake, the next request no longer finds the connection open") // and this test would prove nothing
	}
}

func (n *sleepNode) serveTrojan(t *testing.T) (port int) {
	t.Helper()
	side := startTransport(t, transportVariant{protocol: "trojan", tls: true})
	side.certificate, side.service.other = n.certificate, n.service.other
	accept := side.accept(transportVariant{protocol: "trojan", tls: true})
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { ln.Close() })
	go func() {
		for {
			conn, err := ln.Accept()
			if err != nil {
				return
			}
			n.open.Add(1)
			go func() { defer n.open.Add(-1); accept(conn) }()
		}
	}()
	return ln.Addr().(*net.TCPAddr).Port
}

// A node over TCP keeps nothing of its own, but the resolver's connection through it stayed for good.
func TestSleepingSingBoxClosesTheResolversConnection(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	n := newSleepNode(t)
	c := openSleeping(t, n.document(t, "trojan", n.serveTrojan(t)), nil)
	testSleepingNode(t, c, func(*testing.T) bool {
		time.Sleep(4 * c.sleep.linger)
		return n.open.Load() != 0
	})
}

// testedOutbound is a node that answers the group's test, and counts it.
type testedOutbound struct {
	outbound.Adapter
	tests *atomic.Int32
}

func (o *testedOutbound) DialContext(_ context.Context, _ string, to M.Socksaddr) (net.Conn, error) {
	client, server := net.Pipe()
	if to.Fqdn != "test.example.test" {
		go func() { _, _ = io.Copy(server, server); _ = server.Close() }()
		return client, nil
	}
	go func() {
		_ = (&http.Server{Handler: http.HandlerFunc(func(w http.ResponseWriter, _ *http.Request) {
			o.tests.Add(1)
			w.WriteHeader(http.StatusNoContent)
		})}).Serve(&oneConnection{conn: &watchedConn{Conn: server, gone: make(chan struct{})}})
	}()
	return client, nil
}

func (o *testedOutbound) ListenPacket(context.Context, M.Socksaddr) (net.PacketConn, error) {
	return nil, os.ErrInvalid
}

func openTested(t *testing.T, interval string) (*sleepingCore, *atomic.Int32) {
	tests := new(atomic.Int32)
	document := fmt.Sprintf(`{"log":{"disabled":true},"outbounds":[
		{"type":"urltest","tag":"group","outbounds":["one","two"],"url":"http://test.example.test/","interval":%q},
		{"type":"tested","tag":"one"},{"type":"tested","tag":"two"},{"type":"direct","tag":"direct"}],
		"route":{"rules":[{"ip_cidr":["127.0.0.0/8"],"outbound":"direct"}],"final":"group"}}`, interval)
	c := openSleeping(t, document, func(registry *outbound.Registry) {
		outbound.Register[option.StubOptions](registry, "tested", func(_ context.Context, _ adapter.Router, _ log.ContextLogger, tag string, _ option.StubOptions) (adapter.Outbound, error) {
			return &testedOutbound{outbound.NewAdapter("tested", tag, []string{N.NetworkTCP}, nil), tests}, nil
		})
	})
	waitMini(t, "the first round", func() bool { return tests.Load() == 2 })
	return c, tests
}

// A group of nodes tested all of them every few minutes while the phone was locked, for half an hour after each message.
func TestSleepingGroupsDoNotTest(t *testing.T) {
	c, tests := openTested(t, "150ms")
	flow := c.open(t, echoTarget)
	c.echo(t, flow, "awake")
	waitMini(t, "tests while awake", func() bool { return tests.Load() >= 8 })
	c.sleep.set(true)
	time.Sleep(100 * time.Millisecond) // a round that had begun
	before := tests.Load()
	c.echo(t, flow, "a message")
	c.echo(t, c.open(t, echoTarget), "another")
	time.Sleep(time.Second)
	if n := tests.Load() - before; n != 0 {
		t.Errorf("%d tests while asleep", n)
	}
	c.sleep.set(false)
	waitMini(t, "tests after waking", func() bool { return tests.Load() >= before+4 })
}

// Awake again, a group's results may be hours old or of another network. They are renewed once a node is used, not before.
func TestGroupsTestOnceAfterSleep(t *testing.T) {
	direct, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer direct.Close()
	c, tests := openTested(t, "20m")
	want := func(what string, rounds int32) {
		t.Helper()
		before := tests.Load()
		_ = c.open(t, direct.Addr().String()).Close()
		time.Sleep(100 * time.Millisecond)
		if n := tests.Load() - before; n != 0 {
			t.Errorf("%s: %d tests for a direct connection", what, n)
		}
		for range 3 {
			c.echo(t, c.open(t, echoTarget), "hello")
		}
		time.Sleep(200 * time.Millisecond)
		if n := tests.Load() - before; n != 2*rounds {
			t.Errorf("%s: %d tests, want %d of each node", what, n, rounds)
		}
	}
	want("never asleep", 0)
	c.sleep.networkChanged() // sing-box tests by itself while awake
	c.sleep.set(true)
	c.sleep.set(false)
	want("a short sleep", 0)
	c.sleep.set(true)
	c.sleep.networkChanged()
	c.sleep.set(false)
	want("another network", 1)
	c.sleep.set(true)
	c.sleep.mu.Lock()
	c.sleep.since = c.sleep.since.Add(-20 * time.Minute)
	c.sleep.mu.Unlock()
	c.sleep.set(false)
	want("a long sleep", 1)
	want("and after that", 0)
}

// sleepyPump notes when the controller lets its session sleep.
type sleepyPump struct {
	pumpInstance
	log []bool
}

func (p *sleepyPump) setAsleep(asleep bool) {
	if len(p.log) == 0 || p.log[len(p.log)-1] != asleep {
		p.log = append(p.log, asleep)
	}
}

type sleepyBackend struct{ p *sleepyPump }

func (sleepyBackend) IsLinked() bool                        { return true }
func (b sleepyBackend) Start(StartParams) (Instance, error) { return b.p, nil }

// The session sleeps in the sleep profile and in no other, however it came there.
func TestSessionSleepsWithItsProfile(t *testing.T) {
	restorePowerAfter(t)
	synctest.Test(t, func(t *testing.T) {
		p := &sleepyPump{}
		used := 0
		p.wake.onUse(func(time.Time) { used++ })
		c := NewController(sleepyBackend{p})
		start := func() {
			if r := c.Start(StartParams{TunFd: 7, ConfigJSON: validTestConfig}); !r.OK {
				t.Fatal(r.ErrorMessage)
			}
		}
		start()
		p.move(1400)
		c.UpdatePowerMode(PowerModePowerSave)
		c.UpdatePowerMode(PowerModeScreenOffActive)
		time.Sleep(time.Hour) // the quiet check puts it to sleep
		synctest.Wait()
		if used != 0 || !slices.Equal(p.log, []bool{false, true}) {
			t.Fatal(used, p.log)
		}
		p.move(1400)
		if used != 1 {
			t.Fatal("a packet of a sleeping session went unnoticed")
		}
		p.move(trafficWakeBytes) // a transfer lifts the profile
		synctest.Wait()
		time.Sleep(time.Hour)
		c.UpdatePowerMode(PowerModeNormal)
		c.UpdatePowerMode(PowerModeScreenOff)
		if !slices.Equal(p.log, []bool{false, true, false, true, false, true}) {
			t.Fatal(p.log)
		}
		c.Stop()
		p.log = nil
		start() // while the phone is still locked
		if got := c.Status().PowerMode; !slices.Equal(p.log, []bool{got == PowerModeScreenOff}) {
			t.Fatal(got, p.log)
		}
		c.Stop()
	})
}

// Traffic while locked is no suspension: the lookups go on sharing one connection to the resolver.
func TestTrafficWhileLockedIsNoSuspension(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	n := newSleepNode(t)
	var connections atomic.Int32
	resolver := n.service.other
	n.service.other = func(c net.Conn, to M.Socksaddr) {
		connections.Add(1)
		resolver(c, to)
	}
	c := openSleeping(t, n.document(t, "trojan", n.serveTrojan(t)), nil)
	c.sleep.linger = time.Minute
	c.sleep.set(true)
	for i := range 3 { // sing-box shares a connection only once the resolver has shown that it allows it
		c.ask(t, fmt.Sprintf("first%d.example.com", i))
		time.Sleep(100 * time.Millisecond)
	}
	before := connections.Load()
	for i := range 8 {
		c.ask(t, fmt.Sprintf("name%d.example.com", i))
	}
	if opened := connections.Load() - before; opened != 0 {
		t.Errorf("%d connections for 8 lookups, want the one that was open", opened)
	}
}
