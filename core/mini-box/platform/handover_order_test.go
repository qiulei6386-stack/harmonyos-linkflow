package platform

import (
	"fmt"
	"testing"
)

// Assertions and per-link losses are different facts. The reference below
// follows OS order, independent of the order the callback queue drained in.
func TestDefaultLinkPermutations(t *testing.T) {
	a, b := available("link-a", WiFi), available("link-b", Cellular)
	down := NetworkEvent{Kind: NetUnavailable}
	tunnel := NetworkEvent{Kind: NetChanged, Medium: VirtualLink, Default: true, ID: "tun"}
	secondary := NetworkEvent{Kind: NetAvailable, Medium: Ethernet, ID: "secondary"}
	for _, tc := range []struct {
		name   string
		events []NetworkEvent
		want   string
	}{
		{"old-loss-after-new-default", []NetworkEvent{a, b, with(a, NetLost)}, b.ID},
		{"lost-before-admission", []NetworkEvent{a, b, with(b, NetLost)}, ""},
		{"last-unavailable", []NetworkEvent{a, b, down, secondary, tunnel}, ""},
		{"default-noise", []NetworkEvent{a, tunnel, secondary, {Kind: NetChanged, Default: true}}, a.ID},
		{"virtual-unavailable", []NetworkEvent{a, {Kind: NetUnavailable, Medium: VirtualLink}}, a.ID},
		{"lost-and-regained", []NetworkEvent{a, with(a, NetLost), a, b, with(a, NetLost), secondary}, b.ID},
		{"return-after-global-loss", []NetworkEvent{a, down, b, with(a, NetLost), tunnel}, b.ID},
		{"unavailable-and-stale-loss", []NetworkEvent{a, b, down, with(a, NetLost), with(b, NetLost)}, ""},
		{"reuse-id", []NetworkEvent{a, with(a, NetLost), b, a, with(b, NetLost)}, a.ID},
	} {
		t.Run(tc.name, func(t *testing.T) {
			for i := range tc.events {
				tc.events[i].Seq = uint64(i + 1)
			}
			cases, failures := 0, 0
			var visit func(int)
			visit = func(i int) {
				if i < len(tc.events) {
					for j := i; j < len(tc.events); j++ {
						tc.events[i], tc.events[j] = tc.events[j], tc.events[i]
						visit(i + 1)
						tc.events[i], tc.events[j] = tc.events[j], tc.events[i]
					}
					return
				}
				cases++
				var s networkState
				token, online := "", false
				for _, ev := range tc.events {
					if v, tok, up := s.next(ev); v == verdictApply {
						token, online = tok, up
					}
				}
				if s.online != online || token != s.token || online != (tc.want != "") || online && token != NetworkToken(tc.want) {
					failures++
				}
			}
			visit(0)
			t.Logf("orders=%d incorrect=%d", cases, failures)
			if failures > 0 {
				t.Errorf("wrong final default in %d/%d deliveries", failures, cases)
			}
		})
	}
}

func TestLossBurstWhileOnline(t *testing.T) {
	e := &fakeEngine{}
	s := start(t, HarmonyOS, e)
	defer s.Close()
	a := available("active", WiFi)
	a.Seq = s.Stamp()
	mustApply(t, s, a)
	_ = s.Stamp()
	for i := 0; i < 4096; i++ {
		mustApply(t, s, NetworkEvent{Kind: NetLost, ID: fmt.Sprintf("inactive-%d", i), Seq: s.Stamp()})
	}
	if st := s.Stats(); !st.Online || st.EngineUpdates != 1 {
		t.Fatalf("lost active link: %+v", st)
	}
	// The oldest discarded loss cannot allow its old available to revive the link.
	old := available("inactive-0", Cellular)
	old.Seq = 2
	mustApply(t, s, old)
	if s.Stats().Online && s.net.token == NetworkToken(old.ID) {
		t.Fatal("revived lost network")
	}
	a.Seq = s.Stamp()
	mustApply(t, s, a)
	if !s.Stats().Online || s.net.token != NetworkToken(a.ID) {
		t.Fatal("no recovery after loss burst")
	}
}

func TestDisplayStaysOffAcrossSystemWake(t *testing.T) {
	for _, k := range Kinds {
		e := &fakeEngine{}
		s := start(t, k, e)
		s.Power(ScreenOff)
		if s.Power(SystemWake) != PowerNone || !s.Stats().Sleeping {
			t.Errorf("%s: unsolicited wake cleared screen state", k)
		}
		for range 1000 {
			s.Power(SystemSleep)
			if s.Power(SystemWake) != PowerReportNetwork || s.Power(LidOpened) != PowerNone || !s.Stats().Sleeping {
				t.Errorf("%s: lost screen state or repeated wake request", k)
				break
			}
		}
		if s.Power(ScreenOn) != PowerNone || s.Stats().Sleeping {
			t.Error("display never resumed")
		}
		if got, _ := e.seen(); len(got) != 1 {
			t.Fatal("power event touched the network")
		}
		s.Close()
	}
}
