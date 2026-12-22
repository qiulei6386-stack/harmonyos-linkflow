package engine

import (
	"errors"
	"fmt"
	"io"
	"os"
	"syscall"
	"testing"
	"time"
)

// A session that dies while nothing samples it must announce that once, with the controller already usable.
func TestSessionExitIsAnnouncedWithoutPolling(t *testing.T) {
	restorePowerAfter(t)
	SetSocketProtector(func(int) int32 { return 0 })
	defer SetSocketProtector(nil)
	b := &fakeBackend{linked: true}
	c := NewController(b)
	defer c.Stop()
	exits := make(chan uint64, 8)
	c.SetSessionExitObserver(func(id uint64) {
		// The host reacts from the callback: neither a sample nor a restart may deadlock here.
		if m := c.Metrics(); m.Running || m.LastErrorCode != ErrTunIoExited {
			t.Errorf("announced before the state was final: %+v", m.LastErrorCode)
		}
		exits <- id
	})
	args := StartParams{TunFd: 80, ConfigJSON: validTestConfig}
	first := c.Start(args)
	if !first.OK {
		t.Fatal(first.ErrorCode)
	}
	fatal := b.lastParams.OnTunFatal
	fatal(syscall.EIO)
	fatal(syscall.EIO)
	select {
	case id := <-exits:
		if id != first.SessionID {
			t.Fatalf("announced session %d, want %d", id, first.SessionID)
		}
	case <-time.After(time.Second):
		t.Fatal("a dead session was never announced")
	}
	if m := c.Metrics(); m.LastExitCause != TunExitDevice {
		t.Fatalf("cause %q", m.LastExitCause)
	}

	second := c.Start(args)
	if !second.OK || c.Metrics().LastExitCause != "" {
		t.Fatalf("restart failed or kept the old cause: %+v", second)
	}
	fatal(io.EOF) // a late callback of the first session
	c.Stop()      // the user's own stop
	b.lastParams.OnTunFatal(io.EOF)
	time.Sleep(20 * time.Millisecond)
	if len(exits) != 0 {
		t.Fatal("a stale callback or a deliberate stop was announced as a fault")
	}
	third := c.Start(args)
	c.SetSessionExitObserver(nil)
	b.lastParams.OnTunFatal(nil)
	time.Sleep(20 * time.Millisecond)
	if len(exits) != 0 || !third.OK || c.Status().Running {
		t.Fatal("a cleared observer was still called, or the exit was lost")
	}
}

func TestTunExitCauseIsAFixedClass(t *testing.T) {
	for _, tc := range []struct {
		err  error
		want string
	}{
		{nil, TunExitEOF}, {io.EOF, TunExitEOF},
		{fmt.Errorf("read harmony-vpn: %w", syscall.EBADF), TunExitDescriptor}, {os.ErrClosed, TunExitDescriptor},
		// Go's poller can notice a deleted interface before a read does.
		{&os.PathError{Op: "read", Path: "tun", Err: errors.New("not pollable")}, TunExitDescriptor},
		{syscall.EIO, TunExitDevice}, {syscall.ENODEV, TunExitDevice},
		{errBackendTerminated, TunExitBackend},
		{errors.New("secret host 203.0.113.9"), TunExitOther},
	} {
		if got := tunExitCause(tc.err); got != tc.want {
			t.Errorf("%v: %q, want %q", tc.err, got, tc.want)
		}
	}
}
