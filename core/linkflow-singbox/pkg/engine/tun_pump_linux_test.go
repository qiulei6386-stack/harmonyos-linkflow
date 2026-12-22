//go:build singbox && linux

package engine

import (
	"os"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	"github.com/sagernet/gvisor/pkg/buffer"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
)

// A nonblocking descriptor the Go poller refuses returns EAGAIN from Read and Write itself, the way a TUN
// under memory pressure reports a temporary error. epoll refuses a second registration of one descriptor.
func unpollableTun(t *testing.T) (*ManagedTunFd, int) {
	t.Helper()
	pair, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	if err = syscall.SetNonblock(pair[0], true); err != nil {
		t.Fatal(err)
	}
	registered := os.NewFile(uintptr(pair[0]), "registered")
	refused := os.NewFile(uintptr(pair[0]), "refused")
	t.Cleanup(func() { registered.Close(); syscall.Close(pair[1]) })
	if _, err = refused.Read(make([]byte, 64)); !IsTransientTunError(err) {
		t.Skipf("host did not surface a temporary read error: %v", err)
	}
	return &ManagedTunFd{origFd: pair[0], dupFd: pair[0], file: refused}, pair[1]
}

func cpuTime(t *testing.T) time.Duration {
	t.Helper()
	var u syscall.Rusage
	if err := syscall.Getrusage(syscall.RUSAGE_SELF, &u); err != nil {
		t.Fatal(err)
	}
	return time.Duration(u.Utime.Nano() + u.Stime.Nano())
}

func TestDefaultCoreTemporaryReadErrorsDoNotSpin(t *testing.T) {
	managed, peer := unpollableTun(t)
	var fatal atomic.Int32
	f := &harmonyVPNFile{managed: managed, mtu: 1400, onFatal: func(error) { fatal.Add(1) }}
	if _, _, err := f.NewEndpoint(); err != nil {
		t.Fatal(err)
	}
	before := cpuTime(t)
	if err := f.Start(); err != nil {
		t.Fatal(err)
	}
	defer f.Close()
	time.Sleep(500 * time.Millisecond)
	if used := cpuTime(t) - before; used > 150*time.Millisecond {
		t.Fatalf("an idle TUN with temporary read errors used %v of CPU in 500ms", used)
	}
	// The packet that ends the error streak is still read, and the session is still the same one.
	packet := make([]byte, 28)
	packet[0] = 0x45
	if _, err := syscall.Write(peer, packet); err != nil {
		t.Fatal(err)
	}
	for end := time.Now().Add(time.Second); f.txPackets.Load() == 0; time.Sleep(time.Millisecond) {
		if time.Now().After(end) {
			t.Fatal("reader did not recover from temporary errors")
		}
	}
	if fatal.Load() != 0 || !f.IsAlive() {
		t.Fatal("temporary errors retired the TUN")
	}
}

func TestDefaultCoreTemporaryWriteBurstDoesNotRetireTun(t *testing.T) {
	managed, peer := unpollableTun(t)
	var fatal atomic.Int32
	f := &harmonyVPNFile{managed: managed, mtu: 1400, onFatal: func(error) { fatal.Add(1) }}
	ep, _, err := f.NewEndpoint()
	if err != nil {
		t.Fatal(err)
	}
	_ = ep
	f.alive.Store(true)
	go f.writePackets()
	defer f.Close()
	send := func(n int) {
		for range n {
			payload := make([]byte, 1200)
			payload[0] = 0x45
			pkt := stack.NewPacketBuffer(stack.PacketBufferOptions{Payload: buffer.MakeWithData(payload)})
			var list stack.PacketBufferList
			list.PushBack(pkt)
			if _, err := f.ep.WritePackets(list); err != nil {
				t.Errorf("queue: %v", err)
			}
			pkt.DecRef()
		}
	}
	// Nobody drains the peer: its queue fills and every further write fails for now.
	for range 8 {
		send(64)
		time.Sleep(10 * time.Millisecond)
	}
	if f.writeErrors.Load() < 16 {
		t.Skipf("host queue absorbed the burst (%d errors)", f.writeErrors.Load())
	}
	if fatal.Load() != 0 || !f.IsAlive() {
		t.Fatalf("%d temporary write errors retired the TUN", f.writeErrors.Load())
	}
	// Once the system accepts packets again, the same session delivers them.
	buf := make([]byte, 2048)
	if err := syscall.SetNonblock(peer, true); err != nil {
		t.Fatal(err)
	}
	for {
		if _, err := syscall.Read(peer, buf); err != nil {
			break
		}
	}
	sent := f.rxPackets.Load()
	send(1)
	for end := time.Now().Add(time.Second); f.rxPackets.Load() == sent; time.Sleep(time.Millisecond) {
		if time.Now().After(end) {
			t.Fatal("writer did not recover after the burst")
		}
	}
}
