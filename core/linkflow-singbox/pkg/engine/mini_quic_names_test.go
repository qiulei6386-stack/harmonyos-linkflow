//go:build singbox

package engine

import (
	"net/netip"
	"os"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/checksum"
	"github.com/sagernet/gvisor/pkg/tcpip/header"

	"linkflow.local/mini-box/sniff/snifftest"
)

// miniFlowDatagram is one client UDP datagram from 192.0.2.10 to dst.
func miniFlowDatagram(dst netip.AddrPort, srcPort uint16, payload []byte) []byte {
	src, to := tcpip.AddrFrom4([4]byte{192, 0, 2, 10}), tcpip.AddrFrom4(dst.Addr().As4())
	p := make([]byte, 28+len(payload))
	ip := header.IPv4(p)
	ip.Encode(&header.IPv4Fields{SrcAddr: src, DstAddr: to, Protocol: uint8(header.UDPProtocolNumber), TotalLength: uint16(len(p)), TTL: 64})
	ip.SetChecksum(^ip.CalculateChecksum())
	h := header.UDP(p[20:])
	h.Encode(&header.UDPFields{SrcPort: srcPort, DstPort: dst.Port(), Length: uint16(8 + len(payload))})
	copy(p[28:], payload)
	h.SetChecksum(^checksum.Checksum(p[20:], header.PseudoHeaderChecksum(header.UDPProtocolNumber, src, to, uint16(len(h)))))
	return p
}

// The whole instance, from the packets of a TUN to the dial: QUIC connections leave by their name, and go on by it
// on the next network, where their packets name nothing any more.
func TestMiniQUICFlowsKeepTheirExitAcrossNetworks(t *testing.T) {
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
	apply := func(u NetworkUpdate) {
		t.Helper()
		if changed, _, err := m.ApplyNetworkUpdate(u); err != nil || !changed {
			t.Fatalf("network %+v: %v %v", u, changed, err)
		}
	}
	send := func(port uint16, dst, exit string, payloads ...[]byte) {
		t.Helper()
		for _, p := range payloads {
			if err := peer.SetWriteDeadline(time.Now().Add(3 * time.Second)); err != nil {
				t.Fatal(err)
			}
			if _, err := peer.Write(miniFlowDatagram(netip.MustParseAddrPort(dst), port, p)); err != nil {
				t.Fatal(err)
			}
		}
		select {
		case d := <-dials:
			if d != (miniDial{exit, "udp", dst}) {
				t.Fatalf("port %d dialed %+v, want %s to %s", port, d, exit, dst)
			}
		case <-time.After(3 * time.Second):
			t.Fatalf("port %d: nothing was dialed", port)
		}
	}
	flight := func(name string, ech bool) [][]byte {
		return snifftest.Flight(snifftest.V1, []byte{8, 7, 6, 5, 4, 3, 2, 1}, snifftest.Hello(name, ech, 1800))
	}
	short := append([]byte{0x41}, make([]byte, 40)...)
	const domestic, foreign = "114.114.114.114:443", "203.0.113.9:443"

	apply(NetworkUpdate{Available: true, NetID: 1, Bearer: "WIFI"})
	send(43001, domestic, "proxy", flight("www.youtube.com", false)...)
	send(43002, domestic, "proxy", flight("chatgpt.com", true)...)
	send(43003, foreign, "direct", flight("www.bilibili.com", false)...)
	send(43004, foreign, "direct", flight("www.bilibili.com", true)...)
	apply(NetworkUpdate{Available: true, NetID: 2, Bearer: "CELLULAR"})
	send(43001, domestic, "proxy", short)
	send(43002, domestic, "proxy", short)
	send(43003, foreign, "direct", short)
	send(43004, foreign, "direct", short)
	// A connection nobody saw begin has only its address.
	send(43005, domestic, "direct", short)
	send(43005, foreign, "proxy", short)
	if r := m.Stats().Routing; r == nil || *r != (RoutingDecisionCounts{Named: 8, Undetermined: 2}) {
		t.Fatalf("decisions %+v", r)
	}
	if fatal.Load() != 0 || m.rxErrors.Load() != 0 || m.txErrors.Load() != 0 {
		t.Fatal("unexpected TUN failure")
	}
}
