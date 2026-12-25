package dnswire

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"testing"
	"time"
)

func streamAsk(id uint16, name string) []byte {
	q := []byte{byte(id >> 8), byte(id), 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, byte(len(name))}
	return append(append(q, name...), 4, 't', 'e', 's', 't', 0, 0, 1, 0, 1)
}

func streamReply(q []byte, last byte) []byte {
	r := bytes.Clone(q)
	r[2], r[3], r[7] = r[2]|0x80, 0x80, 1
	return append(r, 0xc0, 12, 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, 203, 0, 113, last)
}

func readFrame(t *testing.T, c net.Conn) []byte {
	t.Helper()
	var size [2]byte
	if _, err := io.ReadFull(c, size[:]); err != nil {
		t.Error(err)
		return nil
	}
	q := make([]byte, binary.BigEndian.Uint16(size[:]))
	if _, err := io.ReadFull(c, q); err != nil {
		t.Error(err)
	}
	return q
}

func writeFrame(c net.Conn, m []byte) {
	_, _ = c.Write(append(binary.BigEndian.AppendUint16(nil, uint16(len(m))), m...))
}

type streamResult struct {
	reply []byte
	err   error
}

func startAsk(ctx context.Context, s *Stream, q []byte) <-chan streamResult {
	out := make(chan streamResult, 1)
	go func() { reply, err := s.Exchange(ctx, q); out <- streamResult{reply, err} }()
	return out
}

// Two callers use the same ID, the answers come back in the other order, and each gets its own.
func TestStreamKeepsAnswersApart(t *testing.T) {
	near, far := net.Pipe()
	s := NewStream(near, time.Minute, nil)
	defer s.end(false)
	ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
	defer cancel()
	a, b := streamAsk(7, "a"), streamAsk(7, "b")
	first := startAsk(ctx, s, a)
	qa := readFrame(t, far)
	second := startAsk(ctx, s, b)
	qb := readFrame(t, far)
	if bytes.Equal(qa[:2], qb[:2]) {
		t.Fatal("two waiting queries share an ID")
	}
	writeFrame(far, streamReply(qb, 2))
	writeFrame(far, streamReply(qa, 1))
	if r := <-second; r.err != nil || !bytes.Equal(r.reply, streamReply(b, 2)) {
		t.Fatalf("%x %v", r.reply, r.err)
	}
	if r := <-first; r.err != nil || !bytes.Equal(r.reply, streamReply(a, 1)) {
		t.Fatalf("%x %v", r.reply, r.err)
	}

	// An answer to another question is no answer, and the connection goes on.
	wrong := startAsk(ctx, s, a)
	q := readFrame(t, far)
	other := streamAsk(binary.BigEndian.Uint16(q), "z")
	writeFrame(far, streamReply(other, 9))
	if r := <-wrong; r.err == nil || errors.Is(r.err, ErrEnded) {
		t.Fatalf("%x %v", r.reply, r.err)
	}

	// The answer to a query its caller gave up belongs to nobody.
	short, stop := context.WithCancel(ctx)
	gone := startAsk(short, s, a)
	q = readFrame(t, far)
	stop()
	if r := <-gone; !errors.Is(r.err, context.Canceled) {
		t.Fatal(r.err)
	}
	next := startAsk(ctx, s, b)
	qn := readFrame(t, far)
	writeFrame(far, streamReply(q, 5))
	writeFrame(far, streamReply(qn, 6))
	if r := <-next; r.err != nil || !bytes.Equal(r.reply, streamReply(b, 6)) {
		t.Fatalf("%x %v", r.reply, r.err)
	}
}

func TestStreamTellsHowItEnded(t *testing.T) {
	for name, tc := range map[string]struct {
		answers, waiting int
		refused          bool
	}{
		"idle":                    {1, 0, false},
		"before the first answer": {0, 1, false},
		"after a single answer":   {1, 1, true},
		"after several":           {3, 1, false}, // it takes more than one query, and has its limits
	} {
		near, far := net.Pipe()
		ended := make(chan bool, 1)
		s := NewStream(near, time.Minute, func(refused bool) { ended <- refused })
		ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
		for range tc.answers {
			r := startAsk(ctx, s, streamAsk(1, "a"))
			writeFrame(far, streamReply(readFrame(t, far), 1))
			if got := <-r; got.err != nil {
				t.Fatal(got.err)
			}
		}
		var left <-chan streamResult
		if tc.waiting > 0 {
			left = startAsk(ctx, s, streamAsk(1, "b"))
			readFrame(t, far)
		}
		_ = far.Close()
		if got := <-ended; got != tc.refused {
			t.Errorf("%s: refused=%t", name, got)
		}
		if left != nil {
			if r := <-left; !errors.Is(r.err, ErrEnded) {
				t.Errorf("%s: %v", name, r.err)
			}
		}
		if _, err := s.Exchange(ctx, streamAsk(1, "c")); !errors.Is(err, ErrEnded) || !s.Over() {
			t.Errorf("%s: an ended stream took a query: %v", name, err)
		}
		cancel()
	}
}
