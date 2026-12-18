package engine

import (
	"encoding/json"
	"io"
	"net"
	"runtime"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

// simDuplexStream models sing-box's gVisor inbound gTCPConn + outbound remoteConn pair
// with two copy goroutines (upload: inbound->outbound, download: outbound->inbound)
// and half-close semantics (remote EOF -> inbound.CloseWrite() -> download exits while
// upload stays blocked reading inbound with no deadline, matching route/conn.go).
type simDuplexStream struct {
	inboundLocal   net.Conn
	inboundPeer    net.Conn
	outboundLocal  net.Conn
	outboundPeer   net.Conn
	entry          *TrackedEntry
	txCounter      *atomic.Int64
	inboundClosed  atomic.Bool
	closeCalls     atomic.Int32
	done           atomic.Bool
	uploadExited   chan struct{}
	downloadExited chan struct{}
}

func startSimDuplexStream(reg *ConnectionRegistry) *simDuplexStream {
	inLocal, inPeer := net.Pipe()
	outLocal, outPeer := net.Pipe()
	s := &simDuplexStream{
		inboundLocal:   inLocal,
		inboundPeer:    inPeer,
		outboundLocal:  outLocal,
		outboundPeer:   outPeer,
		txCounter:      &atomic.Int64{},
		uploadExited:   make(chan struct{}),
		downloadExited: make(chan struct{}),
	}
	entry := reg.Register(ConnKindStream, s.txCounter, nil)
	s.entry = entry
	entry.AttachCloseFn(func() {
		s.closeInbound()
	})

	// Upload goroutine: inboundLocal -> outboundLocal (mirrors ConnectionManager.connectionCopy direction=false)
	go func() {
		defer close(s.uploadExited)
		buf := make([]byte, 1024)
		for {
			n, err := s.inboundLocal.Read(buf)
			if n > 0 {
				s.txCounter.Add(int64(n))
				if _, wErr := s.outboundLocal.Write(buf[:n]); wErr != nil {
					err = wErr
					break
				}
			}
			if err != nil {
				if err != io.EOF {
					s.closeInbound()
					_ = s.outboundLocal.Close()
				}
				break
			}
		}
		if s.done.Swap(true) {
			s.closeInbound()
			_ = s.outboundLocal.Close()
		}
	}()

	// Download goroutine: outboundLocal -> inboundLocal (mirrors ConnectionManager.connectionCopy direction=true)
	go func() {
		defer close(s.downloadExited)
		buf := make([]byte, 1024)
		for {
			n, err := s.outboundLocal.Read(buf)
			if n > 0 {
				if _, wErr := s.inboundLocal.Write(buf[:n]); wErr != nil {
					err = wErr
					break
				}
			}
			if err != nil {
				if err == io.EOF {
					// Clean server FIN -> half-close inbound write side WITHOUT closing inbound read side!
					s.entry.MarkHalfClosed()
				} else {
					s.closeInbound()
					_ = s.outboundLocal.Close()
				}
				break
			}
		}
		if s.done.Swap(true) {
			s.closeInbound()
			_ = s.outboundLocal.Close()
		}
	}()

	return s
}

func (s *simDuplexStream) closeInbound() {
	if s.inboundClosed.Swap(true) {
		return
	}
	s.closeCalls.Add(1)
	s.entry.RecordClosed(CloseReasonNormal)
	_ = s.inboundLocal.SetDeadline(time.Now())
	_ = s.inboundLocal.Close()
}

// triggerRemoteCleanFIN simulates the remote server sending TCP FIN (outbound EOF)
// while the local browser leaves its side half-closed (no FIN sent on inboundPeer).
func (s *simDuplexStream) triggerRemoteCleanFIN(t *testing.T) {
	t.Helper()
	_ = s.outboundPeer.Close()
	select {
	case <-s.downloadExited:
	case <-time.After(2 * time.Second):
		t.Fatal("download goroutine did not exit after remote FIN")
	}
}

// closeOutboundOnly mirrors sing-box ConnectionManager.CloseAll() closing ONLY
// the outbound OS socket without touching the inbound gVisor endpoint.
func (s *simDuplexStream) closeOutboundOnly() {
	_ = s.outboundLocal.Close()
}

func (s *simDuplexStream) waitAllExited(t *testing.T) {
	t.Helper()
	deadline := time.After(2 * time.Second)
	select {
	case <-s.uploadExited:
	case <-deadline:
		t.Fatal("upload goroutine leaked and did not exit")
	}
	select {
	case <-s.downloadExited:
	case <-deadline:
		t.Fatal("download goroutine leaked and did not exit")
	}
	_ = s.inboundPeer.Close()
	_ = s.outboundPeer.Close()
}

// simPacketConn models a TUN UDP NAT session with a reader goroutine blocked on a channel.
type simPacketConn struct {
	entry      *TrackedEntry
	doneCh     chan struct{}
	closeOnce  sync.Once
	closeCalls atomic.Int32
	exited     chan struct{}
}

func startSimPacketConn(reg *ConnectionRegistry) *simPacketConn {
	p := &simPacketConn{
		doneCh: make(chan struct{}),
		exited: make(chan struct{}),
	}
	entry := reg.Register(ConnKindPacket, nil, nil)
	p.entry = entry
	entry.AttachCloseFn(func() {
		p.Close()
	})
	go func() {
		defer close(p.exited)
		<-p.doneCh
	}()
	return p
}

func (p *simPacketConn) Close() {
	p.closeOnce.Do(func() {
		p.closeCalls.Add(1)
		p.entry.RecordClosed(CloseReasonNormal)
		close(p.doneCh)
	})
}

func (p *simPacketConn) waitExited(t *testing.T) {
	t.Helper()
	select {
	case <-p.exited:
	case <-time.After(2 * time.Second):
		t.Fatal("packet reader goroutine leaked")
	}
}

// simTunFlow models a sing-tun ForwardDispatcher flow with late AttachFlow + CloseFlow.
type simTunFlow struct {
	entry      *TrackedEntry
	closeOnce  sync.Once
	closeCalls atomic.Int32
}

func startSimTunFlow(reg *ConnectionRegistry, attachImmediately bool) *simTunFlow {
	f := &simTunFlow{
		entry: reg.Register(ConnKindFlow, nil, nil),
	}
	if attachImmediately {
		f.Attach()
	}
	return f
}

func (f *simTunFlow) Attach() {
	f.entry.AttachCloseFn(func() {
		f.CloseFlow(CloseReasonReset)
	})
}

func (f *simTunFlow) CloseFlow(reason ConnCloseReason) {
	f.closeOnce.Do(func() {
		f.closeCalls.Add(1)
		f.entry.RecordClosed(reason)
	})
}

func waitForGoroutineSettle(baseline int, maxDelta int, timeout time.Duration) int {
	deadline := time.Now().Add(timeout)
	for {
		runtime.Gosched()
		cur := runtime.NumGoroutine()
		if cur <= baseline+maxDelta || time.Now().After(deadline) {
			return cur
		}
		time.Sleep(10 * time.Millisecond)
	}
}

func TestConnectionLifecycleFixedLoadControlNoSwitch(t *testing.T) {
	reg := NewConnectionRegistry(DefaultHalfCloseLinger)
	baseGo := runtime.NumGoroutine()

	streams := make([]*simDuplexStream, 4)
	packets := make([]*simPacketConn, 2)
	flows := make([]*simTunFlow, 2)
	for i := range streams {
		streams[i] = startSimDuplexStream(reg)
	}
	for i := range packets {
		packets[i] = startSimPacketConn(reg)
	}
	for i := range flows {
		flows[i] = startSimTunFlow(reg, true)
	}

	mid := reg.Snapshot()
	if mid.ActiveTotal != 8 || mid.Stream.Active != 4 || mid.Packet.Active != 2 || mid.Flow.Active != 2 {
		t.Fatalf("unexpected active snapshot during fixed load: %+v", mid)
	}

	// Normal clean teardown without any network switch.
	for _, s := range streams {
		s.closeInbound()
		s.closeOutboundOnly()
		s.waitAllExited(t)
	}
	for _, p := range packets {
		p.Close()
		p.waitExited(t)
	}
	for _, f := range flows {
		f.CloseFlow(CloseReasonNormal)
	}

	end := reg.Snapshot()
	if end.ActiveTotal != 0 || end.Stream.Active != 0 || end.Packet.Active != 0 || end.Flow.Active != 0 {
		t.Fatalf("expected 0 active after normal close, got %+v", end)
	}
	if end.Stream.Created != 4 || end.Stream.Closed != 4 || end.Stream.ClosedNormal != 4 {
		t.Fatalf("stream counters mismatch: %+v", end.Stream)
	}
	if end.Packet.Created != 2 || end.Packet.Closed != 2 || end.Packet.ClosedNormal != 2 {
		t.Fatalf("packet counters mismatch: %+v", end.Packet)
	}
	if end.Flow.Created != 2 || end.Flow.Closed != 2 || end.Flow.ClosedNormal != 2 {
		t.Fatalf("flow counters mismatch: %+v", end.Flow)
	}

	endGo := waitForGoroutineSettle(baseGo, 2, time.Second)
	if endGo > baseGo+2 {
		t.Fatalf("goroutine count did not settle back near baseline: base=%d end=%d", baseGo, endGo)
	}
}

func TestConnectionLifecycleThreeRoundSwitchReclaimsHalfClosedGoroutines(t *testing.T) {
	// Reproduces Round 3's exact failure mode:
	// 3 half-closed TCP streams (remote sent FIN -> download exited -> upload parked on inbound Read)
	// + 1 full-duplex stream per round. Closing ONLY outbound sockets (old behavior) leaves the
	// 3 upload goroutines parked forever (active: 0->3->6, goroutines: +3/round).
	// Closing pre-switch inbound handles via CloseAllBefore reclaims all 3 cleanly every round.
	reg := NewConnectionRegistry(10 * time.Second)
	baseGo := runtime.NumGoroutine()

	for round := 1; round <= 3; round++ {
		halfClosed := make([]*simDuplexStream, 3)
		for i := range halfClosed {
			halfClosed[i] = startSimDuplexStream(reg)
			halfClosed[i].triggerRemoteCleanFIN(t)
		}
		liveDuplex := startSimDuplexStream(reg)

		snapBefore := reg.Snapshot()
		if snapBefore.ActiveTotal != 4 || snapBefore.HalfClosedActive != 3 {
			t.Fatalf("round %d: expected 4 active (3 half-closed), got %+v", round, snapBefore)
		}

		// Simulate OFFLINE transition: cm.CloseAll() closes outbound sockets first,
		// then ConnectionRegistry.CloseAllBefore(cutoffSeq, CloseReasonOffline) tears down inbound endpoints.
		cutoff := reg.CurrentSeq()
		for _, s := range halfClosed {
			s.closeOutboundOnly()
		}
		liveDuplex.closeOutboundOnly()

		// Confirm that WITHOUT inbound teardown, half-closed upload goroutines would still be parked:
		// now trigger our fix.
		reg.CloseAllBefore(cutoff, CloseReasonOffline)

		for _, s := range halfClosed {
			s.waitAllExited(t)
			if s.closeCalls.Load() != 1 {
				t.Fatalf("round %d: expected single-close idempotency (1), got %d", round, s.closeCalls.Load())
			}
		}
		liveDuplex.waitAllExited(t)

		afterOffline := reg.Snapshot()
		if afterOffline.ActiveTotal != 0 || afterOffline.HalfClosedActive != 0 {
			t.Fatalf("round %d: expected 0 active & 0 halfClosed after offline, got %+v", round, afterOffline)
		}

		curGo := waitForGoroutineSettle(baseGo, 2, time.Second)
		if curGo > baseGo+2 {
			t.Fatalf("round %d: goroutines grew across switch (base=%d cur=%d)", round, baseGo, curGo)
		}
	}

	finalSnap := reg.Snapshot()
	if finalSnap.Stream.Created != 12 || finalSnap.Stream.Closed != 12 {
		t.Fatalf("expected 12 created and 12 closed across 3 rounds, got %+v", finalSnap.Stream)
	}
	if finalSnap.Stream.ClosedOffline < 9 {
		t.Fatalf("expected at least 9 streams closed with offline reason, got %+v", finalSnap.Stream)
	}
}

func TestConnectionLifecycleTwelveRoundSwitchStressBoundedResources(t *testing.T) {
	reg := NewConnectionRegistry(10 * time.Second)
	baseGo := runtime.NumGoroutine()

	const rounds = 12
	var postSwitchSurvivor *simDuplexStream
	for round := 1; round <= rounds; round++ {
		if postSwitchSurvivor != nil {
			// Carry survivor from previous round into this round's pre-switch set.
			postSwitchSurvivor = nil
		}

		s1 := startSimDuplexStream(reg)
		s2 := startSimDuplexStream(reg)
		s2.triggerRemoteCleanFIN(t)
		p1 := startSimPacketConn(reg)
		f1 := startSimTunFlow(reg, true)
		fLate := startSimTunFlow(reg, false)

		cutoff := reg.CurrentSeq()

		// Open a brand-new connection AFTER cutoff (simulating concurrent new traffic on new bearer).
		postSwitchSurvivor = startSimDuplexStream(reg)

		// Hard switch closes ONLY pre-switch entries (seq <= cutoff).
		s1.closeOutboundOnly()
		s2.closeOutboundOnly()
		reg.CloseAllBefore(cutoff, CloseReasonNetworkReset)

		// Late AttachFlow arriving after network reset MUST close immediately instead of leaking.
		fLate.Attach()

		s1.waitAllExited(t)
		s2.waitAllExited(t)
		p1.waitExited(t)
		if f1.closeCalls.Load() != 1 || fLate.closeCalls.Load() != 1 {
			t.Fatalf("round %d: flow close idempotency failed (f1=%d fLate=%d)", round, f1.closeCalls.Load(), fLate.closeCalls.Load())
		}

		mid := reg.Snapshot()
		if mid.ActiveTotal != 1 || mid.Stream.Active != 1 || mid.Packet.Active != 0 || mid.Flow.Active != 0 {
			t.Fatalf("round %d: expected only post-switch survivor active (1), got %+v", round, mid)
		}
	}

	// Final Stop() closes the last survivor cleanly with CloseReasonCoreStop.
	if postSwitchSurvivor != nil {
		postSwitchSurvivor.closeOutboundOnly()
	}
	reg.CloseAll(CloseReasonCoreStop)
	// Repeated Stop CloseAll must be an idempotent no-op.
	if closedAgain := reg.CloseAll(CloseReasonCoreStop); closedAgain != 0 {
		t.Fatalf("expected 0 closed on duplicate CloseAll, got %d", closedAgain)
	}
	if postSwitchSurvivor != nil {
		postSwitchSurvivor.waitAllExited(t)
	}

	finalSnap := reg.Snapshot()
	if finalSnap.ActiveTotal != 0 || finalSnap.HalfClosedActive != 0 {
		t.Fatalf("expected 0 residual active after %d switch rounds + Stop, got %+v", rounds, finalSnap)
	}
	if finalSnap.Stream.Created != finalSnap.Stream.Closed ||
		finalSnap.Packet.Created != finalSnap.Packet.Closed ||
		finalSnap.Flow.Created != finalSnap.Flow.Closed {
		t.Fatalf("created != closed after stress: %+v", finalSnap)
	}
	if finalSnap.Stream.Created != rounds*3 || finalSnap.Packet.Created != rounds || finalSnap.Flow.Created != rounds*2 {
		t.Fatalf("unexpected total counts after %d rounds: %+v", rounds, finalSnap)
	}

	endGo := waitForGoroutineSettle(baseGo, 2, 2*time.Second)
	if endGo > baseGo+2 {
		t.Fatalf("goroutines stair-stepped after %d switch rounds: base=%d end=%d", rounds, baseGo, endGo)
	}
}

func TestHalfCloseLingerReclaimsAbandonedButProtectsActiveUpload(t *testing.T) {
	reg := NewConnectionRegistry(60 * time.Millisecond)

	// 1. Abandoned half-closed stream: remote sends FIN, client stops uploading -> reclaimed by timeout.
	abandoned := startSimDuplexStream(reg)
	abandoned.triggerRemoteCleanFIN(t)

	// 2. Active half-closed upload: remote sends FIN, client keeps uploading bytes -> NOT cut off early.
	activeUpload := startSimDuplexStream(reg)
	activeUpload.triggerRemoteCleanFIN(t)

	// Drain outboundPeer? Already closed on remote FIN, so simulate active upload progress via txCounter
	// (mirrors bufio.CounterConn updating txCounter while peer uploads).
	stopTick := make(chan struct{})
	var tickWg sync.WaitGroup
	tickWg.Add(1)
	go func() {
		defer tickWg.Done()
		ticker := time.NewTicker(20 * time.Millisecond)
		defer ticker.Stop()
		for {
			select {
			case <-ticker.C:
				activeUpload.txCounter.Add(256)
			case <-stopTick:
				return
			}
		}
	}()

	// Wait > 2.5x linger: abandoned must be reclaimed, activeUpload must still be alive.
	abandoned.waitAllExited(t)
	time.Sleep(100 * time.Millisecond)

	snapMid := reg.Snapshot()
	if snapMid.StaleReclaimed != 1 || snapMid.Stream.ClosedTimeout != 1 {
		t.Fatalf("expected abandoned half-closed stream reclaimed by timeout, got %+v", snapMid)
	}
	if snapMid.Stream.Active != 1 || snapMid.HalfClosedActive != 1 {
		t.Fatalf("expected active half-closed upload to stay alive while txBytes advances, got %+v", snapMid)
	}

	// Stop uploading -> activeUpload should now also reclaim cleanly after linger timeout.
	close(stopTick)
	tickWg.Wait()
	activeUpload.waitAllExited(t)

	snapEnd := reg.Snapshot()
	if snapEnd.ActiveTotal != 0 || snapEnd.HalfClosedActive != 0 || snapEnd.StaleReclaimed != 2 {
		t.Fatalf("expected both half-closed streams cleanly reclaimed after upload stopped, got %+v", snapEnd)
	}
}

func TestSoftResetPreservesHealthyConnectionsAndControllerPublishesLifecycleMetrics(t *testing.T) {
	reg := NewConnectionRegistry(DefaultHalfCloseLinger)
	backend := &mockLifecycleBackend{reg: reg}
	ctrl := NewController(backend)

	res := ctrl.Start(StartParams{
		TunFd:      20,
		ConfigJSON: validTestConfig,
	})
	if !res.OK {
		t.Fatalf("controller start failed: %+v", res)
	}

	// Establish initial physical network before opening live connections.
	ctrl.NotifyNetworkChange("WIFI|wlan0|dns1", 100, true)

	stream := startSimDuplexStream(reg)
	pkt := startSimPacketConn(reg)
	flow := startSimTunFlow(reg, true)

	// 1. Soft DNS/route refresh on the SAME netId & interface MUST preserve live connections.
	softRes := ctrl.NotifyNetworkChange("WIFI|wlan0|dns2", 100, true)
	if !softRes.OK {
		t.Fatalf("soft network update failed: %+v", softRes)
	}
	// 2. Explicit L1 soft RESET MUST also preserve live connections.
	resetRes := ctrl.NotifyNetworkChange("RESET", 100, true)
	if !resetRes.OK {
		t.Fatalf("soft RESET failed: %+v", resetRes)
	}

	// Healthy connections MUST still be alive after SoftResetOnly and L1 RESET!
	m := ctrl.Metrics()
	if m.ActiveConnections != 3 || m.ConnectionLifecycle.ActiveTotal != 3 {
		t.Fatalf("soft reset should preserve healthy connections, got active=%d lifecycle=%+v", m.ActiveConnections, m.ConnectionLifecycle)
	}
	if m.ConnectionLifecycle.Stream.Active != 1 || m.ConnectionLifecycle.Packet.Active != 1 || m.ConnectionLifecycle.Flow.Active != 1 {
		t.Fatalf("unexpected per-kind active breakdown: %+v", m.ConnectionLifecycle)
	}

	// Verify JSON serialization contains connectionLifecycle with expected camelCase fields.
	raw, err := json.Marshal(m)
	if err != nil {
		t.Fatalf("marshal metrics failed: %v", err)
	}
	var parsed map[string]any
	if err := json.Unmarshal(raw, &parsed); err != nil {
		t.Fatalf("unmarshal metrics failed: %v", err)
	}
	if _, ok := parsed["connectionLifecycle"]; !ok {
		t.Fatalf("connectionLifecycle missing from JSON metrics: %s", string(raw))
	}

	// Now Stop() must tear down all remaining connections cleanly.
	stream.closeOutboundOnly()
	stopRes := ctrl.Stop()
	if !stopRes.OK {
		t.Fatalf("stop failed: %+v", stopRes)
	}
	stream.waitAllExited(t)
	pkt.waitExited(t)
	if flow.closeCalls.Load() != 1 {
		t.Fatalf("expected flow closed on Stop(), got %d", flow.closeCalls.Load())
	}
	if endSnap := reg.Snapshot(); endSnap.ActiveTotal != 0 || endSnap.Stream.ClosedCoreStop != 1 || endSnap.Packet.ClosedCoreStop != 1 || endSnap.Flow.ClosedCoreStop != 1 {
		t.Fatalf("expected all 3 closed with core_stop reason, got %+v", endSnap)
	}
}

type mockLifecycleBackend struct {
	reg *ConnectionRegistry
}

func (b *mockLifecycleBackend) IsLinked() bool { return true }

func (b *mockLifecycleBackend) Start(_ StartParams) (Instance, error) {
	return &mockLifecycleInstance{reg: b.reg}, nil
}

type mockLifecycleInstance struct {
	reg *ConnectionRegistry
}

func (m *mockLifecycleInstance) Stop() error {
	m.reg.CloseAll(CloseReasonCoreStop)
	return nil
}

func (m *mockLifecycleInstance) ApplyNetworkUpdate(update NetworkUpdate) (bool, bool, error) {
	if update.SoftResetOnly {
		// Mirror backend_singbox.go Case 1: soft reset MUST NOT close live connections.
		return true, false, nil
	}
	cutoff := m.reg.CurrentSeq()
	if !update.Available {
		m.reg.CloseAllBefore(cutoff, CloseReasonOffline)
		return true, true, nil
	}
	m.reg.CloseAllBefore(cutoff, CloseReasonNetworkReset)
	return true, true, nil
}

func (m *mockLifecycleInstance) Stats() RuntimeTrafficStats {
	lc := m.reg.Snapshot()
	return RuntimeTrafficStats{
		TunInterface:        "linkflow-fd",
		ActiveConnections:   lc.ActiveTotal,
		ConnectionLifecycle: lc,
		TunChannelAlive:     true,
	}
}
