//go:build go1.25

package engine

import (
	"runtime"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"
)

type meteredFake struct {
	*fakeInstance
	wake trafficWake
}

func (m *meteredFake) setTrafficWake(fn func())   { m.wake.set(fn) }
func (m *meteredFake) trafficMeter() *trafficWake { return &m.wake }

// The recorded state 159 seconds before the third kill: a locked phone, six open connections and hardly a packet.
// Chat, push and mail keep such connections for hours, so a rule of "no connection at all" never lets memory go.
func TestPressureWithOpenButSilentConnections(t *testing.T) {
	restorePowerAfter(t)
	synctest.Test(t, func(t *testing.T) {
		b := &fakeBackend{stats: RuntimeTrafficStats{TunChannelAlive: true, ActiveConnections: 6}}
		b.stats.ConnectionLifecycle.ActiveTotal = 6
		inst := &meteredFake{fakeInstance: &fakeInstance{owner: b}}
		c := NewController(b)
		c.running, c.tunChannelAlive, c.sessionID, c.instance, c.powerMode = true, true, 31, inst, PowerModeNormal
		var released atomic.Int32
		ask := func() int32 {
			before := released.Load()
			c.requestMemoryRelief(31, func() uint64 { return minPressureFreeBytes }, func() { released.Add(1) })
			synctest.Wait()
			return released.Load() - before
		}
		lock := func(mode string) {
			c.mu.Lock()
			c.powerMode = mode
			c.syncTrafficWakeLocked()
			c.mu.Unlock()
		}
		lock(PowerModeScreenOff)
		if ask() != 0 {
			t.Fatal("just locked: nothing is known about the traffic yet")
		}
		time.Sleep(20 * time.Second)
		for range 6 {
			inst.wake.note(90) // a keepalive on each connection
		}
		if ask() != 1 {
			t.Fatal("six silent connections kept all of the unused memory")
		}
		time.Sleep(59 * time.Second)
		if ask() != 0 {
			t.Fatal("asked again within the cooldown")
		}
		time.Sleep(2 * time.Second)

		// A slow download: 3 KiB now and then. It must not pay for a collection.
		inst.wake.note(3 << 10)
		if ask() != 0 {
			t.Fatal("released during a transfer")
		}
		time.Sleep(trafficWakeWindow - time.Second)
		if ask() != 0 {
			t.Fatal("released between two parts of a transfer")
		}
		inst.wake.note(3 << 10)
		time.Sleep(trafficWakeWindow + time.Second)
		if ask() != 1 {
			t.Fatal("still refused after the transfer")
		}
		time.Sleep(61 * time.Second)

		// An awake phone counts nothing, so what it did meanwhile is not known.
		lock(PowerModeNormal)
		time.Sleep(time.Hour)
		lock(PowerModeScreenOff)
		if ask() != 0 {
			t.Fatal("an awake hour was taken for silence")
		}
		lock(PowerModePowerSave)
		time.Sleep(time.Minute)
		if ask() != 0 {
			t.Fatal("power save does not count packets: open connections must keep it from releasing")
		}
	})
	runtime.GC()
}
