package platform

import (
	"errors"
	"runtime"
	"testing"
)

func TestPowerAndWindowEventsNeverTouchTheEngine(t *testing.T) {
	for _, k := range Kinds {
		e := &fakeEngine{}
		s := start(t, k, e)
		mustApply(t, s, available("net-a", WiFi))
		for range 1000 {
			for _, ev := range []PowerEvent{ScreenOff, ScreenOn} {
				if a := s.Power(ev); a != PowerNone {
					t.Fatalf("%s: %s asked for %v", k, ev, a)
				}
			}
			for _, ev := range []UIEvent{Rotated, SplitScreen, WindowResized, UIBackgrounded, UIForegrounded, UIRecreated} {
				s.UI(ev)
			}
		}
		if got, closes := e.seen(); len(got) != 2 || closes != 0 {
			t.Fatalf("%s: %v, %d closes", k, got, closes)
		}
		if st := s.Stats(); st.UIEvents != 6000 || st.PowerEvents != 2000 || st.Sleeping || !st.Online {
			t.Fatalf("%s: %+v", k, st)
		}
	}
}

func TestWakeAsksForOneNetworkReport(t *testing.T) {
	e := &fakeEngine{}
	s := start(t, Mac, e)
	wifi := available("en0|192.168.1.20", WiFi)
	mustApply(t, s, wifi)
	if a := s.Power(SystemWake); a != PowerNone {
		t.Fatal("a wake without sleep asked for a report")
	}
	for _, ev := range []PowerEvent{LidClosed, SystemSleep, ScreenOn} {
		if a := s.Power(ev); a != PowerNone {
			t.Fatalf("%s: %v", ev, a)
		}
	}
	if !s.Stats().Sleeping {
		t.Fatal("not sleeping after the lid closed")
	}
	if a := s.Power(SystemWake); a != PowerReportNetwork {
		t.Fatalf("wake: %v", a)
	}
	if a := s.Power(LidOpened); a != PowerNone {
		t.Fatal("the second wake signal asked again")
	}
	// The report finds the same network: nothing reaches the engine.
	mustApply(t, s, wifi)
	if got, _ := e.seen(); len(got) != 2 {
		t.Fatalf("unchanged network after wake: %v", got)
	}
	// Asleep again; the machine wakes on another network and no callback came.
	s.Power(SystemSleep)
	if s.Power(LidOpened) != PowerReportNetwork {
		t.Fatal("lid open after sleep must ask for a report")
	}
	mustApply(t, s, available("en7|10.20.0.3", Ethernet))
	if got, _ := e.seen(); len(got) != 3 || !got[2].online {
		t.Fatalf("missed handover after wake: %v", got)
	}
	if st := s.Stats(); st.WakeReports != 2 || st.Sleeping {
		t.Fatalf("%+v", st)
	}
}

func TestCloseOnceAndLateCallbacks(t *testing.T) {
	e := &fakeEngine{}
	s := start(t, AndroidPhone, e)
	mustApply(t, s, available("100", WiFi))
	for range 3 {
		if err := s.Close(); err != nil {
			t.Fatal(err)
		}
	}
	if err := s.Network(available("101", Cellular)); err != nil {
		t.Fatal(err)
	}
	if err := s.NetworkFor(s.Generation(), NetworkEvent{Kind: NetUnavailable}); err != nil {
		t.Fatal(err)
	}
	if a := s.Power(SystemWake); a != PowerNone {
		t.Fatal("a closed session asked for a report")
	}
	s.UI(UIRecreated)
	if got, closes := e.seen(); len(got) != 2 || closes != 1 {
		t.Fatalf("after close: %v, %d closes", got, closes)
	}
	if st := s.Stats(); !st.Closed || st.Online || st.AfterClose != 4 {
		t.Fatalf("%+v", st)
	}
}

func TestStartRefuses(t *testing.T) {
	android := mustLookup(t, AndroidPhone)
	if _, err := Start(android, testSpec(), Options{Protector: allow}, nil); !errors.Is(err, ErrNoEngine) {
		t.Fatalf("nil engine: %v", err)
	}
	bad := testSpec()
	bad.MTU = 576
	var se *SpecError
	if _, err := Start(android, bad, Options{Protector: allow}, &fakeEngine{}); !errors.As(err, &se) || se.Code != "mtu" {
		t.Fatalf("bad spec: %v", err)
	}
	for _, k := range []Kind{AndroidPhone, AndroidTablet, HarmonyOS, Windows} {
		if _, err := Start(mustLookup(t, k), testSpec(), Options{}, &fakeEngine{}); !errors.Is(err, ErrProtectorRequired) {
			t.Fatalf("%s without protector: %v", k, err)
		}
	}
	for _, k := range []Kind{IPhone, IPad, Mac} {
		if _, err := Start(mustLookup(t, k), testSpec(), Options{}, &fakeEngine{}); err != nil {
			t.Fatalf("%s: %v", k, err)
		}
	}
	refusing := &fakeEngine{fail: errors.New("synthetic: engine closed")}
	if s, err := Start(android, testSpec(), Options{Protector: allow}, refusing); err == nil || s != nil {
		t.Fatal("started on an engine that cannot be set offline")
	}
}

func TestSessionStartsNothing(t *testing.T) {
	before := runtime.NumGoroutine()
	for range 100 {
		s := start(t, Windows, &fakeEngine{})
		mustApply(t, s, available("luid-1", Ethernet), NetworkEvent{Kind: NetUnavailable}, available("luid-1", Ethernet))
		s.Power(SystemSleep)
		s.Power(SystemWake)
		s.UI(WindowResized)
		if err := s.Close(); err != nil {
			t.Fatal(err)
		}
	}
	if after := runtime.NumGoroutine(); after > before {
		t.Fatalf("goroutines %d -> %d", before, after)
	}
}

func TestGenerationsAndStampsOnlyGrow(t *testing.T) {
	a := start(t, IPad, &fakeEngine{})
	b := start(t, IPad, &fakeEngine{})
	if b.Generation() <= a.Generation() || a.Stats().Generation != a.Generation() {
		t.Fatal("generations do not grow")
	}
	prev := uint64(0)
	for range 100 {
		next := a.Stamp()
		if next <= prev {
			t.Fatalf("stamp %d after %d", next, prev)
		}
		prev = next
	}
}
