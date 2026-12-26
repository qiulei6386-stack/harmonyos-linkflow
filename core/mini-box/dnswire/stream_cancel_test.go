package dnswire

import (
	"bytes"
	"context"
	"errors"
	"net"
	"os"
	"testing"
	"time"
)

// Cancel just before the second query is about to write. Simulate an
// expired socket deadline if the client tries to send that stale query.
type cancelAtDeadline struct {
	net.Conn
	cancel        context.CancelFunc
	turns, writes int // only the current holder of Stream.turn accesses these
}

func (c *cancelAtDeadline) SetWriteDeadline(at time.Time) error {
	c.turns++
	if c.turns == 2 {
		c.cancel()
	}
	return c.Conn.SetWriteDeadline(at)
}

func (c *cancelAtDeadline) Write(b []byte) (int, error) {
	c.writes++
	if c.turns == 2 {
		return 0, os.ErrDeadlineExceeded
	}
	return c.Conn.Write(b)
}

func TestStreamCanceledBeforeWriteKeepsSiblings(t *testing.T) {
	ctx, cancel := context.WithTimeout(t.Context(), 3*time.Second)
	defer cancel()
	child, stop := context.WithCancel(ctx)
	defer stop()
	near, far := net.Pipe()
	defer far.Close()
	far.SetDeadline(time.Now().Add(3 * time.Second))
	c := &cancelAtDeadline{Conn: near, cancel: stop}
	s := NewStream(c, time.Minute, nil)
	defer s.end(false)
	a := streamAsk(1, "held")
	first := startAsk(ctx, s, a)
	q := readFrame(t, far)
	_, err := s.Exchange(child, streamAsk(2, "stale"))
	if !errors.Is(err, context.Canceled) || s.Over() || c.writes != 1 {
		t.Fatalf("cancel affected shared stream: err=%v over=%v writes=%d", err, s.Over(), c.writes)
	}
	writeFrame(far, streamReply(q, 1))
	if got := <-first; got.err != nil || !bytes.Equal(got.reply, streamReply(a, 1)) {
		t.Fatal("held sibling lost")
	}
	b := streamAsk(3, "next")
	third := startAsk(ctx, s, b)
	writeFrame(far, streamReply(readFrame(t, far), 3))
	if got := <-third; got.err != nil || !bytes.Equal(got.reply, streamReply(b, 3)) || c.writes != 2 {
		t.Fatal("stream unavailable for next query")
	}
}

// The reader may release an ID before its canceled caller wakes up. After
// wraparound, that caller must not remove another query from the table.
func TestStreamForgetKeepsReusedID(t *testing.T) {
	old, next := new(streamQuery), new(streamQuery)
	s := &Stream{waiting: map[uint16]*streamQuery{3: next}}
	s.forget(3, old)
	if s.waiting[3] != next {
		t.Fatal("late cancellation stole a reused ID")
	}
}
