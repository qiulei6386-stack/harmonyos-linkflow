//go:build singbox

package engine

import (
	"context"
	"errors"
	"net"
	"sync"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	minibox "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
)

// Models a transport waiting to send its closing message on a lost network.
// Only aborting the underlying path or explicitly releasing the test unblocks it.
type heldTransport struct {
	net.Conn
	closing        chan struct{}
	unblock        chan struct{}
	once           sync.Once
	aborts, closes atomic.Int32
}

func (h *heldTransport) release() { h.once.Do(func() { close(h.unblock) }) }
func (h *heldTransport) Close() error {
	if h.closes.Add(1) == 1 {
		close(h.closing)
	}
	<-h.unblock
	return h.Conn.Close()
}
func (h *heldTransport) Abort() error {
	h.aborts.Add(1)
	h.release()
	return h.Conn.Close()
}

func TestMiniRetireInterruptsGracefulClose(t *testing.T) {
	for _, network := range []string{"tcp", "udp"} {
		t.Run(network, func(t *testing.T) {
			local, peer := net.Pipe()
			defer peer.Close()
			adapter := &heldTransport{Conn: local, closing: make(chan struct{}), unblock: make(chan struct{})}
			m := &miniInstance{registry: NewConnectionRegistry(DefaultHalfCloseLinger), online: true}
			m.alive.Store(true)
			var callbacks atomic.Int32
			m.registry.SetOnEntryClosed(func(n int64) { callbacks.Add(1) })
			dial := m.track(func(context.Context, string, string) (net.Conn, error) { return adapter, nil })
			e, err := minibox.Open(minibox.Config{Default: policy.Proxy}, minibox.Outbounds{Proxy: dial})
			if err != nil {
				t.Fatal(err)
			}
			m.engine = e
			defer e.Close()
			defer adapter.release()
			conn, err := e.DialContext(context.Background(), network, "192.0.2.1:443")
			if err != nil {
				t.Fatal(err)
			}
			graceful := make(chan error, 1)
			go func() { graceful <- conn.Close() }()
			select {
			case <-adapter.closing:
			case <-time.After(time.Second):
				t.Fatal("normal close never started")
			}
			reset := make(chan error, 1)
			go func() { _, _, err := m.ApplyNetworkUpdate(NetworkUpdate{Available: false}); reset <- err }()
			blocked := false
			select {
			case err = <-reset:
			case <-time.After(500 * time.Millisecond):
				blocked = true
				adapter.release()
				err = <-reset
			}
			<-graceful
			s := m.registry.Snapshot()
			t.Logf("blocked=%v aborts=%d closes=%d callbacks=%d active=%d", blocked, adapter.aborts.Load(), adapter.closes.Load(), callbacks.Load(), s.ActiveTotal)
			if blocked || err != nil || adapter.aborts.Load() != 1 || adapter.closes.Load() != 1 || callbacks.Load() != 1 || s.ActiveTotal != 0 || s.Stream.ClosedOffline+s.Packet.ClosedOffline != 1 || e.Stats().Active != 0 {
				t.Fatalf("retirement failed: %v", err)
			}
		})
	}
}

func TestMiniRetireLateDialDoesNotWaitForShutdown(t *testing.T) {
	local, peer := net.Pipe()
	defer peer.Close()
	adapter := &heldTransport{Conn: local, closing: make(chan struct{}), unblock: make(chan struct{})}
	m := &miniInstance{registry: NewConnectionRegistry(DefaultHalfCloseLinger)}
	entered := make(chan struct{})
	dial := m.track(func(ctx context.Context, _ string, _ string) (net.Conn, error) {
		close(entered)
		<-ctx.Done()
		return adapter, nil
	})
	e, err := minibox.Open(minibox.Config{Default: policy.Proxy}, minibox.Outbounds{Proxy: dial})
	if err != nil {
		t.Fatal(err)
	}
	defer e.Close()
	defer adapter.release()
	outcome := make(chan error, 1)
	go func() { _, dialErr := e.DialContext(context.Background(), "tcp", "192.0.2.1:443"); outcome <- dialErr }()
	select {
	case <-entered:
	case <-time.After(time.Second):
		t.Fatal("dial not entered")
	}
	if err = e.UpdateNetwork("next", true); err != nil {
		t.Fatal(err)
	}
	select {
	case <-adapter.closing:
		adapter.release()
		<-outcome
		t.Fatal("late adapter attempted graceful shutdown on a retired path")
	case err = <-outcome:
	case <-time.After(time.Second):
		t.Fatal("late adapter was not interrupted")
	}
	if !errors.Is(err, minibox.ErrChanged) || adapter.aborts.Load() != 1 || adapter.closes.Load() != 0 || m.registry.Snapshot().ActiveTotal != 0 || e.Stats().Pending != 0 {
		t.Fatalf("late cleanup %v", err)
	}
}

func TestMiniRetireOrdinaryCloseRemainsGraceful(t *testing.T) {
	local, peer := net.Pipe()
	defer peer.Close()
	adapter := &heldTransport{Conn: local, closing: make(chan struct{}), unblock: make(chan struct{})}
	adapter.release()
	m := &miniInstance{registry: NewConnectionRegistry(DefaultHalfCloseLinger)}
	dial := m.track(func(context.Context, string, string) (net.Conn, error) { return adapter, nil })
	c, err := dial(context.Background(), "tcp", "192.0.2.1:443")
	if err != nil {
		t.Fatal(err)
	}
	if err = c.Close(); err != nil || adapter.aborts.Load() != 0 || adapter.closes.Load() != 1 || m.registry.Snapshot().Stream.ClosedNormal != 1 {
		t.Fatal("normal shutdown changed")
	}
	plain := m.track(func(context.Context, string, string) (net.Conn, error) { return peer, nil })
	other, err := plain(context.Background(), "tcp", "192.0.2.1:443")
	if err != nil {
		t.Fatal(err)
	}
	defer other.Close()
	// The existing mini_abort adapter must fall back to Close on plain sockets.
	if err := other.(interface{ Abort() error }).Abort(); err != nil || m.registry.Snapshot().ActiveTotal != 0 {
		t.Fatal("plain socket not retired")
	}
}

// The core already knows the new stack cannot be built. A queued callback
// (e.g. a reader waiting for shutdown) must not keep the UI connected.
func TestMiniRetireRebuildFailureBeforeCallback(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return -1 })
	pair, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer syscall.Close(pair[0])
	defer syscall.Close(pair[1])
	c := NewController(&fakeBackend{linked: true})
	delayed, notified := make(chan struct{}), make(chan struct{})
	inst, err := startMiniInstance(StartParams{TunFd: pair[0], OnTunFatal: func(err error) { <-delayed; c.ReportTunFatal(1, err); close(notified) }}, routedMiniSpec(t, testPlan()), miniFakeOutbounds(make(chan miniDial, 2)), nil)
	if err != nil {
		t.Fatal(err)
	}
	m := inst.(*miniInstance)
	m.networkMu.Lock()
	m.mtu = 1 // next stack construction must fail; existing stack is still valid
	m.networkMu.Unlock()
	c.mu.Lock()
	c.instance, c.sessionID, c.tunFd, c.running, c.tunChannelAlive = m, 1, pair[0], true, true
	c.mu.Unlock()
	defer c.Stop()
	res := c.NotifyNetworkChange("WIFI", 17, true)
	st := c.Status()
	close(delayed)
	select {
	case <-notified:
	case <-time.After(time.Second):
		t.Fatal("expected fatal notification")
	}
	if res.OK || res.Running || res.TunFd != -1 || res.ErrorCode != ErrTunIoExited || st.Running || st.TunFd != -1 || st.TunChannelAlive {
		t.Fatalf("rebuild failed but ack ok=%v running=%v state=%v", res.OK, res.Running, st.Running)
	}
}
