//go:build singbox

package engine

import (
	"context"
	"encoding/base64"
	"encoding/binary"
	"encoding/json"
	"io"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"sync"
	"testing"
	"time"

	"linkflow.local/mini-box/sniff/snifftest"

	mdns "github.com/miekg/dns"
	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/adapter/outbound"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	sjson "github.com/sagernet/sing/common/json"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	"github.com/sagernet/sing/service"
)

// exitRecorder stands in for every node, for the direct exit and for every resolver of a document: it notes what is
// dialed through which exit and answers DNS from a table. Nothing leaves memory.
type exitRecorder struct {
	mu      sync.Mutex
	dials   []routedDial
	answers map[string][]string
	sent    []byte // through every exit, DNS apart

	resolvers map[string]func(net.Conn) // by address, instead of the table
}

type recordingOutbound struct {
	outbound.Adapter
	rec *exitRecorder
}

func (o *recordingOutbound) DialContext(_ context.Context, network string, to M.Socksaddr) (net.Conn, error) {
	client, server := net.Pipe()
	if to.Port == 53 {
		serve := o.rec.serveDNS
		if r := o.rec.resolvers[to.String()]; r != nil {
			serve = r
		}
		go serve(server)
		return client, nil
	}
	o.rec.mu.Lock()
	o.rec.dials = append(o.rec.dials, routedDial{o.Tag(), N.NetworkName(network), to.String()})
	o.rec.mu.Unlock()
	go func() {
		_, _ = io.Copy(o.rec, server)
		_ = server.Close()
	}()
	return client, nil
}

func (r *exitRecorder) Write(b []byte) (int, error) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.sent = append(r.sent, b...)
	return len(b), nil
}

func (o *recordingOutbound) ListenPacket(_ context.Context, to M.Socksaddr) (net.PacketConn, error) {
	o.rec.mu.Lock()
	o.rec.dials = append(o.rec.dials, routedDial{o.Tag(), N.NetworkUDP, to.String()})
	o.rec.mu.Unlock()
	return nil, os.ErrInvalid
}

func (r *exitRecorder) serveDNS(conn net.Conn) {
	defer conn.Close()
	buf := make([]byte, 4096)
	for {
		n, err := conn.Read(buf)
		if err != nil {
			return
		}
		var q mdns.Msg
		if q.Unpack(buf[:n]) != nil {
			return
		}
		reply := new(mdns.Msg).SetReply(&q)
		r.mu.Lock()
		for _, text := range r.answers[q.Question[0].Name+" "+mdns.TypeToString[q.Question[0].Qtype]] {
			if rr, err := mdns.NewRR(q.Question[0].Name + " " + text); err == nil {
				reply.Answer = append(reply.Answer, rr)
			}
		}
		r.mu.Unlock()
		raw, err := reply.Pack()
		if err != nil {
			return
		}
		if _, err = conn.Write(raw); err != nil {
			return
		}
	}
}

// recordedCore is the App's own document in sing-box, with its rules untouched: only the exits and the resolvers'
// protocol are stand-ins.
type recordedCore struct {
	rec    *exitRecorder
	router adapter.Router
	dns    adapter.DNSRouter
	cn     netip.Addr // an address on the domestic list

	transports adapter.DNSTransportManager
}

func openRecorded(t *testing.T, name string) *recordedCore { return openRecordedOn(t, name, -1) }

// openRecordedOn takes requests from tun too, if it is a descriptor.
func openRecordedOn(t *testing.T, name string, tun int) *recordedCore {
	t.Helper()
	return openRecordedAfter(t, name, tun, nil)
}

// openRecordedAfter takes the place of the core that had names.
func openRecordedAfter(t *testing.T, name string, tun int, names *keptNames) *recordedCore {
	t.Helper()
	return openRecordedWith(t, name, tun, names, nil)
}

// openRecordedWith has edit change the document first, if it is not nil.
func openRecordedWith(t *testing.T, name string, tun int, names *keptNames, edit func(document map[string]any)) *recordedCore {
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
	var document map[string]any
	for _, d := range documents {
		if d.Name == name {
			document = d.Document
		}
	}
	if document == nil {
		t.Fatalf("no document %q", name)
	}
	if edit != nil {
		edit(document)
	}
	c := &recordedCore{rec: &exitRecorder{answers: map[string][]string{}}}
	for _, o := range document["outbounds"].([]any) {
		o := o.(map[string]any)
		tag := o["tag"]
		clear(o)
		o["type"], o["tag"] = "recorder", tag
	}
	for _, s := range document["dns"].(map[string]any)["servers"].([]any) {
		s := s.(map[string]any)
		s["type"] = "udp"
		if s["detour"] == nil {
			s["detour"] = "direct"
		}
		delete(s, "domain_resolver")
	}
	sets, _ := document["route"].(map[string]any)["rule_set"].([]any)
	for _, s := range sets {
		if s := s.(map[string]any); s["tag"] == "lf-cn-ip" {
			rule := s["rules"].([]any)[0].(map[string]any)
			for _, cidr := range rule["ip_cidr"].([]any) {
				if p := netip.MustParsePrefix(cidr.(string)); p.Addr().Is4() {
					c.cn = p.Addr().Next()
					break
				}
			}
		}
	}
	if name != "trojan" && !c.cn.IsValid() {
		t.Fatal("the document has no domestic addresses")
	}
	ctx := service.ContextWithDefaultRegistry(context.Background())
	platform := newOhosPlatformAdapter(tun, "", "", nil)
	ctx = service.ContextWith[adapter.PlatformInterface](singBoxContext(ctx), platform)
	registry := service.FromContext[adapter.OutboundRegistry](ctx).(*outbound.Registry)
	outbound.Register[option.StubOptions](registry, "recorder", func(_ context.Context, _ adapter.Router, _ log.ContextLogger, tag string, _ option.StubOptions) (adapter.Outbound, error) {
		return &recordingOutbound{outbound.NewAdapter("recorder", tag, []string{N.NetworkTCP, N.NetworkUDP}, nil), c.rec}, nil
	})
	text, err := json.Marshal(document)
	if err != nil {
		t.Fatal(err)
	}
	options, err := sjson.UnmarshalExtendedContext[option.Options](ctx, text)
	if err != nil {
		t.Fatal(err)
	}
	platform.follow(options, StartParams{ConfigJSON: string(text), Names: names})
	if tun < 0 {
		options.Inbounds = nil
	}
	instance, err := box.New(box.Options{Options: options, Context: ctx})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = instance.Close() })
	if err := instance.Start(); err != nil {
		t.Fatal(err)
	}
	// Requests come to the router as from the tunnel's inbound.
	c.router, c.dns = withNames(ctx, service.FromContext[adapter.Router](ctx)), service.FromContext[adapter.DNSRouter](ctx)
	c.transports = service.FromContext[adapter.DNSTransportManager](ctx)
	return c
}

// resolve asks as an application on the tunnel does.
func (c *recordedCore) resolve(t *testing.T, name string, kind uint16, answers ...string) {
	t.Helper()
	c.rec.mu.Lock()
	c.rec.answers[mdns.Fqdn(name)+" "+mdns.TypeToString[kind]] = answers
	c.rec.mu.Unlock()
	ctx, cancel := context.WithTimeout(adapter.WithContext(context.Background(), &adapter.InboundContext{Inbound: "tun-in", InboundType: "tun"}), 5*time.Second)
	defer cancel()
	reply, err := c.dns.Exchange(ctx, new(mdns.Msg).SetQuestion(mdns.Fqdn(name), kind), adapter.DNSQueryOptions{})
	if err != nil {
		t.Fatal(err)
	}
	if len(reply.Answer) != len(answers) {
		t.Fatalf("%s: %v", name, reply)
	}
	for i, text := range answers {
		if want, err := mdns.NewRR(mdns.Fqdn(name) + " " + text); err != nil || !mdns.IsDuplicate(want, reply.Answer[i]) {
			t.Fatalf("%s: got %v, want %v (%v)", name, reply.Answer[i], want, err) // an answer remembered from before
		}
	}
}

// open sends first over a new connection to address and tells which exit it left through.
func (c *recordedCore) open(t *testing.T, address netip.Addr, first []byte) string {
	t.Helper()
	c.rec.mu.Lock()
	before := len(c.rec.dials)
	c.rec.mu.Unlock()
	client, server := net.Pipe()
	defer client.Close()
	to := netip.AddrPortFrom(address, 443)
	go c.router.RouteConnectionEx(context.Background(), server, adapter.InboundContext{
		Inbound: "tun-in", InboundType: "tun", Network: N.NetworkTCP,
		Source: M.ParseSocksaddr("10.88.0.2:40000"), Destination: M.SocksaddrFromNetIP(to),
	}, func(error) { _ = server.Close() })
	_ = client.SetWriteDeadline(time.Now().Add(5 * time.Second))
	_, _ = client.Write(first)
	for end := time.Now().Add(5 * time.Second); time.Now().Before(end); time.Sleep(time.Millisecond) {
		c.rec.mu.Lock()
		dials := c.rec.dials[before:]
		c.rec.mu.Unlock()
		if len(dials) > 0 {
			if dials[0].address != to.String() {
				t.Errorf("dialed %s, the application asked for %s", dials[0].address, to)
			}
			return dials[0].via
		}
	}
	return "nothing"
}

// echConfig is an HTTPS record that offers Encrypted ClientHello behind the public name.
func echConfig(public string) string {
	body := []byte{7, 0, 0x20, 0, 32}
	body = append(body, make([]byte, 32)...)
	body = append(body, 0, 4, 0, 1, 0, 1, 0, byte(len(public)))
	body = append(append(body, public...), 0, 0)
	config := append(binary.BigEndian.AppendUint16([]byte{0xfe, 0x0d}, uint16(len(body))), body...)
	list := append(binary.BigEndian.AppendUint16(nil, uint16(len(config))), config...)
	return "300 IN HTTPS 1 . alpn=h2 ech=" + base64.StdEncoding.EncodeToString(list)
}

// A request that carries no name used to be judged by its address alone: a chosen service left directly from an address
// on the domestic list, or from any address when only chosen services use the VPN, and never through the node chosen
// for it. The name this core just resolved to the address is known, and decides.
func TestSingBoxNamelessFlowFollowsItsDNSName(t *testing.T) {
	foreign := netip.MustParseAddr("192.0.2.99")
	noName := []byte{0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15}
	hello := func(name string, ech bool) []byte { return snifftest.Record(snifftest.Hello(name, ech, 0)) }
	for document, unknown := range map[string]string{
		"smart routing with another exit":             "proxy",
		"only the chosen services, with another exit": "direct",
	} {
		t.Run(document, func(t *testing.T) {
			c := openRecorded(t, document)
			a := func(ip netip.Addr) string { return "300 IN A " + ip.String() }
			expect := func(what, want, got string) {
				t.Helper()
				if got != want {
					t.Errorf("%s: left through %s, want %s", what, got, want)
				}
			}
			expect("an address nobody asked for", unknown, c.open(t, foreign, noName))
			expect("a domestic address nobody asked for", "direct", c.open(t, c.cn, noName))

			for where, ip := range map[string]netip.Addr{"a foreign address": foreign, "a domestic address": c.cn} {
				host := map[bool]string{true: "a.", false: "b."}[ip == foreign]
				c.resolve(t, host+"youtube.com", mdns.TypeA, a(ip))
				expect("a service without a name on "+where, "proxy", c.open(t, ip, noName))
				c.resolve(t, host+"chatgpt.com", mdns.TypeA, a(ip))
				expect("a service with its own node on "+where, "proxy_node_1", c.open(t, ip, noName))
				expect("another service's name on the same address", "proxy", c.open(t, ip, hello("www.youtube.com", false)))
				expect("a direct site's name on the same address", "direct", c.open(t, ip, hello("a.direct.example.test", false)))
				// Two sites on one address and no name: nobody can tell, and the one asked for last decides.
				c.resolve(t, host+"direct.example.test", mdns.TypeA, a(ip))
				expect("a direct site asked for last", "direct", c.open(t, ip, noName))
			}

			// Encrypted ClientHello shows the name of the front, not of the site.
			c.resolve(t, "chatgpt.com", mdns.TypeHTTPS, echConfig("front.example.test"))
			c.resolve(t, "chatgpt.com", mdns.TypeA, a(c.cn))
			expect("a service behind an encrypted name", "proxy_node_1", c.open(t, c.cn, hello("front.example.test", true)))

			c.resolve(t, "only.direct.example.test", mdns.TypeA, a(netip.MustParseAddr("192.0.2.77")))
			expect("a direct site without a name", "direct", c.open(t, netip.MustParseAddr("192.0.2.77"), noName))
		})
	}
}
