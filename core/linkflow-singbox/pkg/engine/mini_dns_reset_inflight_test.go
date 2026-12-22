//go:build singbox

package engine

import (
	"bytes"
	"context"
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
)

func miniDNSPacket(srcPort uint16, query []byte) []byte {
	src, to := tcpip.AddrFrom4([4]byte{192, 0, 2, 10}), tcpip.AddrFrom4([4]byte{192, 0, 2, 1})
	total := 28 + len(query)
	p := make([]byte, total)
	ip := header.IPv4(p)
	ip.Encode(&header.IPv4Fields{SrcAddr: src, DstAddr: to, Protocol: uint8(header.UDPProtocolNumber), TotalLength: uint16(total), TTL: 64})
	ip.SetChecksum(^ip.CalculateChecksum())
	h := header.UDP(p[20:])
	h.Encode(&header.UDPFields{SrcPort: srcPort, DstPort: 53, Length: uint16(total - 20)})
	copy(p[28:], query)
	h.SetChecksum(^checksum.Checksum(p[20:], header.PseudoHeaderChecksum(header.UDPProtocolNumber, src, to, uint16(total-20))))
	return p
}

// An app asked for a name, and the same network then changed its DNS servers (or recovery reset DNS). The
// lookup is retired, but the app is still waiting: it must get the new answer, not run into its own timeout.
func TestMiniResetDNSAnswersWaitingClients(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	pair, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer syscall.Close(pair[0])
	if err = syscall.SetNonblock(pair[1], true); err != nil {
		t.Fatal(err)
	}
	peer := os.NewFile(uintptr(pair[1]), "synthetic-tun")
	defer peer.Close()

	var asked atomic.Int32
	var stall atomic.Bool
	stall.Store(true)
	answer := netip.MustParseAddr("114.114.114.115")
	direct := func(_ context.Context, network, address string) (net.Conn, error) {
		client, server := net.Pipe()
		asked.Add(1)
		if network != "udp" || address != "192.0.2.3:53" {
			t.Errorf("a direct name was resolved through %s %s", network, address)
		}
		if stall.Load() {
			go io.Copy(io.Discard, server) // the old resolver never answers
		} else {
			go serveRoutedUDPDNS(server, answer)
		}
		return client, nil
	}
	proxy := func(context.Context, string, string) (net.Conn, error) {
		t.Error("a direct name went to the node")
		return nil, minibox.ErrOutbound
	}
	inst, err := startMiniInstance(StartParams{TunFd: pair[0]}, routedMiniSpec(t, testPlan()), minibox.Outbounds{Proxy: proxy, Direct: direct}, nil)
	if err != nil {
		t.Fatal(err)
	}
	defer inst.Stop()
	m := inst.(*miniInstance)
	reply := func(wait time.Duration) []byte {
		buf := make([]byte, 2048)
		_ = peer.SetReadDeadline(time.Now().Add(wait))
		n, err := peer.Read(buf)
		if err != nil {
			return nil
		}
		return buf[:n]
	}

	if _, err = peer.Write(miniDNSPacket(41001, routedQuery("www.bilibili.com"))); err != nil {
		t.Fatal(err)
	}
	waitMini(t, "the first lookup", func() bool { return asked.Load() == 1 })
	stall.Store(false)
	start := time.Now()
	if _, _, err = m.ApplyNetworkUpdate(NetworkUpdate{SoftResetOnly: true}); err != nil {
		t.Fatal(err)
	}
	got := reply(2 * time.Second)
	if !bytes.HasSuffix(got, answer.AsSlice()) {
		t.Fatalf("no answer within %v after a DNS reset (%d lookups)", time.Since(start).Round(time.Millisecond), asked.Load())
	}
	if asked.Load() != 2 {
		t.Fatalf("%d lookups for one query and one reset", asked.Load())
	}

	// A second reset during the repeat is not chased: one repeat per query, then the client decides.
	stall.Store(true)
	before := asked.Load()
	if _, err = peer.Write(miniDNSPacket(41002, routedQuery("img.bilibili.com"))); err != nil {
		t.Fatal(err)
	}
	for i := range int32(3) {
		waitMini(t, "a lookup", func() bool { return asked.Load() >= before+min(i+1, 2) })
		if _, _, err = m.ApplyNetworkUpdate(NetworkUpdate{SoftResetOnly: true}); err != nil {
			t.Fatal(err)
		}
	}
	if got = reply(100 * time.Millisecond); got != nil || asked.Load() != before+2 {
		t.Fatalf("repeats are not bounded: %d lookups", asked.Load()-before)
	}

	// Going offline retires the lookup for good: nothing is dialed without a network.
	before = asked.Load()
	if _, err = peer.Write(miniDNSPacket(41003, routedQuery("cdn.bilibili.com"))); err != nil {
		t.Fatal(err)
	}
	waitMini(t, "the last lookup", func() bool { return asked.Load() == before+1 })
	if _, _, err = m.ApplyNetworkUpdate(NetworkUpdate{Bearer: "LOST", Available: false}); err != nil {
		t.Fatal(err)
	}
	if got = reply(100 * time.Millisecond); got != nil || asked.Load() != before+1 {
		t.Fatalf("an offline change repeated the lookup: %d", asked.Load()-before)
	}
}
