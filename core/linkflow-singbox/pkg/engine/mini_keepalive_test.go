//go:build singbox && (linux || darwin)

package engine

import (
	"context"
	"net"
	"runtime"
	"syscall"
	"testing"
	"time"
)

// An idle protected connection must not wake the radio every 15 seconds (Go's default probe period). The
// default core probes after five idle minutes and then every 75 seconds, so a silent dead peer is still found.
func TestMiniProtectedDialKeepAliveIsQuiet(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	defer ln.Close()
	c, err := miniProtectedDial(context.Background(), "tcp", ln.Addr().String())
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	idleOpt, everyOpt := 4, 5 // Linux and HarmonyOS: TCP_KEEPIDLE, TCP_KEEPINTVL
	if runtime.GOOS == "darwin" {
		idleOpt, everyOpt = 0x10, 0x101 // TCP_KEEPALIVE, TCP_KEEPINTVL
	}
	raw, err := c.(*net.TCPConn).SyscallConn()
	if err != nil {
		t.Fatal(err)
	}
	var on, idle, every int
	if err = raw.Control(func(fd uintptr) {
		on, _ = syscall.GetsockoptInt(int(fd), syscall.SOL_SOCKET, syscall.SO_KEEPALIVE)
		idle, _ = syscall.GetsockoptInt(int(fd), syscall.IPPROTO_TCP, idleOpt)
		every, _ = syscall.GetsockoptInt(int(fd), syscall.IPPROTO_TCP, everyOpt)
	}); err != nil {
		t.Fatal(err)
	}
	if on == 0 || time.Duration(idle)*time.Second != 5*time.Minute || time.Duration(every)*time.Second != 75*time.Second {
		t.Fatalf("keep-alive on=%d idle=%ds interval=%ds, want probes after 300s, every 75s", on, idle, every)
	}
}
