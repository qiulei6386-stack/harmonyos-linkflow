package engine

import (
	"errors"
	"io"
	"sync/atomic"
	"syscall"
	"testing"
	"time"
)

// A backend may close its last flow synchronously while unwinding a failed
// start. The TUN pump may also discover a dead descriptor before Start returns.
type startupCallbackBackend struct {
	mode  string
	last  StartParams
	stops atomic.Int32
}

func (b *startupCallbackBackend) IsLinked() bool { return true }
func (b *startupCallbackBackend) Start(params StartParams) (Instance, error) {
	b.last = params
	instance := &startupCallbackInstance{fakeInstance: &fakeInstance{owner: &fakeBackend{}}, backend: b, params: params}
	switch b.mode {
	case "close":
		params.OnConnectionClosed(0)
		return nil, errors.New("synthetic startup error")
	case "fatal":
		params.OnTunFatal(syscall.EBADF)
		params.OnTunFatal(io.EOF)
	case "partial":
		return instance, errors.New("synthetic partial start")
	}
	return instance, nil
}

type startupCallbackInstance struct {
	*fakeInstance
	backend *startupCallbackBackend
	params  StartParams
}

func (i *startupCallbackInstance) Stop() error {
	i.backend.stops.Add(1)
	i.params.OnConnectionClosed(0)
	return nil
}

func TestStartupCallbacksReleaseAndAllowRecovery(t *testing.T) {
	for _, mode := range []string{"close", "fatal", "partial"} {
		t.Run(mode, func(t *testing.T) {
			restorePowerAfter(t)
			b := &startupCallbackBackend{mode: mode}
			c := NewController(b)
			args := StartParams{TunFd: 83, ConfigJSON: validTestConfig}
			done := make(chan ActionResult, 1)
			go func() { done <- c.Start(args) }()
			var result ActionResult
			select {
			case result = <-done:
			case <-time.After(time.Second):
				t.Fatal("Start blocked on its own backend callback")
			}
			if result.OK || result.Running || result.TunFd != -1 || c.Status().Running {
				t.Fatal("unusable start was published as running")
			}
			m := c.Metrics()
			if m.StartFailureCount != 1 || m.StartCount != 0 {
				t.Fatal("failed attempt counted as a successful session")
			}
			if mode == "fatal" && (result.ErrorCode != ErrTunIoExited || m.LastExitCause != TunExitDescriptor) {
				t.Fatal("first startup exit was lost")
			}
			if mode != "close" && b.stops.Load() != 1 {
				t.Fatal("partial backend has not been stopped exactly once")
			}

			stale := b.last
			b.mode = ""
			r := c.Start(args)
			defer c.Stop()
			stale.OnConnectionClosed(0)
			stale.OnTunFatal(io.EOF)
			if !r.OK || !c.Status().Running || r.SessionID != 2 || c.Metrics().LastExitCause != "" {
				t.Fatal("failed attempt affected the new session")
			}
		})
	}
}
