//go:build singbox

package engine

import (
	"context"
	"errors"
	"io"
	"net"
	"net/netip"
	"os"
	"strings"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/header"

	minibox "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
)

func testMiniBackendSpec() miniSpec {
	return miniSpec{Endpoint: netip.MustParseAddrPort("192.0.2.1:443"), ServerName: "proxy.invalid", Password: "fixture",
		DNS: netip.MustParseAddrPort("192.0.2.2:853"), MTU: 1400}
}

func miniTestProtector(t *testing.T, fn SocketProtectorFn) {
	t.Helper()
	globalProtector.mu.RLock()
	old := globalProtector.fn
	globalProtector.mu.RUnlock()
	available := IsNetworkAvailable()
	t.Cleanup(func() { SetSocketProtector(old); SetNetworkAvailable(available) })
	SetNetworkAvailable(true)
	SetSocketProtector(fn)
}

func TestMiniBackendProtectionAndPolicy(t *testing.T) {
	miniTestProtector(t, nil)
	spec := testMiniBackendSpec()
	if _, err := startMiniBackend(StartParams{TunFd: -1}, spec); err == nil || !strings.Contains(err.Error(), ErrProtectorMissing) {
		t.Fatalf("missing protector: %v", err)
	}
	if _, err := miniProtectedDial(context.Background(), "tcp", "proxy.invalid:443"); !errors.Is(err, minibox.ErrAddress) {
		t.Fatalf("resolver escape: %v", err)
	}
	r, w, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	defer r.Close()
	defer w.Close()
	raw, err := r.SyscallConn()
	if err != nil {
		t.Fatal(err)
	}
	var calls int
	SetSocketProtector(func(fd int) int32 { calls++; return -1 })
	if err = miniProtect("tcp", "", raw); err == nil || calls != 1 {
		t.Fatalf("failed protection bypassed: %v, calls=%d", err, calls)
	}
	SetNetworkAvailable(false)
	if err = miniProtect("udp", "", raw); err == nil || calls != 1 {
		t.Fatalf("offline protection bypassed: %v, calls=%d", err, calls)
	}
	for _, bypass := range []bool{false, true} {
		spec.BypassPrivate = bypass
		cfg := miniConfig(spec)
		if !cfg.ProxyDNSTLS || cfg.ProxyDNS != spec.DNS || !cfg.IPv4Only {
			t.Fatal("unexpected DNS configuration")
		}
		table, err := policy.Compile(cfg.Rules, cfg.Default)
		if err != nil {
			t.Fatal(err)
		}
		for _, ip := range []string{"10.0.0.1", "192.168.1.2", "172.31.255.255", "fd00::1", "192.0.2.15", "172.32.1.2"} {
			addr := netip.MustParseAddr(ip)
			want := policy.Proxy
			if addr.IsPrivate() && bypass {
				want = policy.Direct
			}
			if got := table.Decide("", addr, "udp", 443); got != want {
				t.Fatalf("bypass=%v address=%s, got %s", bypass, ip, got)
			}
		}
	}
}

func TestMiniBackendTunOwnershipAndStats(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return -1 })
	pair, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer syscall.Close(pair[0])
	defer syscall.Close(pair[1])
	var fatal atomic.Int32
	params := StartParams{TunFd: pair[0], OnTunFatal: func(error) { fatal.Add(1) }}
	spec := testMiniBackendSpec()
	spec.MTU = 0
	if inst, err := startMiniBackend(params, spec); err == nil {
		inst.Stop()
		t.Fatal("accepted invalid MTU")
	}
	inst, err := startMiniBackend(params, testMiniBackendSpec())
	if err != nil {
		t.Fatal(err)
	}
	defer inst.Stop()
	m := inst.(*miniInstance)
	if !m.Stats().TunChannelAlive || m.tun.DupFd() == pair[0] {
		t.Fatal("invalid TUN state")
	}
	if _, err = syscall.Write(pair[1], []byte{0x45}); err != nil {
		t.Fatal(err)
	}
	until := time.Now().Add(2 * time.Second)
	for m.Stats().TxDrops == 0 && time.Now().Before(until) {
		time.Sleep(time.Millisecond)
	}
	if err = m.emit(m.stack.Load(), []byte{0x45, 1}); err != nil {
		t.Fatal(err)
	}
	var buf [8]byte
	if n, err := syscall.Read(pair[1], buf[:]); err != nil || n != 2 || buf[1] != 1 {
		t.Fatalf("unexpected TUN write %d %v", n, err)
	}
	s := m.Stats()
	if s.TxDrops != 1 || s.TxPackets != 1 || s.TxBytes != 1 || s.RxPackets != 1 || s.RxBytes != 2 {
		t.Fatalf("stats %+v", s)
	}
	done := make(chan error, 2)
	for range 2 {
		go func() { done <- inst.Stop() }()
	}
	for range 2 {
		select {
		case err = <-done:
			if err != nil {
				t.Fatal(err)
			}
		case <-time.After(2 * time.Second):
			t.Fatal("blocked stop")
		}
	}
	if fatal.Load() != 0 || inst.Stats().TunChannelAlive || !m.tun.IsClosed() {
		t.Fatal("unexpected close state")
	}
	if _, err = syscall.Write(pair[0], []byte{1}); err != nil {
		t.Fatalf("original descriptor closed: %v", err)
	}
}

func TestMiniBackendTunEOF(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return -1 })
	r, w, err := os.Pipe()
	if err != nil {
		t.Fatal(err)
	}
	defer r.Close()
	defer w.Close()
	fatal := make(chan error, 2)
	inst, err := startMiniBackend(StartParams{TunFd: int(r.Fd()), OnTunFatal: func(err error) { fatal <- err }}, testMiniBackendSpec())
	if err != nil {
		t.Fatal(err)
	}
	defer inst.Stop()
	w.Close()
	select {
	case err = <-fatal:
		if !errors.Is(err, io.EOF) {
			t.Fatal(err)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("missing TUN failure notification")
	}
	if s := inst.Stats(); s.TunChannelAlive || s.TxErrors != 1 || len(fatal) != 0 {
		t.Fatalf("fatal state %+v", s)
	}
	if err = inst.Stop(); err != nil {
		t.Fatal(err)
	}
}

func TestMiniBackendNetworkLifecycle(t *testing.T) {
	m := &miniInstance{registry: NewConnectionRegistry(0), online: true, mtu: 1400}
	defer func() {
		if p := m.stack.Load(); p != nil {
			p.Close()
		}
	}()
	m.alive.Store(true)
	var closed, active atomic.Int64
	m.registry.SetOnEntryClosed(func(n int64) { closed.Add(1); active.Store(n) })
	dial := m.track(func(context.Context, string, string) (net.Conn, error) {
		client, peer := net.Pipe()
		t.Cleanup(func() { peer.Close() })
		return client, nil
	})
	e, err := minibox.Open(minibox.Config{Default: policy.Proxy}, minibox.Outbounds{Proxy: dial})
	if err != nil {
		t.Fatal(err)
	}
	m.engine = e
	defer e.Close()
	for _, network := range []string{"tcp", "udp"} {
		if _, err = e.DialContext(context.Background(), network, "192.0.2.10:443"); err != nil {
			t.Fatal(err)
		}
	}
	if n := m.Stats().ActiveConnections; n != 2 {
		t.Fatalf("active=%d", n)
	}
	apply := func(u NetworkUpdate, want bool) {
		t.Helper()
		r, i, err := m.ApplyNetworkUpdate(u)
		if err != nil || r != want || i != want {
			t.Fatalf("update %+v: %v,%v,%v", u, r, i, err)
		}
	}
	apply(NetworkUpdate{SoftResetOnly: true, Available: true}, false)
	if closed.Load() != 0 {
		t.Fatal("soft reset closed connections")
	}
	apply(NetworkUpdate{Available: false}, true)
	apply(NetworkUpdate{Available: false}, false)
	s := m.Stats().ConnectionLifecycle
	if s.ActiveTotal != 0 || s.Stream.ClosedOffline != 1 || s.Packet.ClosedOffline != 1 || closed.Load() != 2 || active.Load() != 0 {
		t.Fatalf("offline state %+v", s)
	}
	if _, err = e.DialContext(context.Background(), "tcp", "192.0.2.10:443"); !errors.Is(err, minibox.ErrOffline) {
		t.Fatalf("offline dial: %v", err)
	}
	apply(NetworkUpdate{Bearer: "WIFI", NetID: 1, Available: true}, true)
	if _, err = e.DialContext(context.Background(), "tcp", "192.0.2.10:443"); err != nil {
		t.Fatal(err)
	}
	apply(NetworkUpdate{Bearer: "WIFI", NetID: 1, Available: true}, false)
	apply(NetworkUpdate{Bearer: "CELLULAR", NetID: 2, Available: true}, true)
	if s = m.Stats().ConnectionLifecycle; s.ActiveTotal != 0 || s.Stream.ClosedNetworkReset != 1 {
		t.Fatalf("switch state %+v", s)
	}
}

func miniClientSegment(seq, ack uint32, flags header.TCPFlags) []byte {
	return miniSegment(42000, seq, ack, flags)
}

func miniSegment(from uint16, seq, ack uint32, flags header.TCPFlags) []byte {
	src := tcpip.AddrFrom4([4]byte{192, 0, 2, 10})
	dst := tcpip.AddrFrom4([4]byte{192, 0, 2, 20})
	p := make([]byte, 40)
	ip := header.IPv4(p)
	ip.Encode(&header.IPv4Fields{SrcAddr: src, DstAddr: dst, Protocol: uint8(header.TCPProtocolNumber), TotalLength: 40, TTL: 64})
	ip.SetChecksum(^ip.CalculateChecksum())
	h := header.TCP(p[20:])
	h.Encode(&header.TCPFields{SrcPort: from, DstPort: 8443, DataOffset: 20, SeqNum: seq, AckNum: ack, Flags: flags, WindowSize: 32768})
	h.SetChecksum(^h.CalculateChecksum(header.PseudoHeaderChecksum(header.TCPProtocolNumber, src, dst, 20)))
	return p
}

func TestMiniBackendRetirePendingHandshake(t *testing.T) {
	var protected, fatal atomic.Int32
	miniTestProtector(t, func(int) int32 { protected.Add(1); return -1 })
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
	inst, err := startMiniBackend(StartParams{TunFd: pair[0], OnTunFatal: func(error) { fatal.Add(1) }}, testMiniBackendSpec())
	if err != nil {
		t.Fatal(err)
	}
	defer inst.Stop()
	m := inst.(*miniInstance)
	fd := m.tun.DupFd()
	apply := func(u NetworkUpdate, changed bool) {
		t.Helper()
		a, b, err := m.ApplyNetworkUpdate(u)
		if err != nil || a != changed || b != changed {
			t.Fatalf("network transition %+v: %v, %v, %v", u, a, b, err)
		}
	}
	exchange := func(p []byte) header.TCP {
		t.Helper()
		if err := peer.SetDeadline(time.Now().Add(2 * time.Second)); err != nil {
			t.Fatal(err)
		}
		if _, err := peer.Write(p); err != nil {
			t.Fatal(err)
		}
		buf := make([]byte, 1500)
		n, err := peer.Read(buf)
		if err != nil || n < 40 {
			t.Fatalf("invalid TUN output length=%d err=%v", n, err)
		}
		return header.TCP(buf[20:n])
	}
	wifi := NetworkUpdate{Available: true, NetID: 1, Bearer: "WIFI"}
	cell := NetworkUpdate{Available: true, NetID: 2, Bearer: "CELLULAR"}
	apply(wifi, true)
	old := m.stack.Load()
	synack := exchange(miniClientSegment(100, 0, header.TCPFlagSyn))
	if !synack.Flags().Contains(header.TCPFlagSyn | header.TCPFlagAck) {
		t.Fatal("expected SYN-ACK")
	}
	apply(wifi, false)
	apply(NetworkUpdate{Available: true, SoftResetOnly: true}, false)
	if m.stack.Load() != old {
		t.Fatal("soft event retired the stack")
	}
	apply(cell, true)
	if m.stack.Load() == nil || m.stack.Load() == old || old.Inject(nil) != net.ErrClosed {
		t.Fatal("old stack not joined before new generation")
	}
	if err := m.emit(old, []byte{1}); err != nil {
		t.Fatal(err)
	}
	// A stale final ACK must now be reset instead of dialing on cellular.
	rst := exchange(miniClientSegment(101, synack.SequenceNumber()+1, header.TCPFlagAck))
	if !rst.Flags().Contains(header.TCPFlagRst) || protected.Load() != 0 {
		t.Fatal("stale handshake survived")
	}
	retired := m.stack.Load()
	apply(NetworkUpdate{Available: false}, true)
	apply(NetworkUpdate{Available: false}, false)
	if m.stack.Load() != nil || retired.Inject(nil) != net.ErrClosed {
		t.Fatal("offline stack still running")
	}
	apply(wifi, true)
	if m.tun.DupFd() != fd || !m.Stats().TunChannelAlive || fatal.Load() != 0 {
		t.Fatal("TUN descriptor lost during handover")
	}
	if !exchange(miniClientSegment(200, 0, header.TCPFlagSyn)).Flags().Contains(header.TCPFlagSyn | header.TCPFlagAck) {
		t.Fatal("new stack not responding")
	}
}

func TestMiniBackendHandoverInterruptsWriter(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return -1 })
	pair, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer syscall.Close(pair[0])
	defer syscall.Close(pair[1])
	var fatal atomic.Int32
	inst, err := startMiniBackend(StartParams{TunFd: pair[0], OnTunFatal: func(error) { fatal.Add(1) }}, testMiniBackendSpec())
	if err != nil {
		t.Fatal(err)
	}
	defer inst.Stop()
	m := inst.(*miniInstance)
	old := m.stack.Load()
	// Simulate a temporarily full TUN output queue without blocking this test.
	for {
		_, err := syscall.Write(m.tun.DupFd(), []byte{1})
		if errors.Is(err, syscall.EAGAIN) || errors.Is(err, syscall.ENOBUFS) {
			break
		}
		if err != nil {
			t.Fatal(err)
		}
	}
	if err := old.Inject(miniClientSegment(100, 0, header.TCPFlagSyn)); err != nil {
		t.Fatal(err)
	}
	time.Sleep(10 * time.Millisecond)
	done := make(chan error, 1)
	go func() {
		_, _, err := m.ApplyNetworkUpdate(NetworkUpdate{Available: true, NetID: 99, Bearer: "WIFI"})
		done <- err
	}()
	select {
	case err := <-done:
		if err != nil {
			t.Fatal(err)
		}
	case <-time.After(2 * time.Second):
		t.Fatal("retiring stack waited for full output queue")
	}
	if old.Inject(nil) != net.ErrClosed || !m.alive.Load() || m.rxErrors.Load() != 0 || fatal.Load() != 0 {
		t.Fatal("retiring writer marked current generation fatal")
	}
}
