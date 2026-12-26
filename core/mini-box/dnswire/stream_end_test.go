//go:build go1.25

package dnswire

import (
	"bytes"
	"context"
	"errors"
	"net"
	"testing"
	"testing/synctest"
	"time"
)

// heldConn has read an answer but does not hand it over before release.
type heldConn struct {
	net.Conn
	release chan struct{}
}

func (c heldConn) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	if n > 2 {
		<-c.release
	}
	return n, err
}

// A resolver that answers one query for each connection closes it while the next query is being written. That write
// can fail before the answer has been looked at. The answer still counts, and so does the way the connection ended.
func TestStreamTakesTheAnswerBeforeAFailedWrite(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		near, far := net.Pipe()
		conn := heldConn{near, make(chan struct{})}
		ended := make(chan bool, 1)
		s := NewStream(conn, time.Minute, func(refused bool) { ended <- refused })
		ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
		defer cancel()
		a := streamAsk(1, "a")
		first := startAsk(ctx, s, a)
		asked := readFrame(t, far)
		second := startAsk(ctx, s, streamAsk(1, "b"))
		synctest.Wait() // it is being written, and nobody reads it
		writeFrame(far, streamReply(asked, 1))
		_ = far.Close()
		synctest.Wait() // the write has failed
		close(conn.release)
		if r := <-first; r.err != nil || !bytes.Equal(r.reply, streamReply(a, 1)) {
			t.Errorf("the answer that was already here: %x %v", r.reply, r.err)
		}
		if r := <-second; !errors.Is(r.err, ErrEnded) {
			t.Errorf("the query that was not sent: %v", r.err)
		}
		if !<-ended {
			t.Error("the resolver closed the connection in the middle of its work, and that was not reported")
		}
	})
}

type deafConn struct{ net.Conn }

func (deafConn) Write([]byte) (int, error) { return 0, errors.New("broken pipe") }

// A connection that takes nothing and never says that it is over does not keep its queries.
func TestStreamThatCannotWriteEndsSoon(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		near, far := net.Pipe()
		defer far.Close()
		s := NewStream(deafConn{near}, time.Minute, nil)
		ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
		defer cancel()
		start := time.Now()
		if _, err := s.Exchange(ctx, streamAsk(1, "a")); !errors.Is(err, ErrEnded) || !s.Over() {
			t.Fatal(err)
		}
		if took := time.Since(start); took > 100*time.Millisecond {
			t.Fatalf("ended after %v", took)
		}
	})
}

type closedConn struct {
	net.Conn
	gone chan struct{}
}

func (c closedConn) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	select {
	case <-c.gone:
		return n, net.ErrClosed
	default:
		return n, err
	}
}

// A connection that is closed on this side in the middle of its work is not one the resolver refused to share.
func TestStreamClosedOnThisSideIsNoRefusal(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		near, far := net.Pipe()
		conn := closedConn{near, make(chan struct{})}
		ended := make(chan bool, 1)
		s := NewStream(conn, time.Minute, func(refused bool) { ended <- refused })
		ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
		defer cancel()
		first := startAsk(ctx, s, streamAsk(1, "a"))
		writeFrame(far, streamReply(readFrame(t, far), 1))
		if r := <-first; r.err != nil {
			t.Fatal(r.err)
		}
		second := startAsk(ctx, s, streamAsk(1, "b"))
		readFrame(t, far)
		close(conn.gone)
		_ = near.Close()
		if r := <-second; !errors.Is(r.err, ErrEnded) {
			t.Errorf("the query under way: %v", r.err)
		}
		if <-ended {
			t.Error("counted as the resolver's refusal")
		}
	})
}

// A reused stream may be waiting for a local writer, not for a resolver.
// A query which was never written must not tear down its siblings.
func TestStreamQueuedPatienceDoesNotEndSiblings(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		near, far := net.Pipe()
		defer far.Close()
		s := NewStream(near, time.Minute, nil)
		defer s.end(false)
		ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
		defer cancel()
		// Two fresh requests. The second reply stays pending.
		warm := startAsk(ctx, s, streamAsk(1, "warm"))
		q := readFrame(t, far)
		a := streamAsk(2, "held")
		held := startAsk(ctx, s, a)
		qa := readFrame(t, far)
		writeFrame(far, streamReply(q, 1))
		if r := <-warm; r.err != nil {
			t.Fatal(r.err)
		}
		// Occupy the write slot longer than the reuse limit.
		s.turn <- struct{}{}
		_, err := s.Exchange(ctx, streamAsk(3, "queued"))
		<-s.turn
		if !errors.Is(err, ErrEnded) || s.Over() {
			t.Fatalf("queued timeout: err=%v over=%v", err, s.Over())
		}
		writeFrame(far, streamReply(qa, 2))
		if r := <-held; r.err != nil || !bytes.Equal(r.reply, streamReply(a, 2)) {
			t.Fatal("pending request was lost")
		}
	})
}

// A query queued for 1490 ms still gets the full reply interval after
// writing. The caller's own deadline can be shorter than either interval.
func TestStreamQueuedReplyBudget(t *testing.T) {
	for _, mode := range []string{"answered", "short-deadline", "silent"} {
		t.Run(mode, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				near, far := net.Pipe()
				defer far.Close()
				s := NewStream(near, time.Minute, nil)
				defer s.end(false)
				ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
				defer cancel()
				warm := startAsk(ctx, s, streamAsk(1, "warm"))
				q := readFrame(t, far)
				a := streamAsk(2, "held")
				held := startAsk(ctx, s, a)
				qa := readFrame(t, far)
				writeFrame(far, streamReply(q, 1))
				if r := <-warm; r.err != nil {
					t.Fatal(r.err)
				}

				s.turn <- struct{}{}
				budget := 4 * time.Second
				if mode == "short-deadline" {
					budget = streamPatience + 5*time.Millisecond
				}
				start := time.Now()
				child, stop := context.WithTimeout(ctx, budget)
				defer stop()
				b := streamAsk(3, "queued")
				queued := startAsk(child, s, b)
				synctest.Wait()
				time.Sleep(streamPatience - 10*time.Millisecond)
				<-s.turn
				qb := readFrame(t, far)
				synctest.Wait()
				wrote := time.Now()
				if mode == "silent" {
					r := <-queued
					if !errors.Is(r.err, ErrEnded) || !s.Over() || time.Since(wrote) != streamPatience {
						t.Fatalf("silence ended after %v from write, err=%v", time.Since(wrote), r.err)
					}
					if r := <-held; !errors.Is(r.err, ErrEnded) {
						t.Fatal("silent stream retained another query")
					}
					return
				}
				if mode == "short-deadline" {
					if r := <-queued; !errors.Is(r.err, context.DeadlineExceeded) || time.Since(start) != budget || s.Over() {
						t.Fatalf("caller deadline: elapsed=%v err=%v over=%v", time.Since(start), r.err, s.Over())
					}
				} else {
					time.Sleep(20 * time.Millisecond)
					synctest.Wait()
					if s.Over() {
						t.Fatal("healthy stream ended while waiting 20 ms after local queueing")
					}
					writeFrame(far, streamReply(qb, 3))
					if r := <-queued; r.err != nil || !bytes.Equal(r.reply, streamReply(b, 3)) {
						t.Fatal("queued reply lost")
					}
				}
				writeFrame(far, streamReply(qa, 2))
				if r := <-held; r.err != nil || !bytes.Equal(r.reply, streamReply(a, 2)) {
					t.Fatal("pending reply lost")
				}
			})
		})
	}
}
