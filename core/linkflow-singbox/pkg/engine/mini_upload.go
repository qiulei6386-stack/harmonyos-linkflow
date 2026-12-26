//go:build singbox

package engine

import (
	"io"
	"syscall"

	"linkflow.local/core/pkg/minitun"
)

// The managed descriptor is already nonblocking. Only the first read
// may wait. For a bulk TCP upload drain at most one bounded burst now,
// using RawConn so a simultaneous Stop cannot recycle the descriptor.
// Always leave room for a full IP packet, even after a small one.
const miniFrameLimit = 65535

type miniUplink struct {
	buf         []byte
	frames      [12][]byte
	count, used int
	more        func(uintptr) bool
	pending     error
}

func newMiniUplink() *miniUplink {
	u := &miniUplink{buf: make([]byte, miniFrameLimit+(16<<10))}
	u.more = u.drain
	return u
}

func (u *miniUplink) read(tun *ManagedTunFd, raw syscall.RawConn) ([][]byte, error) {
	if u.pending != nil {
		err := u.pending
		u.pending = nil
		return nil, err
	}
	n, err := tun.Read(u.buf[:miniFrameLimit])
	if err != nil || n == 0 {
		if err == nil {
			err = io.EOF
		}
		return nil, err
	}
	u.count, u.used = 1, n
	u.frames[0] = u.buf[:n]
	if raw != nil && n <= len(u.buf)-miniFrameLimit && minitun.UploadStart(u.frames[0]) {
		if err := raw.Read(u.more); err != nil {
			u.pending = err
		}
	}
	return u.frames[:u.count], nil
}

func (u *miniUplink) drain(fd uintptr) bool {
	for u.count < len(u.frames) && u.used <= len(u.buf)-miniFrameLimit {
		b := u.buf[u.used : u.used+miniFrameLimit]
		n, err := syscall.Read(int(fd), b)
		if err != nil {
			if err != syscall.EAGAIN && err != syscall.EWOULDBLOCK && err != syscall.EINTR {
				u.pending = err
			}
			break
		}
		if n == 0 {
			u.pending = io.EOF
			break
		}
		u.frames[u.count] = b[:n]
		u.count++
		u.used += n
		if !minitun.UploadStart(b[:n]) {
			break
		}
	}
	return true // EAGAIN ends this burst; do not ask the poller to wait.
}
