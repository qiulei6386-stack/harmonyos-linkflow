package engine

import (
	"io"
	"os"
	"syscall"
	"testing"
	"time"
)

func TestTunWriteFaultGrace(t *testing.T) {
	start := time.Unix(1800000000, 0)
	at := func(s int) time.Time { return start.Add(time.Duration(s) * time.Second) }
	var f tunWriteFault
	for _, step := range []struct {
		second int
		err    error // nil is a successful write
		drop   bool
	}{
		{0, syscall.EIO, true}, {29, syscall.EIO, true},
		{30, syscall.EIO, false}, // writes have failed for the whole grace period
		{31, nil, false},         // the interface is up again
		{40, syscall.EIO, true}, {69, syscall.EIO, true}, {70, syscall.EIO, false},
	} {
		if step.err == nil {
			f.ok()
			continue
		}
		if got := f.drop(step.err, at(step.second)); got != step.drop {
			t.Fatalf("second %d: drop=%t, want %t", step.second, got, step.drop)
		}
	}
	// Temporary errors and one oversized packet never end a session; a dead descriptor always does, at once.
	for _, err := range []error{syscall.ENOBUFS, syscall.EAGAIN, syscall.EINTR, syscall.EMSGSIZE} {
		if f = (tunWriteFault{}); !f.drop(err, at(0)) || !f.drop(err, at(9000)) {
			t.Errorf("%v ended the session", err)
		}
	}
	for _, err := range []error{syscall.EBADF, os.ErrClosed, io.EOF, syscall.ENODEV} {
		if f = (tunWriteFault{}); f.drop(err, at(0)) {
			t.Errorf("%v was dropped", err)
		}
	}
}
