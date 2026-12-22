package engine

import (
	"errors"
	"fmt"
	"io"
	"os"
	"runtime"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"time"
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
		isTunDetached(err) ||
		errors.Is(err, syscall.ENODEV) ||
		errors.Is(err, syscall.EIO) ||
		errors.Is(err, syscall.EPIPE) ||
		errors.Is(err, syscall.ECONNRESET) ||
		errors.Is(err, syscall.ESHUTDOWN)
}

// Fixed, content-free classes for why a session's packet loop ended by itself (MetricsSnapshot.LastExitCause).
const (
	TunExitEOF        = "eof"        // the system closed the tunnel's other end
	TunExitDescriptor = "descriptor" // the interface behind the descriptor was removed, or the descriptor closed
	TunExitDevice     = "device"     // the device or its transport failed
	TunExitBackend    = "backend"    // the backend stopped first; no descriptor error was seen
	TunExitOther      = "other"
)

var errBackendTerminated = errors.New("TUN backend terminated")

// isTunDetached reports the errors that follow the system deleting the interface. Reads and writes fail with
// EBADFD, which is 77 on Linux kernels and unnamed elsewhere (77 is an unrelated error on Darwin test hosts).
// A reader that was waiting may learn it from the poller first: the kernel raises only the error event on a
// TUN whose interface is gone, and Go turns that into internal/poll.ErrNotPollable, known by its text alone.
func isTunDetached(err error) bool {
	if err == nil {
		return false
	}
	return runtime.GOOS != "darwin" && errors.Is(err, syscall.Errno(77)) || strings.HasSuffix(err.Error(), "not pollable")
}

// tunWriteFault decides when a failing TUN write ends the session. A write to an interface that is down for
// the moment fails with EIO while the descriptor stays valid, and works again once it is up; the blocked
// reader learns at once if the interface is really gone. So EIO costs only its packet unless writes have kept
// failing for tunWriteGrace. It is judged when a packet fails: no timer, no probe. One writer owns it.
type tunWriteFault struct{ since time.Time }

const tunWriteGrace = 30 * time.Second

// drop reports whether err costs only this packet. Call ok after every successful write.
func (f *tunWriteFault) drop(err error, now time.Time) bool {
	if IsTransientTunError(err) || errors.Is(err, syscall.EMSGSIZE) {
		return true
	}
	if !errors.Is(err, syscall.EIO) {
		return false
	}
	if f.since.IsZero() {
		f.since = now
	}
	return now.Sub(f.since) < tunWriteGrace
}

func (f *tunWriteFault) ok() { f.since = time.Time{} }

func tunExitCause(err error) string {
	switch {
	case err == nil, errors.Is(err, io.EOF):
		return TunExitEOF
	case errors.Is(err, syscall.EBADF), errors.Is(err, os.ErrClosed), isTunDetached(err):
		return TunExitDescriptor
	case errors.Is(err, errBackendTerminated):
		return TunExitBackend
	case IsFatalTunError(err):
		return TunExitDevice
	}
	return TunExitOther
}

// tunReadRetry paces a TUN reader through temporary read errors. Only the reader owns it. Normal reads still
// block in netpoll; on a sustained temporary error the delay is capped to bound recovery latency.
type tunReadRetry struct {
	delay time.Duration
	timer *time.Timer
}

// wait returns false as soon as stopped closes. Set delay to 0 after a successful read.
func (r *tunReadRetry) wait(stopped <-chan struct{}) bool {
	if r.delay == 0 {
		r.delay = 10 * time.Millisecond
	} else {
		r.delay = min(2*r.delay, 80*time.Millisecond)
	}
	if r.timer == nil {
		r.timer = time.NewTimer(r.delay)
	} else {
		// The previous wait consumed the tick. Stop exits the reader.
		r.timer.Reset(r.delay)
	}
	select {
	case <-stopped:
		r.timer.Stop()
		return false
	case <-r.timer.C:
		return true
	}
}
