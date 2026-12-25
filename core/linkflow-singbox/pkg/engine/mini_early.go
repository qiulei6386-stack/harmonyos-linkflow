package engine

import (
	"errors"
	"net"
	"sync"
	"sync/atomic"
	"time"
)

// How long a reader waits for the client's first bytes before the request goes out without them.
const miniEarlyWait = 100 * time.Millisecond

// miniEarlyStream sends a Shadowsocks, VMess or Trojan request together with the first bytes the client writes, as
// sing-box does: one packet fewer, and no lone request of a telling size. A protocol whose server speaks first
// writes nothing, so a read that finds no request on its way sends it alone after miniEarlyWait. That is the
// only timer, at most one per stream, and none once the request is out.
type miniEarlyStream struct {
	net.Conn           // the protocol's client connection: its first Write carries the request
	transport net.Conn // under it: the TLS connection or the socket

	mu     sync.Mutex
	opened atomic.Bool
	begun  chan struct{} // closed when the first Write starts
	once   sync.Once
	err    error // of the request; the stream is unusable after it
}

func newMiniEarlyStream(conn, transport net.Conn) *miniEarlyStream {
	return &miniEarlyStream{Conn: conn, transport: transport, begun: make(chan struct{})}
}

// open sends the request with p, unless another call already did (sent is false then).
func (s *miniEarlyStream) open(p []byte) (n int, sent bool, err error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.err != nil {
		return 0, true, s.err
	}
	if s.opened.Load() {
		return 0, false, nil
	}
	if n, err = s.Conn.Write(p); err != nil {
		s.err = err
		return 0, true, err
	}
	s.opened.Store(true)
	return n, true, nil
}

func (s *miniEarlyStream) Write(p []byte) (int, error) {
	if !s.opened.Load() {
		s.once.Do(func() { close(s.begun) })
		if n, sent, err := s.open(p); sent {
			return n, err
		}
	}
	return s.Conn.Write(p)
}

func (s *miniEarlyStream) Read(p []byte) (int, error) {
	if !s.opened.Load() {
		timer := time.NewTimer(miniEarlyWait)
		select {
		case <-s.begun:
		case <-timer.C:
		}
		timer.Stop()
		// Joins a Write in progress, or sends the request alone.
		if _, _, err := s.open(nil); err != nil {
			return 0, err
		}
	}
	return s.Conn.Read(p)
}

// Close closes the transport, and so does every one of these client connections. But those of VMess and Shadowsocks look
// first, without a lock, at what a Read sets with the first answer, and what ends a flow does not wait for its reader.
func (s *miniEarlyStream) Close() error { return s.transport.Close() }

// CloseWrite ends the upload the way sing-box does for these protocols: by the transport's own half-close.
func (s *miniEarlyStream) CloseWrite() error {
	if _, _, err := s.open(nil); err != nil {
		return err
	}
	if c, ok := s.transport.(interface{ CloseWrite() error }); ok {
		return c.CloseWrite()
	}
	return errors.ErrUnsupported
}

// miniReadWhole reads one datagram. The protocol libraries decrypt in the reader's own buffer, so a buffer
// that fits only the payload would lose it. Such a read goes through a pooled buffer of the largest size;
// mini-box's relay already reads with one and pays nothing.
func miniReadWhole(p []byte, read func([]byte) (int, net.Addr, error)) (int, net.Addr, error) {
	if len(p) >= miniWholeDatagram {
		return read(p)
	}
	b := miniDatagramBuffers.Get().(*[]byte)
	defer miniDatagramBuffers.Put(b)
	n, from, err := read(*b)
	return copy(p, (*b)[:n]), from, err
}

const miniWholeDatagram = 65535

var miniDatagramBuffers = sync.Pool{New: func() any { b := make([]byte, miniWholeDatagram); return &b }}
