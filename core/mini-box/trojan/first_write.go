package trojan

import (
	"context"
	"io"
	"sync"
)

type firstWriteKey struct{}

// WithFirstWrite marks a TCP dial with an already buffered, client-first
// request. The caller must write it with a deadline after accepting the dial.
// The context never holds the payload or bypasses the TLS handshake.
func WithFirstWrite(ctx context.Context) context.Context {
	return context.WithValue(ctx, firstWriteKey{}, true)
}

// Bound the copy to a typical ClientHello. Larger requests take the ordinary
// two-write path without splitting the caller's buffer.
const maxInline = 2048

var combined = sync.Pool{New: func() any { return new([maxRequest + maxInline]byte) }}

type firstStream struct {
	*stream
	once   sync.Once
	client *client
	dst    target
	err    error
}

// Only the winner can report application bytes written with the request.
// An incomplete header poisons the connection. Never replay it, even after a
// timeout. Close, Abort and deadline changes deliberately bypass the gate.
func (s *firstStream) start(p []byte) (sent int, err error) {
	s.once.Do(func() {
		if len(p) == 0 || len(p) > maxInline {
			s.err = clean(s.client.writeRequest(s.Conn, 1, s.dst))
		} else {
			buf := combined.Get().(*[maxRequest + maxInline]byte)
			header := s.client.request(buf[:], 1, s.dst)
			frame := append(header, p...)
			n, e := s.Conn.Write(frame)
			if n < 0 || n > len(frame) {
				n, e = 0, io.ErrShortWrite
			} else if e == nil && n != len(frame) {
				e = io.ErrShortWrite
			}
			sent = max(0, n-len(header))
			s.err = clean(e)
			clear(frame)
			combined.Put(buf)
		}
		s.client, s.dst = nil, target{}
		if s.err != nil {
			_ = s.Abort()
		}
	})
	return sent, s.err
}

func (s *firstStream) Write(p []byte) (int, error) {
	if n, err := s.start(p); err != nil || n != 0 || len(p) == 0 {
		return n, err
	}
	return s.stream.Write(p)
}

func (s *firstStream) Read(p []byte) (int, error) {
	if _, err := s.start(nil); err != nil {
		return 0, err
	}
	return s.stream.Read(p)
}

func (s *firstStream) CloseWrite() error {
	if _, err := s.start(nil); err != nil {
		return err
	}
	return s.stream.CloseWrite()
}
