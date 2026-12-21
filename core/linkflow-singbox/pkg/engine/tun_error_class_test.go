package engine

import (
	"fmt"
	"os"
	"strings"
	"syscall"
	"testing"
)

// A permission refusal on the TUN descriptor (EACCES or EPERM, as fstat can report under the HarmonyOS
// sandbox) says nothing about the tunnel: it must never end a session as a dead TUN.
func TestPermissionErrorsAreNeverFatalTunErrors(t *testing.T) {
	for _, err := range []error{
		syscall.EACCES,
		syscall.EPERM,
		fmt.Errorf("fstat tun fd: %w", syscall.EACCES),
		&os.PathError{Op: "fstat", Path: "/dev/tun", Err: syscall.EACCES},
	} {
		if IsFatalTunError(err) {
			t.Fatalf("IsFatalTunError(%v) = true, want false", err)
		}
	}
	for _, err := range []error{syscall.EBADF, syscall.ENODEV, syscall.EIO, os.ErrClosed} {
		if !IsFatalTunError(err) {
			t.Fatalf("IsFatalTunError(%v) = false, want true", err)
		}
	}
}

// The descriptor is taken over by dup alone: no fstat, no TUNGETIFF ioctl, no probe read or write.
func TestOpenManagedTunFdNeverProbesTheDescriptor(t *testing.T) {
	src, err := os.ReadFile("tun_fd_lifecycle.go")
	if err != nil {
		t.Fatal(err)
	}
	code := string(src)
	start := strings.Index(code, "func OpenManagedTunFd(")
	if start < 0 {
		t.Fatal("OpenManagedTunFd not found")
	}
	body := code[start:]
	if end := strings.Index(body, "\n}\n"); end > 0 {
		body = body[:end]
	}
	for _, banned := range []string{"Fstat(", "TUNGETIFF", "IoctlGet", "Syscall(", ".Read(", ".Write("} {
		if strings.Contains(body, banned) {
			t.Fatalf("OpenManagedTunFd uses %q", banned)
		}
	}
}
