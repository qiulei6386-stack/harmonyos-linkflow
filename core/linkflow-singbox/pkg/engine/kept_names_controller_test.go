package engine

import "testing"

// The controller hands every core the names of the one before, if that one ran the same document.
func TestControllerKeepsTheNames(t *testing.T) {
	SetSocketProtector(func(int) int32 { return 0 })
	t.Cleanup(func() { SetSocketProtector(nil) })
	type names struct{ _ int }
	b := &fakeBackend{linked: true}
	c := NewController(b)
	start := func(document string) *names {
		t.Helper()
		if r := c.Start(StartParams{TunFd: 5, ConfigJSON: document}); !r.OK {
			t.Fatalf("%+v", r)
		}
		n := namesFor[names](b.lastParams.Names, b.lastParams.ConfigJSON)
		if r := c.Stop(); !r.OK {
			t.Fatalf("%+v", r)
		}
		return n
	}
	first := start(validTestConfig)
	if start(validTestConfig) != first {
		t.Error("the names were gone after a restart")
	}
	if start(validTestConfig+" ") == first || start(validTestConfig) == first {
		t.Error("names went over to another document")
	}
}
