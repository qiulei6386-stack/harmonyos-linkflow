package directdns

import (
	"fmt"
	"testing"
	"time"
)

// Names that turned out not to be domestic sites are remembered as well, for a day, so that this is not found out again
// each time an answer expires.
func TestSitesAbroad(t *testing.T) {
	var s Sites
	now := time.Now()
	abroad := func(what, name string, at time.Time, want bool) {
		t.Helper()
		if got := s.Abroad(name, at); got != want {
			t.Errorf("%s: %q abroad: %v", what, name, got)
		}
	}
	abroad("nothing yet", "news.example", now, false)
	s.AddAbroad("News.example.", now)
	abroad("after it was added", "news.example", now, true)
	abroad("as a DNS message has it", "NEWS.example.", now, true)
	abroad("a name below it", "www.news.example", now, false)
	abroad("within the day", "news.example", now.Add(24*time.Hour-2*time.Second), true)
	abroad("after a day", "news.example", now.Add(24*time.Hour+time.Second), false)
	abroad("the clock was set back", "news.example", now.Add(-time.Hour), false)
	if s.Known("news.example", now) {
		t.Error("it is a domestic site as well")
	}
	s.Drop("news.example", codeSuccess)
	abroad("only domestic sites are dropped", "news.example", now, true)
	s.Add("NEWS.example", now)
	abroad("it is a domestic site now", "news.example", now, false)
}

func TestSitesAbroadAreBounded(t *testing.T) {
	var s Sites
	now := time.Now()
	name := func(i int) string { return fmt.Sprintf("site%d.example", i) }
	for i := range maxAbroad {
		s.AddAbroad(name(i), now.Add(time.Duration(i)*time.Second))
	}
	s.AddAbroad(name(5), now.Add(time.Hour)) // again: that needs no room
	if len(s.abroad) != maxAbroad || !s.Abroad(name(0), now) {
		t.Fatalf("%d names, the first known: %v", len(s.abroad), s.Abroad(name(0), now))
	}
	s.AddAbroad("new.example", now.Add(time.Hour))
	s.AddAbroad("newer.example", now.Add(time.Hour))
	if len(s.abroad) != maxAbroad {
		t.Fatalf("%d names", len(s.abroad))
	}
	at := now.Add(time.Hour)
	for n, want := range map[string]bool{name(0): false, name(1): false, name(2): true, name(5): true, "new.example": true, "newer.example": true} {
		if s.Abroad(n, at) != want {
			t.Errorf("%s abroad: %v", n, !want)
		}
	}
	// The domestic ones have their own room.
	s.Add("shop.example", now)
	if !s.Known("shop.example", now) || len(s.abroad) != maxAbroad {
		t.Error("a domestic site took the place of another name")
	}
}
