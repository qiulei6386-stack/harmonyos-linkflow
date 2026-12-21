//go:build singbox

package engine

import (
	"errors"
	"sync/atomic"
	"syscall"
	"testing"
)

func TestMiniSinglePacketTooLargeDoesNotRetireTun(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return -1 })
	pair, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer syscall.Close(pair[0])
	defer syscall.Close(pair[1])
	if err = syscall.SetsockoptInt(pair[0], syscall.SOL_SOCKET, syscall.SO_SNDBUF, 512); err != nil {
		t.Fatal(err)
	}
	if err = syscall.SetNonblock(pair[1], true); err != nil {
		t.Fatal(err)
	}
	large := make([]byte, 1400)
	small := make([]byte, 48)
	if _, err = syscall.Write(pair[0], large); !errors.Is(err, syscall.EMSGSIZE) {
		large = make([]byte, 65536)
		if err == nil {
			if _, err = syscall.Read(pair[1], large); err != nil {
				t.Fatal(err)
			}
		}
		if _, err = syscall.Write(pair[0], large); !errors.Is(err, syscall.EMSGSIZE) {
			t.Skip("host cannot generate packet-size error")
		}
	}
	if _, err = syscall.Write(pair[0], small); err != nil {
		t.Fatal(err)
	}
	if _, err = syscall.Read(pair[1], small); err != nil {
		t.Fatal(err)
	}
	var fatal atomic.Int32
	inst, err := startMiniBackend(StartParams{TunFd: pair[0], OnTunFatal: func(error) { fatal.Add(1) }}, testMiniBackendSpec())
	if err != nil {
		t.Fatal(err)
	}
	defer inst.Stop()
	m := inst.(*miniInstance)
	plane := m.stack.Load()
	writeErr := m.emit(plane, large)
	if writeErr != nil && !errors.Is(writeErr, syscall.EMSGSIZE) {
		t.Fatalf("unexpected write outcome %v", writeErr)
	}
	bad := m.Stats()
	if !bad.TunChannelAlive || writeErr != nil || bad.RxDrops != 1 || bad.RxErrors != 0 {
		_, err = syscall.Write(pair[0], small)
		t.Fatalf("packet=%d, sizeError=%v, alive=%v, drops=%d, errors=%d, same OS fd accepts a small packet=%v", len(large), errors.Is(writeErr, syscall.EMSGSIZE), bad.TunChannelAlive, bad.RxDrops, bad.RxErrors, err == nil)
	}
	if err = m.emit(plane, small); err != nil {
		t.Fatal(err)
	}
	if n, err := syscall.Read(pair[1], small); err != nil || n != len(small) {
		t.Fatalf("small packet n=%d err=%v", n, err)
	}
	if !m.Stats().TunChannelAlive || m.Stats().RxPackets != 1 || fatal.Load() != 0 {
		t.Fatal("unexpected TUN replacement or fatal exit")
	}
}
