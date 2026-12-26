//go:build singbox

package engine

import (
	"errors"
	"io"
	"syscall"
	"testing"
	"time"
)

func TestMiniUplinkDrainsOnlyReadyPackets(t *testing.T) {
	pair, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer syscall.Close(pair[0])
	defer syscall.Close(pair[1])
	tun, err := OpenManagedTunFd(pair[0], "burst-test")
	if err != nil {
		t.Fatal(err)
	}
	defer tun.Close()
	raw, err := tun.file.SyscallConn()
	if err != nil {
		t.Fatal(err)
	}
	u := newMiniUplink()
	put := func(n int, id byte) {
		t.Helper()
		b := make([]byte, n)
		b[0], b[9], b[33], b[n-1] = 0x45, 6, 16, id
		if sent, err := syscall.Write(pair[1], b); err != nil || sent != n {
			t.Fatalf("sent %d: %v", sent, err)
		}
	}
	expect := func(ids ...byte) {
		t.Helper()
		done := make(chan error, 1)
		var packets [][]byte
		go func() { var err error; packets, err = u.read(tun, raw); done <- err }()
		select {
		case err := <-done:
			if err != nil || len(packets) != len(ids) {
				t.Fatalf("read %d packets: %v, want %d", len(packets), err, len(ids))
			}
			for i, p := range packets {
				if p[len(p)-1] != ids[i] {
					t.Fatalf("order: packet %d", i)
				}
			}
		case <-time.After(2 * time.Second):
			t.Fatal("waited for an extra packet")
		}
	}
	put(1100, 1)
	expect(1)
	put(1100, 2)
	put(1100, 3)
	put(40, 4)
	put(40, 5)
	put(40, 6)
	expect(2, 3, 4)
	expect(5)
	expect(6)
	if err := tun.Close(); err != nil {
		t.Fatal(err)
	}
	if _, err := u.read(tun, raw); err == nil {
		t.Fatal("read closed fd")
	}
}

func TestMiniUplinkDefersDrainError(t *testing.T) {
	u := newMiniUplink()
	if !u.drain(^uintptr(0)) {
		t.Fatal("must not ask the poller to wait")
	}
	if frames, err := u.read(nil, nil); !errors.Is(err, syscall.EBADF) || frames != nil {
		t.Fatalf("pending read error: %v", err)
	}
	if u.pending != nil {
		t.Fatal("replayed pending error")
	}
	u.count = len(u.frames)
	if !u.drain(^uintptr(0)) || u.pending != nil {
		t.Fatal("overran burst limit")
	}
	u.count = 1
	u.used = len(u.buf) - miniFrameLimit + 1
	if !u.drain(^uintptr(0)) || u.pending != nil {
		t.Fatal("attempted truncated read")
	}
	u.pending = io.EOF
	if _, err := u.read(nil, nil); err != io.EOF {
		t.Fatalf("end of stream: %v", err)
	}
}
