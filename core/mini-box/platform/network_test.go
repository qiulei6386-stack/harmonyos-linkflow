package platform

import (
	"errors"
	"slices"
	"strings"
	"sync"
	"testing"
)

type update struct {
	token  string
	online bool
}

// fakeEngine records what reaches the engine.
type fakeEngine struct {
	mu      sync.Mutex
	updates []update
	closes  int
	fail    error // returned by UpdateNetwork
}

func (f *fakeEngine) UpdateNetwork(token string, online bool) error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.updates = append(f.updates, update{token, online})
	return f.fail
}

func (f *fakeEngine) Close() error {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.closes++
	return nil
}

func (f *fakeEngine) seen() ([]update, int) {
	f.mu.Lock()
	defer f.mu.Unlock()
	return slices.Clone(f.updates), f.closes
}

var allow = ProtectorFunc(func(string, uintptr) error { return nil })

func start(t testing.TB, k Kind, e Engine) *Session {
	t.Helper()
	s, err := Start(mustLookup(t, k), testSpec(), Options{Protector: allow}, e)
	if err != nil {
		t.Fatal(err)
	}
	return s
}

func available(id string, m Medium) NetworkEvent {
	return NetworkEvent{Kind: NetAvailable, ID: id, Medium: m, Default: true}
}

func with(ev NetworkEvent, kind NetworkEventKind) NetworkEvent {
	ev.Kind = kind
	return ev
}

func mustApply(t testing.TB, s *Session, evs ...NetworkEvent) {
	t.Helper()
	for _, ev := range evs {
		if err := s.Network(ev); err != nil {
			t.Fatal(err)
		}
	}
}

func TestNothingMovesBeforeTheFirstDefaultNetwork(t *testing.T) {
	for _, k := range Kinds {
		e := &fakeEngine{}
		s := start(t, k, e)
		wifi := available("wlan-100", WiFi)
		// No network yet; a loss before anything was there; a network that is not the default yet;
		// the tunnel's own interface.
		mustApply(t, s,
			NetworkEvent{Kind: NetUnavailable},
			with(wifi, NetLost),
			NetworkEvent{Kind: NetAvailable, ID: "wlan-100", Medium: WiFi},
			NetworkEvent{Kind: NetChanged, ID: "tun0", Medium: VirtualLink, Default: true},
		)
		if got, _ := e.seen(); !slices.Equal(got, []update{{"", false}}) {
			t.Fatalf("%s: engine saw %v before any default network", k, got)
		}
		if st := s.Stats(); st.Online || st.Duplicates != 1 || st.Stale != 1 || st.Secondary != 1 || st.Virtual != 1 {
			t.Fatalf("%s: %+v", k, st)
		}
		mustApply(t, s, wifi)
		want := []update{{"", false}, {NetworkToken("wlan-100"), true}}
		if got, _ := e.seen(); !slices.Equal(got, want) {
			t.Fatalf("%s: got %v, want %v", k, got, want)
		}
	}
}

func TestDuplicatesAndNoiseNeverReachTheEngine(t *testing.T) {
	e := &fakeEngine{}
	s := start(t, AndroidPhone, e)
	wifi := available("wlan-100", WiFi)
	mustApply(t, s, wifi)
	changed := with(wifi, NetChanged)
	secondary := NetworkEvent{Kind: NetAvailable, ID: "rmnet-7", Medium: Cellular}
	tunnel := NetworkEvent{Kind: NetAvailable, ID: "tun0", Medium: VirtualLink, Default: true}
	oldLoss := NetworkEvent{Kind: NetLost, ID: "rmnet-7", Medium: Cellular}
	for range 1000 {
		mustApply(t, s, wifi, changed, secondary, tunnel, oldLoss)
	}
	if got, _ := e.seen(); len(got) != 2 {
		t.Fatalf("engine updates %v", got)
	}
	st := s.Stats()
	if st.EngineUpdates != 1 || st.Duplicates != 2000 || st.Secondary != 1000 || st.Virtual != 1000 || st.Stale != 1000 || !st.Online {
		t.Fatalf("%+v", st)
	}
}

func TestHandoverInEitherOrder(t *testing.T) {
	wifi, cell := available("wlan-100", WiFi), available("rmnet-7", Cellular)

	// The new default first, then the old network's loss: one transition.
	e := &fakeEngine{}
	s := start(t, HarmonyOS, e)
	mustApply(t, s, wifi, cell, with(wifi, NetLost))
	want := []update{{"", false}, {NetworkToken("wlan-100"), true}, {NetworkToken("rmnet-7"), true}}
	if got, _ := e.seen(); !slices.Equal(got, want) {
		t.Fatalf("got %v, want %v", got, want)
	}

	// The loss first, then the new default: offline in between, then online on the new network.
	e = &fakeEngine{}
	s = start(t, HarmonyOS, e)
	mustApply(t, s, wifi, with(wifi, NetLost), with(wifi, NetLost), NetworkEvent{Kind: NetUnavailable}, cell)
	want = []update{{"", false}, {NetworkToken("wlan-100"), true}, {NetworkToken("wlan-100"), false}, {NetworkToken("rmnet-7"), true}}
	if got, _ := e.seen(); !slices.Equal(got, want) {
		t.Fatalf("got %v, want %v", got, want)
	}

	// The same network back after its loss is a real return.
	mustApply(t, s, with(cell, NetLost), cell)
	got, _ := e.seen()
	if len(got) != 6 || got[5] != (update{NetworkToken("rmnet-7"), true}) {
		t.Fatalf("return after loss: %v", got)
	}
}

func TestStampedEventsOutOfOrderAreDropped(t *testing.T) {
	e := &fakeEngine{}
	s := start(t, Windows, e)
	wifi, eth := available("luid-7|192.168.1.20", WiFi), available("luid-3|10.1.1.5", Ethernet)
	// The OS reported wifi, then no network, then ethernet; a thread pool hands them over out of
	// order, and twice.
	first, gone, last := wifi, NetworkEvent{Kind: NetUnavailable}, eth
	first.Seq, gone.Seq, last.Seq = s.Stamp(), s.Stamp(), s.Stamp()
	mustApply(t, s, first, last, gone, first, last)
	want := []update{{"", false}, {NetworkToken("luid-7|192.168.1.20"), true}, {NetworkToken("luid-3|10.1.1.5"), true}}
	if got, _ := e.seen(); !slices.Equal(got, want) {
		t.Fatalf("got %v, want %v", got, want)
	}
	if st := s.Stats(); st.Reordered != 3 || !st.Online {
		t.Fatalf("%+v", st)
	}

	// Without stamps the host must deliver in order: the same late "unavailable" would be taken at
	// its word.
	s2 := start(t, Windows, &fakeEngine{})
	mustApply(t, s2, wifi, eth, NetworkEvent{Kind: NetUnavailable})
	if st := s2.Stats(); st.Online || st.Reordered != 0 {
		t.Fatalf("unstamped: %+v", st)
	}
}

func TestOldSessionCallbacksCannotMoveTheNewEngine(t *testing.T) {
	e1, e2 := &fakeEngine{}, &fakeEngine{}
	s1 := start(t, AndroidTablet, e1)
	old := s1.Generation()
	mustApply(t, s1, available("wlan-100", WiFi))
	if err := s1.Close(); err != nil {
		t.Fatal(err)
	}
	s2 := start(t, AndroidTablet, e2)
	if s2.Generation() <= old {
		t.Fatalf("generation %d after %d", s2.Generation(), old)
	}
	late := available("rmnet-7", Cellular)
	for _, err := range []error{s2.NetworkFor(old, late), s1.Network(late), s1.NetworkFor(old, late)} {
		if err != nil {
			t.Fatal(err)
		}
	}
	if got, _ := e2.seen(); len(got) != 1 {
		t.Fatalf("new engine moved by an old callback: %v", got)
	}
	if got, closes := e1.seen(); len(got) != 2 || closes != 1 {
		t.Fatalf("closed engine: %v, %d closes", got, closes)
	}
	if st := s2.Stats(); st.OtherSession != 1 || st.EngineUpdates != 0 {
		t.Fatalf("%+v", st)
	}
	if st := s1.Stats(); st.AfterClose != 2 {
		t.Fatalf("%+v", st)
	}
	if err := s2.NetworkFor(s2.Generation(), late); err != nil {
		t.Fatal(err)
	}
	if got, _ := e2.seen(); len(got) != 2 {
		t.Fatalf("own callback ignored: %v", got)
	}
}

func TestEngineErrorIsReportedOnce(t *testing.T) {
	e := &fakeEngine{}
	s := start(t, IPhone, e)
	e.mu.Lock()
	e.fail = errors.New("synthetic: flow close error")
	e.mu.Unlock()
	wifi := available("en0|192.168.1.20", WiFi)
	if err := s.Network(wifi); err == nil {
		t.Fatal("engine error swallowed")
	}
	// The transition happened; repeating the report is a duplicate, not a retry.
	if err := s.Network(wifi); err != nil {
		t.Fatal(err)
	}
	if got, _ := e.seen(); len(got) != 2 {
		t.Fatalf("%v", got)
	}
}

func TestInvalidEvents(t *testing.T) {
	e := &fakeEngine{}
	s := start(t, Mac, e)
	mustApply(t, s,
		NetworkEvent{Kind: "rebooted", ID: "en0"},
		NetworkEvent{Kind: NetAvailable, Medium: WiFi, Default: true},
	)
	if got, _ := e.seen(); len(got) != 1 || s.Stats().Invalid != 2 {
		t.Fatalf("%v %+v", got, s.Stats())
	}
}

func TestTokenIsOpaqueAndStable(t *testing.T) {
	id := "netid=1234|ssid=HomeNetwork|secret"
	a, b := NetworkToken(id), NetworkToken(id)
	if a != b || a == NetworkToken(id+"x") || !strings.HasPrefix(a, "net-") {
		t.Fatalf("tokens %q %q", a, b)
	}
	for _, part := range []string{"ssid", "HomeNetwork", "secret", "netid"} {
		if strings.Contains(a, part) {
			t.Fatalf("token %q leaks %q", a, part)
		}
	}
}

func TestConcurrentCallbacks(t *testing.T) {
	e := &fakeEngine{}
	s := start(t, HarmonyOS, e)
	wifi := available("100", WiFi)
	mustApply(t, s, wifi)
	var wg sync.WaitGroup
	for range 8 {
		wg.Add(1)
		go func() {
			defer wg.Done()
			for range 500 {
				_ = s.Network(wifi)
				s.UI(Rotated)
				s.Power(ScreenOff)
				s.Power(ScreenOn)
				_ = s.Stats()
			}
		}()
	}
	wg.Wait()
	if got, _ := e.seen(); len(got) != 2 {
		t.Fatalf("%v", got)
	}
	if st := s.Stats(); st.Duplicates != 4000 || st.UIEvents != 4000 || st.PowerEvents != 8000 {
		t.Fatalf("%+v", st)
	}
}
