package directdns

import (
	"fmt"
	"testing"
	"time"
)

func TestSites(t *testing.T) {
	var s Sites
	now := time.Now()
	known := func(what, name string, at time.Time, want bool) {
		t.Helper()
		if got := s.Known(name, at); got != want {
			t.Errorf("%s: %q known: %v", what, name, got)
		}
	}
	known("nothing yet", "shop.example", now, false)
	s.Drop("shop.example", codeSuccess)
	s.Add("Shop.example.", now)
	known("after it was added", "shop.example", now, true)
	known("as a DNS message has it", "SHOP.example.", now, true)
	known("a name below it", "www.shop.example", now, false)
	known("the name above it", "example", now, false)
	known("within the week", "shop.example", now.Add(7*24*time.Hour-time.Second), true)
	known("after a week", "shop.example", now.Add(7*24*time.Hour), false)
	if until := s.until["shop.example"]; until != until.Round(0) {
		t.Error("the week stops while the device sleeps")
	}
	for _, code := range []int{1, 2, 4, 5, 9} {
		s.Drop("shop.example", code)
		known(fmt.Sprintf("the resolver failed with code %d", code), "shop.example", now, true)
	}
	for _, code := range []int{codeSuccess, codeNoName} {
		s.Add("shop.example", now)
		s.Drop("SHOP.example.", code)
		known(fmt.Sprintf("the resolver said otherwise with code %d", code), "shop.example", now, false)
	}
}

// The one that was confirmed longest ago makes room for a new one.
func TestSitesAreBounded(t *testing.T) {
	var s Sites
	now := time.Now()
	name := func(i int) string { return fmt.Sprintf("site%d.example", i) }
	for i := range maxSites {
		s.Add(name(i), now.Add(time.Duration(i)*time.Second))
	}
	s.Add(name(5), now.Add(time.Hour)) // confirmed again: that needs no room
	if len(s.until) != maxSites || !s.Known(name(0), now) {
		t.Fatalf("%d sites, the first known: %v", len(s.until), s.Known(name(0), now))
	}
	s.Add(name(0), now.Add(time.Hour))
	s.Add("new.example", now.Add(time.Hour))
	s.Add("newer.example", now.Add(time.Hour))
	if len(s.until) != maxSites {
		t.Fatalf("%d sites", len(s.until))
	}
	for n, want := range map[string]bool{name(0): true, name(1): false, name(2): false, name(3): true, "new.example": true, "newer.example": true} {
		if s.Known(n, now) != want {
			t.Errorf("%s known: %v", n, !want)
		}
	}
}
