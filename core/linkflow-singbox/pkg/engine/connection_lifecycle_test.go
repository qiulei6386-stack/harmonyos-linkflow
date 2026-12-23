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
	var stream *simDuplexStream
	backend := &mockLifecycleBackend{reg: reg, closeOutbounds: func() { stream.closeOutboundOnly() }}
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

	stream = startSimDuplexStream(reg)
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
	closeOutbounds func() // with Stop

	reg     *ConnectionRegistry
	rxBytes *atomic.Uint64
	txBytes *atomic.Uint64
}

func (b *mockLifecycleBackend) IsLinked() bool { return true }

func (b *mockLifecycleBackend) Start(params StartParams) (Instance, error) {
	if params.OnConnectionClosed != nil && b.reg != nil {
		b.reg.SetOnEntryClosed(params.OnConnectionClosed)
	}
	return &mockLifecycleInstance{
		closeOutbounds: b.closeOutbounds,

		reg:     b.reg,
		rxBytes: b.rxBytes,
		txBytes: b.txBytes,
	}, nil
}

type mockLifecycleInstance struct {
	closeOutbounds func()

	reg     *ConnectionRegistry
	rxBytes *atomic.Uint64
	txBytes *atomic.Uint64
}

func (m *mockLifecycleInstance) Stop() error {
	// As in backend_singbox.go: the reason first, then sing-box closes its outbound sockets, then the rest.
	cutoff := m.reg.BeginSweep(CloseReasonCoreStop)
	if m.closeOutbounds != nil {
		m.closeOutbounds()
	}
	m.reg.CloseAllBefore(cutoff, CloseReasonCoreStop)
	return nil
}

func (m *mockLifecycleInstance) ApplyNetworkUpdate(update NetworkUpdate) (bool, bool, error) {
	if update.SoftResetOnly {
		// Mirror backend_singbox.go Case 1: soft reset MUST NOT close live connections.
		return true, false, nil
	}
	if !update.Available {
		cutoff := m.reg.BeginSweep(CloseReasonOffline)
		m.reg.CloseAllBefore(cutoff, CloseReasonOffline)
		return true, true, nil
	}
	cutoff := m.reg.BeginSweep(CloseReasonNetworkReset)
	m.reg.CloseAllBefore(cutoff, CloseReasonNetworkReset)
	return true, true, nil
}

func (m *mockLifecycleInstance) Stats() RuntimeTrafficStats {
	lc := m.reg.Snapshot()
	var rx, tx uint64
	if m.rxBytes != nil {
		rx = m.rxBytes.Load()
	}
	if m.txBytes != nil {
		tx = m.txBytes.Load()
	}
	return RuntimeTrafficStats{
		TunInterface:        "linkflow-fd",
		RxBytes:             rx,
		TxBytes:             tx,
		ActiveConnections:   lc.ActiveTotal,
		ConnectionLifecycle: lc,
		TunChannelAlive:     true,
	}
}

func TestCloseAttributionOfflineNetworkResetCoreStopNotNormal(t *testing.T) {
	reg := NewConnectionRegistry(DefaultHalfCloseLinger)

	// 1. Offline transition: outbound sockets closed by ConnectionManager.CloseAll() AFTER BeginSweep
	//    MUST attribute to closedOffline (NOT closedNormal!).
	sOff := startSimDuplexStream(reg)
	cutoffOff := reg.BeginSweep(CloseReasonOffline)
	// Simulate sing-box cm.CloseAll() closing outbound socket first -> download goroutine sees closed error -> calls closeInbound()
	sOff.closeOutboundOnly()
	sOff.waitAllExited(t)
	reg.CloseAllBefore(cutoffOff, CloseReasonOffline)

	snap1 := reg.Snapshot()
	if snap1.ActiveTotal != 0 || snap1.Stream.ClosedOffline != 1 || snap1.Stream.ClosedNormal != 0 {
		t.Fatalf("offline outbound-driven unwind misattributed: got %+v", snap1.Stream)
	}

	// 2. Hard network switch: outbound sockets closed by NetworkManager.ResetNetwork -> cm.CloseAll() AFTER BeginSweep
	//    MUST attribute to closedNetworkReset (NOT closedNormal!).
	sSwitch := startSimDuplexStream(reg)
	cutoffSwitch := reg.BeginSweep(CloseReasonNetworkReset)
	sSwitch.closeOutboundOnly()
	sSwitch.waitAllExited(t)
	reg.CloseAllBefore(cutoffSwitch, CloseReasonNetworkReset)

	snap2 := reg.Snapshot()
	if snap2.ActiveTotal != 0 || snap2.Stream.ClosedNetworkReset != 1 || snap2.Stream.ClosedNormal != 0 {
		t.Fatalf("network_reset outbound-driven unwind misattributed: got %+v", snap2.Stream)
	}

	// 3. Core stop: outbound sockets closed by cm.CloseAll() AFTER BeginSweep(CloseReasonCoreStop)
	//    MUST attribute to closedCoreStop (NOT closedNormal!).
	sStop := startSimDuplexStream(reg)
	cutoffStop := reg.BeginSweep(CloseReasonCoreStop)
	sStop.closeOutboundOnly()
	sStop.waitAllExited(t)
	reg.CloseAllBefore(cutoffStop, CloseReasonCoreStop)

	snap3 := reg.Snapshot()
	if snap3.ActiveTotal != 0 || snap3.Stream.ClosedCoreStop != 1 || snap3.Stream.ClosedNormal != 0 {
		t.Fatalf("core_stop outbound-driven unwind misattributed: got %+v", snap3.Stream)
	}

	// 4. Genuine normal close without sweep MUST still attribute to closedNormal.
	sNorm := startSimDuplexStream(reg)
	sNorm.closeInbound()
	sNorm.closeOutboundOnly()
	sNorm.waitAllExited(t)
	snap4 := reg.Snapshot()
	if snap4.ActiveTotal != 0 || snap4.Stream.ClosedNormal != 1 {
		t.Fatalf("expected genuine normal close to increment closedNormal, got %+v", snap4.Stream)
	}
}

func TestConcurrentRegisterAndBeginSweepNeverMissesPreCutoffEntries(t *testing.T) {
	reg := NewConnectionRegistry(DefaultHalfCloseLinger)

	const workers = 8
	const perWorker = 200
	var entriesMu sync.Mutex
	registered := make([]*TrackedEntry, 0, workers*perWorker)

	var wg sync.WaitGroup
	workersDone := make(chan struct{})
	for worker := 0; worker < workers; worker++ {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for j := 0; j < perWorker; j++ {
				var closedOnce sync.Once
				e := reg.Register(ConnKindStream, nil, nil)
				e.AttachCloseFn(func() {
					closedOnce.Do(func() {
						e.RecordClosed(CloseReasonNormal)
					})
				})
				entriesMu.Lock()
				registered = append(registered, e)
				entriesMu.Unlock()
				if j%4 == 0 {
					runtime.Gosched()
				}
			}
		}()
	}
	go func() {
		wg.Wait()
		close(workersDone)
	}()

	var maxSweptCutoff uint64
	sweeps := 0
sweepLoop:
	for {
		cutoff := reg.BeginSweep(CloseReasonOffline)
		reg.CloseAllBefore(cutoff, CloseReasonOffline)
		if cutoff > maxSweptCutoff {
			maxSweptCutoff = cutoff
		}
		sweeps++
		select {
		case <-workersDone:
			break sweepLoop
		default:
			runtime.Gosched()
		}
	}
	if sweeps == 0 {
		t.Fatalf("expected at least one concurrent sweep")
	}

	// Every single entry whose seq <= maxSweptCutoff MUST have been closed by the sweep (zero missed entries!).
	entriesMu.Lock()
	for _, e := range registered {
		if e.seq <= maxSweptCutoff && !e.closed.Load() {
			entriesMu.Unlock()
			t.Fatalf("entry seq=%d <= cutoff=%d was missed between Register and sweep", e.seq, maxSweptCutoff)
		}
	}
	entriesMu.Unlock()

	// Final sweep closes any entries created after maxSweptCutoff.
	reg.CloseAll(CloseReasonCoreStop)
	snap := reg.Snapshot()
	if snap.ActiveTotal != 0 || snap.Stream.Created != snap.Stream.Closed {
		t.Fatalf("expected 0 active after final sweep, got %+v", snap)
	}
	if snap.Stream.ClosedOffline == 0 {
		t.Fatalf("expected non-zero ClosedOffline count, got %+v", snap.Stream)
	}
}

func TestScreenOffActiveEventDrivenQuiescenceDownshift(t *testing.T) {
	reg := NewConnectionRegistry(DefaultHalfCloseLinger)
	rx := &atomic.Uint64{}
	tx := &atomic.Uint64{}
	ctrl := NewController(&mockLifecycleBackend{reg: reg, rxBytes: rx, txBytes: tx})
	ctrl.screenOffQuietWindow = 25 * time.Millisecond
	ctrl.screenOffMaxDelay = 100 * time.Millisecond
	ctrl.freeOsCooldown = 0

	res := ctrl.Start(StartParams{
		TunFd:      42,
		ConfigJSON: validTestConfig,
		MemLimitMB: 40,
	})
	if !res.OK {
		t.Fatalf("start failed: %+v", res)
	}
	defer ctrl.Stop()

	// Open an active transfer connection while screen goes off (screen_off_active -> 32 MiB / GOGC 30).
	s := startSimDuplexStream(reg)
	rx.Store(100000)
	tx.Store(10000)
	upd := ctrl.UpdatePowerMode(PowerModeScreenOffActive + ":nofree")
	if !upd.OK {
		t.Fatalf("UpdatePowerMode(screen_off_active) failed: %+v", upd)
	}
	if st := ctrl.Status(); st.PowerMode != PowerModeScreenOffActive || st.MemLimitMB != 32 || st.EffectiveGoGC != 30 {
		t.Fatalf("expected screen_off_active (32MiB/GOGC 30), got %+v", st)
	}

	// Keep streaming (> 2KiB per check) for 2 windows -> MUST stay in screen_off_active (protect active transfer)
	// and back off step > 0 (no high-frequency polling).
	for i := 0; i < 3; i++ {
		rx.Add(16384)
		time.Sleep(15 * time.Millisecond)
	}
	if st := ctrl.Status(); st.PowerMode != PowerModeScreenOffActive {
		t.Fatalf("expected active sustained transfer to remain in screen_off_active, got %+v", st)
	}

	// Transfer finishes and connection closes -> event-driven OnConnectionClosed(0) triggers single quiet check;
	// tiny sub-2KiB keepalive trickle (+156B) MUST NOT block downshift to screen_off (28MiB / GOGC 25)!
	s.closeInbound()
	s.closeOutboundOnly()
	s.waitAllExited(t)
	tx.Add(156)

	deadline := time.Now().Add(500 * time.Millisecond)
	for time.Now().Before(deadline) {
		st := ctrl.Status()
		if st.PowerMode == PowerModeScreenOff && st.MemLimitMB == 28 && st.EffectiveGoGC == 25 {
			break
		}
		time.Sleep(10 * time.Millisecond)
	}
	st := ctrl.Status()
	if st.PowerMode != PowerModeScreenOff || st.MemLimitMB != 28 || st.EffectiveGoGC != 25 {
		t.Fatalf("expected automatic event-driven downshift to screen_off (28MiB/GOGC 25) after transfer ceased, got %+v", st)
	}
	ctrl.mu.Lock()
	timerStillArmed := ctrl.screenOffQuietTimer != nil
	ctrl.mu.Unlock()
	if timerStillArmed {
		t.Fatalf("expected zero quiet timers after reaching screen_off idle")
	}
}

func TestLongLivedConnectionIdleAttributionWithoutForceKill(t *testing.T) {
	now := time.Unix(1700000000, 0)
	reg := NewConnectionRegistry(DefaultHalfCloseLinger)
	reg.nowFn = func() time.Time { return now }

	activeTx := &atomic.Int64{}
	activeRx := &atomic.Int64{}
	silentTx := &atomic.Int64{}
	silentRx := &atomic.Int64{}

	eActive := reg.RegisterWithCounters(ConnKindStream, activeTx, activeRx, nil)
	eSilent := reg.RegisterWithCounters(ConnKindStream, silentTx, silentRx, nil)

	// Advance 3 minutes: active stream exchanges traffic, silent stream stays quiet.
	now = now.Add(3 * time.Minute)
	activeRx.Add(4096)
	snap1 := reg.Snapshot()
	if snap1.ActiveTotal != 2 || snap1.Stream.IdleOver5mActive != 0 {
		t.Fatalf("expected 2 active and 0 idleOver5m at 3m, got %+v", snap1)
	}

	// Advance another 3 minutes (6m total): active stream has fresh traffic (idle=0),
	// silent stream has been quiet for 6m (>5m), yet NEITHER healthy full-duplex stream is force-killed!
	now = now.Add(3 * time.Minute)
	activeTx.Add(1024)
	snap2 := reg.Snapshot()
	if snap2.ActiveTotal != 2 || snap2.Stream.Active != 2 {
		t.Fatalf("healthy full-duplex streams must NOT be blindly force-killed: %+v", snap2)
	}
	if snap2.Stream.IdleOver5mActive != 1 {
		t.Fatalf("expected exactly 1 idleOver5mActive stream (the silent one), got %+v", snap2.Stream)
	}
	if snap2.Stream.MaxIdleAgeMs != int64((6*time.Minute)/time.Millisecond) {
		t.Fatalf("expected MaxIdleAgeMs=360000, got %d", snap2.Stream.MaxIdleAgeMs)
	}

	eActive.RecordClosed(CloseReasonNormal)
	eSilent.RecordClosed(CloseReasonNormal)
	snap3 := reg.Snapshot()
	if snap3.ActiveTotal != 0 || snap3.Stream.IdleOver5mActive != 0 {
		t.Fatalf("expected clean zero state after normal close, got %+v", snap3)
	}
}
