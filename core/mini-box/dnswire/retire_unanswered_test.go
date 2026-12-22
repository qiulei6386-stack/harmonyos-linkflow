//go:build go1.25

package dnswire

import (
	"context"
	"errors"
	"net"
	"testing"
	"testing/synctest"
	"time"
)

func TestSilentRetirementDrainsEarlierQueries(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		near, far := net.Pipe()
		defer far.Close()
		done := make(chan bool, 1)
		s := NewStream(near, time.Minute, func(refused bool) { done <- refused })
		ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
		defer cancel()
		slow := startAsk(ctx, s, streamAsk(3, "peer"))
		query := readFrame(t, far)
		s.RetireUnanswered()
		if !s.Over() {
			t.Fatal("retiring stream still accepting queries")
		}
		if _, err := s.Exchange(ctx, streamAsk(5, "new")); !errors.Is(err, ErrEnded) {
			t.Fatal(err)
		}
		writeFrame(far, streamReply(query, 1))
		if answer := <-slow; answer.err != nil || len(answer.reply) == 0 {
			t.Fatal("pending query lost")
		}
		select {
		case refused := <-done:
			if refused {
				t.Fatal("marked as non-sharing")
			}
		case <-time.After(time.Second):
			t.Fatal("stream not released")
		}
	})
}
