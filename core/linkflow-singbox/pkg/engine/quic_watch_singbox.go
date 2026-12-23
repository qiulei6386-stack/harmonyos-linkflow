//go:build singbox && with_quic

package engine

import (
	"errors"
	"net"
	"syscall"
	"time"

	"github.com/sagernet/sing/common"
	"github.com/sagernet/sing/common/bufio"
	N "github.com/sagernet/sing/common/network"
)

// watchQUIC hands a QUIC library its socket with a watch on the packets. The library finds the socket under the counters
// and keeps its fast paths.
//
// A server that has lost a session, by a restart for one, may answer its packets with stateless resets (RFC 9000, section
// 10.3). They end in 16 bytes the server derives from its key and the session's number. A restarted server has another
// key: the library does not recognize the bytes and drops the packet as damaged, so that the server seems to answer while
// the session is dead. But they are the same every time, and no two sealed packets end alike. The path is lost then.
//
// The first of them cannot be told from an answer. On a path that was given up it does not count as one: only two packets
// that end differently show that the session is back.
func watchQUIC(conn net.Conn, path *miniQUICPath) net.Conn {
	w := &resetWatch{Conn: conn, path: path}
	return bufio.NewCounterConn(w, []N.CountFunc{func(int64) {
		switch {
		case w.reset:
			path.lost()
		case w.unsure:
			path.unsure(time.Now())
		default:
			path.received(time.Now())
		}
	}}, []N.CountFunc{func(int64) { path.sent(time.Now()) }})
}

// resetWatch looks at what arrives while a reply is due, or on a path that was given up. Only the library's one reader
// uses it.
type resetWatch struct {
	net.Conn
	path   *miniQUICPath
	tail   [16]byte
	gaveUp int64 // the path's when tail was seen
	reset  bool  // the packet that is being read
	unsure bool  // it is the first since the path was given up
	peek   [1500]byte
}

func (w *resetWatch) wanted() bool { return w.path.asked.Load() != 0 || w.path.gaveUp.Load() != 0 }

func (w *resetWatch) look(packet []byte) {
	w.reset, w.unsure = false, false
	if len(packet) < 21 || !w.wanted() {
		return
	}
	tail, gaveUp := [16]byte(packet[len(packet)-16:]), w.path.gaveUp.Load()
	w.reset = tail == w.tail
	w.unsure = !w.reset && gaveUp != w.gaveUp && gaveUp != 0
	w.tail, w.gaveUp = tail, gaveUp
}

func (w *resetWatch) Read(p []byte) (int, error) {
	n, err := w.Conn.Read(p)
	w.look(p[:max(n, 0)])
	return n, err
}

func (w *resetWatch) Upstream() any { return w.Conn }

func (w *resetWatch) SyscallConn() (syscall.RawConn, error) {
	socket, ok := common.Cast[syscall.Conn](w.Conn)
	if !ok {
		return nil, errors.ErrUnsupported // the library uses Read then
	}
	raw, err := socket.SyscallConn()
	if err != nil {
		return nil, err
	}
	return peekingSocket{raw, w}, nil
}

type peekingSocket struct {
	syscall.RawConn
	watch *resetWatch
}

func (s peekingSocket) Read(f func(fd uintptr) bool) error {
	return s.RawConn.Read(func(fd uintptr) bool {
		w := s.watch
		w.reset, w.unsure = false, false
		if w.wanted() {
			if n, _, err := syscall.Recvfrom(int(fd), w.peek[:], syscall.MSG_PEEK); err == nil && n < len(w.peek) {
				w.look(w.peek[:n])
			}
		}
		return f(fd)
	})
}
