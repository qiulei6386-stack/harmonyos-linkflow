//go:build singbox

package engine

import (
	"errors"
	"io"
	"os"
	"syscall"
	"testing"
	"time"
)

// A real mini backend reads from a pipe. Delay only delivery of its fatal
// report to the controller, so Metrics is guaranteed to observe the exit first.
// No real TUN, node or network traffic is used.
func TestMiniExitCauseSurvivesMetricsFirst(t *testing.T) {
	for _, tc := range []struct {
		name string
		err  error
		want string
	}{
		{"readEOF", io.EOF, TunExitEOF},
		{"injectedBadFD", syscall.EBADF, TunExitDescriptor},
	} {
		t.Run(tc.name, func(t *testing.T) {
			miniTestProtector(t, func(int) int32 { return -1 })
			r, w, err := os.Pipe()
			if err != nil {
				t.Fatal(err)
			}
			defer r.Close()
			defer w.Close()
			// Asked for once, before the start: Fd makes the descriptor blocking again, for the backend's copy too,
			// and Stop would then wait for a read that never ends.
			fd := int(r.Fd())
			c := NewController(&fakeBackend{linked: true})
			reported := make(chan error, 1)
			// Hold the notification in a channel while a normal host sample runs.
			inst, err := startMiniBackend(StartParams{
				TunFd: fd, OnTunFatal: func(e error) { reported <- e },
			}, testMiniBackendSpec())
			if err != nil {
				t.Fatal(err)
			}
			m := inst.(*miniInstance)
			defer m.Stop()
			c.instance, c.running, c.tunChannelAlive, c.sessionID, c.tunFd = m, true, true, 1, fd
			if tc.err == io.EOF {
				if err := w.Close(); err != nil {
					t.Fatal(err)
				}
			} else {
				m.fail(tc.err)
			}
			select {
			case actual := <-reported:
				if !errors.Is(actual, tc.err) {
					t.Fatalf("unexpected low-level fault %v", actual)
				}
				first := c.Metrics()
				c.ReportTunFatal(1, actual)
				last := c.Metrics()
				if first.Running || last.Running || first.LastExitCause != tc.want || last.LastExitCause != tc.want {
					t.Fatalf("expected %q; first sample=%q, after real callback=%q", tc.want, first.LastExitCause, last.LastExitCause)
				}
			case <-time.After(3 * time.Second):
				t.Fatal("missing backend exit")
			}
		})
	}
}
