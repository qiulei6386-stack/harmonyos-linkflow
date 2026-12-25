package engine

import (
	"errors"
	"sync"
	"time"
)

// miniTailQuiet is how long a reply may pause once the client has finished sending.
const miniTailQuiet = 5 * time.Second

// miniTailStream is a stream of a protocol that cannot tell the node when the client has finished sending (Hysteria2,
// TUIC, AnyTLS, VLESS over REALITY, Vision, and anything inside a WebSocket). The node keeps such a flow open, so the relay
// waits up to 30 seconds for a reply that mostly is not coming: the client has closed. Meanwhile the flow holds its
// connection, and QUIC keeps that alive. When it ends at last, the radio has to be switched on again for that alone. Here a
// reply that has begun, or begins in time, still arrives in full, and a quiet flow ends after miniTailQuiet.
type miniTailStream struct {
	*miniVLESSStream

	mu    sync.Mutex
	over  bool      // the client has finished sending
	until time.Time // the caller's own read deadline
}

func (s *miniTailStream) CloseWrite() error {
	err := s.miniVLESSStream.CloseWrite()
	if errors.Is(err, errors.ErrUnsupported) {
		s.mu.Lock()
		defer s.mu.Unlock()
		s.over = true
		_ = s.applyLocked()
	}
	return err
}

func (s *miniTailStream) Read(p []byte) (int, error) {
	n, err := s.miniVLESSStream.Read(p)
	if n > 0 {
		s.mu.Lock()
		defer s.mu.Unlock()
		if s.over {
			_ = s.applyLocked()
		}
	}
	return n, err
}

func (s *miniTailStream) SetReadDeadline(t time.Time) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.until = t
	return s.applyLocked()
}

func (s *miniTailStream) SetDeadline(t time.Time) error {
	return errors.Join(s.SetWriteDeadline(t), s.SetReadDeadline(t))
}

func (s *miniTailStream) applyLocked() error {
	deadline := s.until
	if s.over {
		if quiet := time.Now().Add(miniTailQuiet); deadline.IsZero() || quiet.Before(deadline) {
			deadline = quiet
		}
	}
	return s.miniVLESSStream.SetReadDeadline(deadline)
}
