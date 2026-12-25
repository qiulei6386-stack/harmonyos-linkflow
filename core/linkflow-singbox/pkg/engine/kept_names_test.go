//go:build singbox

package engine

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"net"
	"net/netip"
	"os"
	"syscall"
	"testing"
	"time"

	mdns "github.com/miekg/dns"
	"github.com/sagernet/gvisor/pkg/tcpip/header"

	"linkflow.local/mini-box/sniff/snifftest"
)

// Recovery restarts a core in the VPN process, and every application connects again to addresses it still has. Requests
// that show no name went by their address then: directly, or through the main node instead of the one chosen.
func TestRestartedSingBoxKnowsTheNames(t *testing.T) {
	noName := snifftest.Record(snifftest.Hello("", false, 0))
	front := snifftest.Record(snifftest.Hello("front.example.test", true, 0))
	foreign := netip.MustParseAddr("192.0.2.99")
	const chosen, automatic = "only the chosen services, with another exit", "smart routing with another exit"
	for _, c := range []struct{ document, other, foreign string }{{chosen, automatic, "direct"}, {automatic, chosen, "proxy"}} {
		names := new(keptNames)
		first := openRecordedAfter(t, c.document, -1, names)
		first.resolve(t, "chatgpt.com", mdns.TypeHTTPS, echConfig("front.example.test"))
		first.resolve(t, "chatgpt.com", mdns.TypeA, "300 IN A "+foreign.String(), "300 IN A "+first.cn.String())
		for run, core := range []*recordedCore{first, openRecordedAfter(t, c.document, -1, names), openRecordedAfter(t, c.document, -1, names)} {
			for _, a := range []netip.Addr{foreign, first.cn} {
				for what, hello := range map[string][]byte{"no name": noName, "the front's name": front} {
					if via := core.open(t, a, hello); via != "proxy_node_1" {
						t.Errorf("%s, restart %d: %s to %s left through %s", c.document, run, what, a, via)
					}
				}
			}
		}
		// Another document has other rules and nodes, and starts with nothing. So does the first one after it.
		for _, document := range []string{c.other, c.document} {
			if via := openRecordedAfter(t, document, -1, names).open(t, first.cn, noName); via != "direct" {
				t.Errorf("%s: %s knew the address: %s", c.document, document, via)
			}
		}
		if via := openRecordedAfter(t, c.document, -1, names).open(t, foreign, noName); via != c.foreign {
			t.Errorf("%s: left through %s with nothing known", c.document, via)
		}
	}
}

func TestRestartedMiniBoxKnowsTheNames(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	node := newSleepNode(t) // for the certificate of its resolver
	roots := x509.NewCertPool()
	root, err := x509.ParseCertificate(node.resolver.Certificate[0])
	if err != nil {
		t.Fatal(err)
	}
	roots.AddCert(root)
	// On the domestic list, so that a request nobody knows leaves directly.
	service, quic := netip.MustParseAddrPort("114.114.114.114:443"), netip.MustParseAddrPort("114.114.114.115:443")
	names := new(keptNames)
	short := append([]byte{0x41}, make([]byte, 40)...)
	for run, c := range []struct{ document, via string }{{"one", "proxy"}, {"one", "proxy"}, {"one", "proxy"}, {"global", "proxy"}, {"one", "direct"}, {"two", "direct"}, {"one", "direct"}} {
		pair, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
		if err != nil {
			t.Fatal(err)
		}
		if err = syscall.SetNonblock(pair[1], true); err != nil {
			t.Fatal(err)
		}
		peer := os.NewFile(uintptr(pair[1]), "synthetic-tun")
		dials := make(chan miniDial, 16)
		fake := miniFakeOutbounds(dials)
		proxy := fake.Proxy
		fake.Proxy = func(ctx context.Context, network, address string) (net.Conn, error) {
			if address != "8.8.8.8:853" {
				return proxy(ctx, network, address)
			}
			client, server, err := bufferedPipe()
			if err != nil {
				return nil, err
			}
			go func() {
				d := &mdns.Conn{Conn: tls.Server(server, &tls.Config{Certificates: []tls.Certificate{node.resolver}})}
				defer d.Close()
				for {
					q, err := d.ReadMsg()
					if err != nil {
						return
					}
					reply := new(mdns.Msg).SetReply(q)
					if q.Question[0].Qtype == mdns.TypeA {
						reply.Answer = []mdns.RR{&mdns.A{Hdr: mdns.RR_Header{Name: q.Question[0].Name, Rrtype: mdns.TypeA, Class: mdns.ClassINET, Ttl: 1}, A: service.Addr().AsSlice()}}
					}
					if d.WriteMsg(reply) != nil {
						return
					}
				}
			}()
			return client, nil
		}
		spec := routedMiniSpec(t, testPlan())
		if c.document == "global" {
			// No per-name routing in this mode. Its start must still invalidate the preceding document.
			spec = testMiniBackendSpec()
		}
		spec.DNS = netip.MustParseAddrPort("8.8.8.8:853")
		instance, err := startMiniInstance(StartParams{TunFd: pair[0], ConfigJSON: c.document, Names: names}, spec, fake, roots)
		if err != nil {
			t.Fatal(err)
		}
		write := func(packets ...[]byte) {
			t.Helper()
			for _, p := range packets {
				if _, err := peer.Write(p); err != nil {
					t.Fatal(err)
				}
			}
		}
		expect := func(what string, want miniDial) {
			t.Helper()
			select {
			case d := <-dials:
				if d != want {
					t.Errorf("start %d, %s: left %+v, want %+v", run, what, d, want)
				}
			case <-time.After(3 * time.Second):
				t.Fatalf("start %d, %s: nothing was dialed", run, what)
			}
		}
		if run == 0 {
			question, err := new(mdns.Msg).SetQuestion("chatgpt.com.", mdns.TypeA).Pack()
			if err != nil {
				t.Fatal(err)
			}
			write(miniDNSPacket(44000, question))
			_ = peer.SetReadDeadline(time.Now().Add(5 * time.Second))
			for b := make([]byte, 2048); ; {
				n, err := peer.Read(b)
				if err != nil {
					t.Fatal(err)
				}
				if reply := new(mdns.Msg); n > 28 && b[9] == uint8(header.UDPProtocolNumber) && reply.Unpack(b[28:n]) == nil && len(reply.Answer) == 1 {
					break
				}
			}
			for _, p := range snifftest.Flight(snifftest.V1, []byte{8, 7, 6, 5, 4, 3, 2, 1}, snifftest.Hello("www.youtube.com", false, 1800)) {
				write(miniFlowDatagram(quic, 44001, p))
			}
			expect("a QUIC connection that begins", miniDial{"proxy", "udp", quic.String()})
		} else {
			write(miniFlowDatagram(quic, 44001, short))
			expect("the QUIC connection that goes on", miniDial{c.via, "udp", quic.String()})
		}
		write(miniFlowDatagram(service, 44002, short))
		expect("datagrams to a resolved address", miniDial{c.via, "udp", service.String()})
		if err := instance.Stop(); err != nil {
			t.Fatal(err)
		}
		_ = peer.Close()
		_ = syscall.Close(pair[0])
	}
}
