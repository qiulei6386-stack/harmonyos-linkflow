package engine

import (
	"errors"
	"fmt"
	"io"
	"os"
	"sync"
	"sync/atomic"
	"syscall"
)

// ManagedTunFd owns a duplicated, CLOEXEC, nonblocking copy of the OS-provided
// HarmonyOS VPN TUN descriptor. Closing ManagedTunFd is strictly idempotent and
// NEVER closes the caller/OS-owned original tunFd.
type ManagedTunFd struct {
	origFd    int
	dupFd     int
	file      *os.File
	closed    atomic.Bool
	closeOnce sync.Once
	closeErr  error
}

// OpenManagedTunFd duplicates origFd with FD_CLOEXEC and O_NONBLOCK enabled so
// Go's runtime netpoller can multiplex reads/writes without blocking OS threads,
// and without calling HarmonyOS-restricted ioctls (TUNGETIFF) or Fstat on the
// original VPN descriptor.
func OpenManagedTunFd(origFd int, label string) (*ManagedTunFd, error) {
	if origFd < 0 {
		return nil, fmt.Errorf("%s: invalid tunFd=%d", ErrInvalidTunFd, origFd)
	}
	dupFd, err := syscall.Dup(origFd)
	if err != nil {
		return nil, fmt.Errorf("dup tun fd=%d failed: %w", origFd, err)
	}
	syscall.CloseOnExec(dupFd)
	if err := syscall.SetNonblock(dupFd, true); err != nil {
		_ = syscall.Close(dupFd)
		return nil, fmt.Errorf("set nonblock on dup tun fd=%d failed: %w", dupFd, err)
	}
	if label == "" {
		label = "harmony-vpn"
	}
	file := os.NewFile(uintptr(dupFd), label)
	if file == nil {
		_ = syscall.Close(dupFd)
		return nil, fmt.Errorf("os.NewFile returned nil for dup tun fd=%d", dupFd)
	}
	return &ManagedTunFd{
		origFd: origFd,
		dupFd:  dupFd,
		file:   file,
	}, nil
}

func (m *ManagedTunFd) OrigFd() int {
	if m == nil {
		return -1
	}
	return m.origFd
}

func (m *ManagedTunFd) DupFd() int {
	if m == nil {
		return -1
	}
	return m.dupFd
}

func (m *ManagedTunFd) IsClosed() bool {
	if m == nil {
		return true
	}
	return m.closed.Load()
}

func (m *ManagedTunFd) Read(b []byte) (int, error) {
	if m == nil || m.file == nil {
		return 0, os.ErrClosed
	}
	return m.file.Read(b)
}

func (m *ManagedTunFd) Write(b []byte) (int, error) {
	if m == nil || m.file == nil {
		return 0, os.ErrClosed
	}
	return m.file.Write(b)
}

// Close closes ONLY the duplicated file descriptor exactly once, guaranteeing
// repeated Stop() calls are safe and never close the OS-owned origFd.
func (m *ManagedTunFd) Close() error {
	if m == nil {
		return nil
	}
	m.closed.Store(true)
	m.closeOnce.Do(func() {
		if m.file != nil {
			m.closeErr = m.file.Close()
		}
	})
	return m.closeErr
}

// IsTransientTunError reports whether an I/O error on the nonblocking TUN stream
// is transient and safe to retry/skip without tearing down the session.
func IsTransientTunError(err error) bool {
	if err == nil {
		return false
	}
	return errors.Is(err, syscall.EINTR) ||
		errors.Is(err, syscall.EAGAIN) ||
		errors.Is(err, syscall.EWOULDBLOCK) ||
		errors.Is(err, syscall.ENOBUFS)
}

// IsFatalTunError reports whether a TUN read/write error indicates the underlying
// descriptor or tunnel channel is permanently dead (EOF, EBADF, ENODEV, EIO, etc.).
func IsFatalTunError(err error) bool {
	if err == nil || IsTransientTunError(err) {
		return false
	}
	return errors.Is(err, io.EOF) ||
		errors.Is(err, os.ErrClosed) ||
		errors.Is(err, syscall.EBADF) ||
		errors.Is(err, syscall.ENODEV) ||
		errors.Is(err, syscall.EIO) ||
		errors.Is(err, syscall.EPIPE) ||
		errors.Is(err, syscall.ECONNRESET) ||
		errors.Is(err, syscall.ESHUTDOWN)
}
