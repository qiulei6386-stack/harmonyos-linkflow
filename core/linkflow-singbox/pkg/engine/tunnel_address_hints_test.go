//go:build singbox

package engine

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"syscall"
	"testing"
	"time"

	mdns "github.com/miekg/dns"
	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/option"
	sjson "github.com/sagernet/sing/common/json"
	M "github.com/sagernet/sing/common/metadata"
	"github.com/sagernet/sing/service"

	minibox "linkflow.local/mini-box"
)

// hintedZone answers as a resolver does for a site behind a large CDN: the record of the service carries addresses too.
func hintedZone(t *testing.T, q *mdns.Msg) *mdns.Msg {
	reply := new(mdns.Msg).SetReply(q)
	record := func(text string) mdns.RR {
		rr, err := mdns.NewRR(q.Question[0].Name + " " + text)
		if err != nil {
			t.Error(err)
		}
		return rr
	}
	switch q.Question[0].Qtype {
	case mdns.TypeA:
		reply.Answer = []mdns.RR{record("300 IN A 198.51.100.8")}
	case mdns.TypeAAAA:
		reply.Answer = []mdns.RR{record("300 IN AAAA 2001:db8::8")}
	case mdns.TypeHTTPS, mdns.TypeSVCB:
		text := strings.Replace(echConfig("front.example.test"), "alpn=h2", "alpn=h3,h2 ipv4hint=198.51.100.8 ipv6hint=2001:db8::8,2001:db8::9", 1)
		if q.Question[0].Qtype == mdns.TypeSVCB {
			text = strings.Replace(text, " HTTPS ", " SVCB ", 1)
		}
		reply.Answer = []mdns.RR{record(text)}
		reply.Extra = []mdns.RR{record("300 IN A 198.51.100.8"), record("300 IN AAAA 2001:db8::8")}
	}
	return reply
}

func serveHintedDatagrams(t *testing.T, read func([]byte) (int, func([]byte), error)) {
	b := make([]byte, 4096)
	for {
		n, answer, err := read(b)
		if err != nil {
			return
		}
		q := new(mdns.Msg)
		if q.Unpack(b[:n]) != nil {
			continue
		}
		if raw, err := hintedZone(t, q).Pack(); err == nil {
			answer(raw)
		}
	}
}

// bufferedPipe is a connection as the system has them. net.Pipe holds nothing: a TLS server that sends what a later
// connection takes up again (tickets) along with its handshake, as they do, would wait there for a client that is waiting too.
func bufferedPipe() (client, server net.Conn, err error) {
	door, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		return nil, nil, err
	}
	defer door.Close()
	if client, err = net.Dial("tcp", door.Addr().String()); err != nil {
		return nil, nil, err
	}
	if server, err = door.Accept(); err != nil {
		_ = client.Close()
		return nil, nil, err
	}
	return client, server, nil
}

func serveHintedStream(t *testing.T, c net.Conn, certificate tls.Certificate) {
	d := &mdns.Conn{Conn: tls.Server(c, &tls.Config{Certificates: []tls.Certificate{certificate}})}
	defer d.Close()
	for {
		q, err := d.ReadMsg()
		if err != nil || d.WriteMsg(hintedZone(t, q)) != nil {
			return
		}
	}
}

// startHinted opens a core on a stand-in for the TUN. Both of its resolvers, the one behind the node and the direct
// one, answer from hintedZone.
func startHinted(t *testing.T, core string, ipv6 bool, tun int) {
	n := newSleepNode(t)
	if core == "mini-box" {
		dial := func(_ context.Context, network, address string) (net.Conn, error) {
			if network != "udp" {
				client, server, err := bufferedPipe()
				if err == nil {
					go serveHintedStream(t, server, n.resolver)
				}
				return client, err
			}
			client, server := net.Pipe()
			go serveHintedDatagrams(t, func(b []byte) (int, func([]byte), error) {
				size, err := server.Read(b)
				return size, func(raw []byte) { _, _ = server.Write(raw) }, err
			})
			return client, nil
		}
		spec := routedMiniSpec(t, testPlan())
		spec.IPv6, spec.DNS = ipv6, netip.MustParseAddrPort("8.8.8.8:853")
		roots := x509.NewCertPool()
		if root, err := x509.ParseCertificate(n.resolver.Certificate[0]); err != nil {
			t.Fatal(err)
		} else {
			roots.AddCert(root)
		}
		instance, err := startMiniInstance(StartParams{TunFd: tun}, spec, minibox.Outbounds{Proxy: dial, Direct: dial}, roots)
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { _ = instance.Stop() })
		return
	}

	n.service.other = func(c net.Conn, to M.Socksaddr) {
		if to.String() == "8.8.8.8:853" {
			serveHintedStream(t, c, n.resolver)
		}
	}
	direct, err := net.ListenPacket("udp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = direct.Close() })
	go serveHintedDatagrams(t, func(b []byte) (int, func([]byte), error) {
		size, from, err := direct.ReadFrom(b)
		return size, func(raw []byte) { _, _ = direct.WriteTo(raw, from) }, err
	})
	name := map[bool]string{false: "trojan", true: "IPv6"}[ipv6]
	var document map[string]any
	if err := json.Unmarshal([]byte(n.documentOf(t, name, "trojan", n.serveTrojan(t), nil)), &document); err != nil {
		t.Fatal(err)
	}
	for _, s := range document["dns"].(map[string]any)["servers"].([]any) {
		if s := s.(map[string]any); s["tag"] == "dns-direct" {
			s["server"], s["server_port"] = "127.0.0.1", direct.LocalAddr().(*net.UDPAddr).Port
		}
	}
	instance, err := (&singBoxBackend{}).Start(StartParams{TunFd: tun, ConfigJSON: string(mustJSON(t, document)), WorkDir: t.TempDir(), CacheDir: t.TempDir(), InitialBearer: "WIFI", InitialIface: "lo"})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = instance.Stop() })
}

// A tunnel that carries IPv4 only answers no question for an IPv6 address, so that applications do not go around it. The
// record of a service (HTTPS, SVCB) names such addresses as well, and it was handed on with them. The rest of it stays:
// the application needs the protocols, the IPv4 addresses and the key for the encrypted name.
func TestTunnelNamesNoAddressItDoesNotCarry(t *testing.T) {
	for _, core := range []string{"sing-box", "mini-box"} {
		for _, ipv6 := range []bool{false, true} {
			t.Run(core+map[bool]string{false: " IPv4 only", true: " with IPv6"}[ipv6], func(t *testing.T) {
				miniTestProtector(t, func(int) int32 { return 0 })
				pair, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
				if err != nil {
					t.Fatal(err)
				}
				t.Cleanup(func() { _ = syscall.Close(pair[0]) })
				if err = syscall.SetNonblock(pair[1], true); err != nil {
					t.Fatal(err)
				}
				peer := os.NewFile(uintptr(pair[1]), "synthetic-tun")
				t.Cleanup(func() { _ = peer.Close() })
				startHinted(t, core, ipv6, pair[0])

				port := uint16(41000)
				ask := func(name string, kind uint16) *mdns.Msg {
					t.Helper()
					port++
					q := new(mdns.Msg).SetQuestion(name, kind)
					raw, err := q.Pack()
					if err != nil {
						t.Fatal(err)
					}
					if _, err = peer.Write(miniDNSPacket(port, raw)); err != nil {
						t.Fatal(err)
					}
					_ = peer.SetReadDeadline(time.Now().Add(5 * time.Second))
					b := make([]byte, 2048)
					for {
						n, err := peer.Read(b)
						if err != nil {
							t.Fatalf("%s %s: %v", name, mdns.TypeToString[kind], err)
						}
						reply := new(mdns.Msg)
						if n > 28 && b[0] == 0x45 && b[9] == 17 && reply.Unpack(b[28:n]) == nil && reply.Id == q.Id {
							return reply
						}
					}
				}
				for _, name := range []string{"chatgpt.com.", map[string]string{"sing-box": "site.lan.", "mini-box": "www.bilibili.com."}[core]} {
					for _, kind := range []uint16{mdns.TypeHTTPS, mdns.TypeSVCB, mdns.TypeHTTPS, mdns.TypeAAAA, mdns.TypeA} { // one twice: the second answer is a remembered one
						what := name + " " + mdns.TypeToString[kind]
						reply := ask(name, kind)
						want := hintedZone(t, new(mdns.Msg).SetQuestion(name, kind))
						if !ipv6 {
							want.Answer, want.Extra = withoutIPv6(want.Answer), withoutIPv6(want.Extra)
						}
						if reply.Rcode != mdns.RcodeSuccess || !sameRecords(reply.Answer, want.Answer) {
							t.Errorf("%s: answered %v, want %v", what, reply.Answer, want.Answer)
						}
						if !ipv6 && len(withoutIPv6(reply.Extra)) != len(reply.Extra) {
							t.Errorf("%s: also told %v", what, reply.Extra)
						}
					}
				}
			})
		}
	}
}

// The same for a question asked within sing-box, and for a resolver over UDP behind the node. What sing-box asks for
// itself keeps its IPv6 addresses: a node may have no other.
func TestIPv4TunnelStillFindsNodesOverIPv6(t *testing.T) {
	c := openRecorded(t, "smart routing with another exit")
	const name = "chatgpt.com."
	want := hintedZone(t, new(mdns.Msg).SetQuestion(name, mdns.TypeHTTPS)).Answer
	c.rec.mu.Lock()
	c.rec.answers[name+" HTTPS"] = []string{strings.SplitN(want[0].String(), "\t", 2)[1]}
	c.rec.answers["node.example.test. AAAA"] = []string{"300 IN AAAA 2001:db8::7"}
	c.rec.mu.Unlock()
	ctx := adapter.WithContext(context.Background(), &adapter.InboundContext{Inbound: "tun-in", InboundType: "tun"})
	reply, err := c.dns.Exchange(ctx, new(mdns.Msg).SetQuestion(name, mdns.TypeHTTPS), adapter.DNSQueryOptions{})
	if err != nil || !sameRecords(reply.Answer, withoutIPv6(want)) {
		t.Errorf("answered %v, %v", reply, err)
	}
	node, ok := c.transports.Transport(nodeResolver)
	if !ok {
		t.Fatal("no resolver for nodes")
	}
	reply, err = node.Exchange(context.Background(), new(mdns.Msg).SetQuestion("node.example.test.", mdns.TypeAAAA))
	if err != nil || len(reply.Answer) != 1 {
		t.Errorf("the node was not found: %v, %v", reply, err)
	}
}

// Every resolver the App writes, whatever it speaks, follows the tunnel of its document.
func TestEveryResolverFollowsItsTunnel(t *testing.T) {
	raw, err := os.ReadFile(filepath.Join("testdata", "app_documents.json"))
	if err != nil {
		t.Fatal(err)
	}
	var documents []struct {
		Name     string
		Document json.RawMessage
	}
	if err := json.Unmarshal(raw, &documents); err != nil {
		t.Fatal(err)
	}
	seen := map[string]int{}
	for _, d := range documents {
		if !strings.HasPrefix(d.Name, "remote DNS over") && d.Name != "IPv6" {
			continue
		}
		ctx := service.ContextWithDefaultRegistry(context.Background())
		platform := newOhosPlatformAdapter(-1, "", "", nil)
		ctx = service.ContextWith[adapter.PlatformInterface](singBoxContext(ctx), platform)
		options, err := sjson.UnmarshalExtendedContext[option.Options](ctx, d.Document)
		if err != nil {
			t.Fatal(err)
		}
		platform.follow(options, StartParams{})
		instance, err := box.New(box.Options{Options: options, Context: ctx})
		if err != nil {
			t.Fatal(d.Name, err)
		}
		for _, r := range service.FromContext[adapter.DNSTransportManager](ctx).Transports() {
			follows, ok := r.(tunnelResolver)
			if hides := ok && follows.ipv4Only; hides != (d.Name != "IPv6") {
				t.Errorf("%s: %s over %s hides IPv6 addresses: %v", d.Name, r.Tag(), r.Type(), hides)
			}
			seen[r.Type()]++
		}
		_ = instance.Close()
	}
	if seen["udp"] == 0 || seen["tls"] == 0 || seen["https"] == 0 {
		t.Errorf("not every kind was looked at: %v", seen)
	}
}

// withoutIPv6 is what may be told of records in a tunnel that carries IPv4 only, by their text.
func withoutIPv6(records []mdns.RR) (kept []mdns.RR) {
	for _, rr := range records {
		if rr.Header().Rrtype == mdns.TypeAAAA {
			continue
		}
		fields := strings.Fields(rr.String())
		text := fields[:0]
		for _, f := range fields {
			if !strings.HasPrefix(f, "ipv6hint=") {
				text = append(text, f)
			}
		}
		if rr, err := mdns.NewRR(strings.Join(text, " ")); err == nil {
			kept = append(kept, rr)
		}
	}
	return kept
}

func sameRecords(a, b []mdns.RR) bool {
	if len(a) != len(b) {
		return false
	}
	for i := range a {
		if !mdns.IsDuplicate(a[i], b[i]) {
			return false
		}
	}
	return true
}
