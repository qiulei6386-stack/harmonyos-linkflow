//go:build singbox

package engine

import (
	"context"
	"errors"
	"io"
	"net"
	"net/netip"
	"os"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/checksum"
	"github.com/sagernet/gvisor/pkg/tcpip/header"

	minibox "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
)

// A routed instance is built through startMiniInstance with synthetic outbounds that record every dial:
// the TUN flows below are real TCP handshakes through the instance's own stack, and the record of what
// was dialed is the acceptance evidence. No socket leaves the process.

// routedMiniSpec is the backend's test spec with the plan of mini_routing_test.go and a direct resolver.
func routedMiniSpec(t *testing.T, plan map[string]any) miniSpec {
	t.Helper()
	r, err := parseMiniRouting(mustJSON(t, plan), testRuleFiles(testRuleSets))
	if err != nil {
		t.Fatal(err)
	}
	spec := testMiniBackendSpec()
	spec.LocalDNS = netip.MustParseAddrPort("192.0.2.3:53")
	spec.Routing = &r
	return spec
}

type miniDial struct{ outbound, network, address string }

func miniFakeOutbounds(dials chan<- miniDial) minibox.Outbounds {
	dial := func(outbound string) minibox.DialFunc {
		return func(_ context.Context, network, address string) (net.Conn, error) {
			dials <- miniDial{outbound, network, address}
			local, remote := net.Pipe()
			go func() {
				io.Copy(io.Discard, remote)
				remote.Close()
			}()
			return local, nil
		}
	}
	return minibox.Outbounds{Proxy: dial("proxy"), Direct: dial("direct")}
}

// miniFlowPacket is one client TCP segment from 192.0.2.10 to dst.
func miniFlowPacket(dst netip.AddrPort, srcPort uint16, seq, ack uint32, flags header.TCPFlags, payload []byte) []byte {
	src := tcpip.AddrFrom4([4]byte{192, 0, 2, 10})
	to := tcpip.AddrFrom4(dst.Addr().As4())
	total := 40 + len(payload)
	p := make([]byte, total)
	ip := header.IPv4(p)
	ip.Encode(&header.IPv4Fields{SrcAddr: src, DstAddr: to, Protocol: uint8(header.TCPProtocolNumber), TotalLength: uint16(total), TTL: 64})
	ip.SetChecksum(^ip.CalculateChecksum())
	h := header.TCP(p[20:])
	h.Encode(&header.TCPFields{SrcPort: srcPort, DstPort: dst.Port(), DataOffset: 20, SeqNum: seq, AckNum: ack, Flags: flags, WindowSize: 32768})
	copy(p[40:], payload)
	h.SetChecksum(^checksum.Checksum(p[20:], header.PseudoHeaderChecksum(header.TCPProtocolNumber, src, to, uint16(total-20))))
	return p
}

// awaitMiniSegment reads TUN output until a TCP segment to the client port carries flags.
func awaitMiniSegment(t *testing.T, peer *os.File, port uint16, flags header.TCPFlags) header.TCP {
	t.Helper()
	if err := peer.SetReadDeadline(time.Now().Add(3 * time.Second)); err != nil {
		t.Fatal(err)
	}
	buf := make([]byte, 65535)
	for {
		n, err := peer.Read(buf)
		if err != nil {
			t.Fatalf("waiting for %v to port %d: %v", flags, port, err)
		}
		ihl := int(buf[0]&0x0f) * 4
		if n < ihl+20 || buf[0]>>4 != 4 || buf[9] != uint8(header.TCPProtocolNumber) {
			continue
		}
		h := header.TCP(append([]byte(nil), buf[ihl:n]...))
		if h.DestinationPort() == port && h.Flags().Contains(flags) {
			return h
		}
	}
}

func waitMini(t *testing.T, what string, ok func() bool) {
	t.Helper()
	for until := time.Now().Add(3 * time.Second); !ok(); time.Sleep(time.Millisecond) {
		if time.Now().After(until) {
			t.Fatalf("timed out waiting for %s", what)
		}
	}
}

func TestMiniRoutedConfigFollowsThePlan(t *testing.T) {
	spec := routedMiniSpec(t, testPlan())
	cfg := miniConfig(spec)
	if cfg.Default != policy.Proxy || cfg.DirectDNS != spec.LocalDNS || cfg.ProxyDNS != spec.DNS || !cfg.ProxyDNSTLS ||
		cfg.BlockUnnamedDirectQUIC || len(cfg.Rules) != len(spec.Routing.Rules)+1 { // one of its own (miniOverseasEditions)
		t.Fatalf("overseas config %+v", cfg)
	}
	table, err := policy.Compile(cfg.Rules, cfg.Default)
	if err != nil {
		t.Fatal(err)
	}
	for _, c := range []struct {
		host, ip string
		want     policy.Action
	}{
		{"chatgpt.com", "114.114.114.114", policy.Proxy}, // the request's name wins over a domestic address
		{"www.bilibili.com", "114.114.114.114", policy.Direct},
		{"", "114.114.114.114", policy.Direct},
		{"", "10.1.2.3", policy.Direct},
		{"unknown.example", "203.0.113.9", policy.Proxy},
	} {
		if got := table.Decide(c.host, netip.MustParseAddr(c.ip), "tcp", 443); got != c.want {
			t.Errorf("%q %s -> %s, want %s", c.host, c.ip, got, c.want)
		}
	}

	designated := testPlan()
	designated["policy"], designated["fallback"], designated["block_unnamed_direct_quic"] = "designated_only", "direct", true
	if d := miniConfig(routedMiniSpec(t, designated)); d.Default != policy.Direct || !d.BlockUnnamedDirectQUIC {
		t.Fatalf("designated config %+v", d)
	}
	// Without a plan the global configuration is the one it always was.
	if g := miniConfig(testMiniBackendSpec()); g.Default != policy.Proxy || g.BlockUnnamedDirectQUIC || g.Observe != nil {
		t.Fatalf("global config %+v", g)
	}
	// A plan sends names direct, so it needs the direct resolver; nothing starts without one.
	noResolver := routedMiniSpec(t, testPlan())
	noResolver.LocalDNS = netip.AddrPort{}
	if _, err := startMiniInstance(StartParams{TunFd: -1}, noResolver, minibox.Outbounds{}, nil); !errors.Is(err, minibox.ErrConfig) {
		t.Fatalf("started without a direct resolver: %v", err)
	}
}

func TestMiniRoutedInstanceRoutesTunFlowsByName(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return -1 })
	pair, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer syscall.Close(pair[0])
	if err := syscall.SetNonblock(pair[1], true); err != nil {
		t.Fatal(err)
	}
	peer := os.NewFile(uintptr(pair[1]), "synthetic-tun")
	defer peer.Close()
	dials := make(chan miniDial, 16)
	var fatal atomic.Int32
	inst, err := startMiniInstance(StartParams{TunFd: pair[0], OnTunFatal: func(error) { fatal.Add(1) }},
		routedMiniSpec(t, testPlan()), miniFakeOutbounds(dials), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer inst.Stop()
	m := inst.(*miniInstance)
	if !m.named {
		t.Fatal("a routed spec must get the named stack")
	}
	apply := func(u NetworkUpdate) {
		t.Helper()
		if changed, _, err := m.ApplyNetworkUpdate(u); err != nil || !changed {
			t.Fatalf("network %+v: %v %v", u, changed, err)
		}
	}
	port := uint16(42000)
	open := func(dst, payload string) {
		t.Helper()
		port++
		d := netip.MustParseAddrPort(dst)
		if err := peer.SetDeadline(time.Now().Add(3 * time.Second)); err != nil {
			t.Fatal(err)
		}
		write := func(p []byte) {
			t.Helper()
			if _, err := peer.Write(p); err != nil {
				t.Fatal(err)
			}
		}
		write(miniFlowPacket(d, port, 100, 0, header.TCPFlagSyn, nil))
		ack := awaitMiniSegment(t, peer, port, header.TCPFlagSyn|header.TCPFlagAck).SequenceNumber() + 1
		write(miniFlowPacket(d, port, 101, ack, header.TCPFlagAck, nil))
		if payload != "" {
			write(miniFlowPacket(d, port, 101, ack, header.TCPFlagAck|header.TCPFlagPsh, []byte(payload)))
		}
	}
	expect := func(outbound, address string) {
		t.Helper()
		select {
		case d := <-dials:
			if d != (miniDial{outbound, "tcp", address}) {
				t.Fatalf("dialed %+v, want %s to %s", d, outbound, address)
			}
		case <-time.After(3 * time.Second):
			t.Fatalf("nothing dialed for %s", address)
		}
	}
	request := func(host string) string { return "GET / HTTP/1.1\r\nHost: " + host + "\r\n\r\n" }
	active := func(n int64) func() bool {
		return func() bool { return int64(m.Stats().ConnectionLifecycle.ActiveTotal) == n }
	}

	wifi := NetworkUpdate{Available: true, NetID: 1, Bearer: "WIFI"}
	cell := NetworkUpdate{Available: true, NetID: 2, Bearer: "CELLULAR"}
	apply(wifi)
	// A must-proxy name on a domestic-listed address uses the node, though the address alone goes direct.
	open("114.114.114.114:80", request("chatgpt.com"))
	expect("proxy", "114.114.114.114:80")
	open("114.114.114.114:80", request("www.bilibili.com"))
	expect("direct", "114.114.114.114:80")
	open("203.0.113.9:80", request("unknown.example"))
	expect("proxy", "203.0.113.9:80")
	// A silent stream (the server speaks first) is routed by its address after the sniff wait.
	open("114.114.114.114:5222", "")
	expect("direct", "114.114.114.114:5222")
	waitMini(t, "four tracked flows", active(4))

	// A network switch retires every flow of the old generation, once, and keeps routing by name.
	old := m.stack.Load()
	apply(cell)
	if now := m.stack.Load(); now == nil || now == old || old.Inject(nil) != net.ErrClosed {
		t.Fatal("the old stack was not retired")
	}
	if s := m.Stats().ConnectionLifecycle; s.ActiveTotal != 0 || s.Stream.ClosedNetworkReset != 4 {
		t.Fatalf("after the switch %+v", s)
	}
	// A stream still being sniffed when the network changes is closed, never dialed on the new one.
	open("114.114.114.114:6000", "")
	apply(wifi)
	select {
	case d := <-dials:
		t.Fatalf("a stream of a retired generation was dialed: %+v", d)
	case <-time.After(600 * time.Millisecond): // twice the sniff wait
	}
	open("114.114.114.114:443", request("www.youtube.com"))
	expect("proxy", "114.114.114.114:443")
	waitMini(t, "the new flow", active(1))

	// The counts reach RuntimeTrafficStats, with the undetermined request kept apart.
	if r := m.Stats().Routing; r == nil || *r != (RoutingDecisionCounts{Named: 4, Undetermined: 1}) {
		t.Fatalf("decisions %+v", r)
	}
	if fatal.Load() != 0 || m.rxErrors.Load() != 0 || m.txErrors.Load() != 0 {
		t.Fatal("unexpected TUN failure")
	}
}

// Without a plan the instance keeps the address-only stack and reports no routing decisions.
func TestMiniGlobalInstanceKeepsThePlainStack(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return -1 })
	pair, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer syscall.Close(pair[0])
	defer syscall.Close(pair[1])
	inst, err := startMiniInstance(StartParams{TunFd: pair[0]}, testMiniBackendSpec(), miniFakeOutbounds(make(chan miniDial, 1)), nil)
	if err != nil {
		t.Fatal(err)
	}
	defer inst.Stop()
	m := inst.(*miniInstance)
	if m.named || m.stack.Load() == nil || m.Stats().Routing != nil {
		t.Fatal("a global spec must keep the plain stack and report no routing decisions")
	}
	if _, _, err := m.ApplyNetworkUpdate(NetworkUpdate{Available: true, NetID: 7, Bearer: "WIFI"}); err != nil || m.named {
		t.Fatalf("switch: %v", err)
	}
}
