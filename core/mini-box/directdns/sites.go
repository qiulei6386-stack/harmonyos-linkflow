package directdns

import (
	"hash/maphash"
	"strings"
	"sync"
	"time"
)

// Sites are the domestic sites that are on no list, as far as they are known. A site on no list is asked for through the
// node. If it looks like a domestic one from there, then the direct resolver is asked as well and its answer is used. That
// was done again each time an answer expired and after every change of the network, and while the node was down such a site
// did not open at all.
//
// A site for which the direct resolver had a domestic address as well is remembered here, and only that one is asked for it
// from then on. It has heard the name before, so it learns nothing new. As soon as it says anything that does not fit a
// domestic site, the name is dropped and asked for in full again. The same happens after a week.
//
// To find out whether a site with servers abroad is a domestic one takes another question. The names that turned out not to
// be are remembered as well, for a day.
//
// The names are kept in memory only, and only for cores with the very same rules. The zero value is ready for use.
type Sites struct {
	mu     sync.Mutex
	until  map[string]time.Time // on the wall clock, which goes on while the device sleeps
	abroad map[uint64]int64     // by hash, there are many of them; in seconds of the same clock
	seed   maphash.Seed
}

const (
	maxSites   = 512
	keepSites  = 7 * 24 * time.Hour
	maxAbroad  = 1024
	keepAbroad = 24 * time.Hour
)

// Known tells whether name turned out to be a domestic site.
func (s *Sites) Known(name string, now time.Time) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	until, ok := s.until[site(name)]
	return ok && now.Before(until)
}

// Add takes a name on no list that looks like a domestic site through the node, and for which the direct resolver has just
// had a domestic address.
func (s *Sites) Add(name string, now time.Time) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.until == nil {
		s.until = make(map[string]time.Time)
	}
	name = site(name)
	if _, known := s.until[name]; !known && len(s.until) >= maxSites {
		oldest, first := "", time.Time{}
		for n, until := range s.until {
			if first.IsZero() || until.Before(first) {
				oldest, first = n, until
			}
		}
		delete(s.until, oldest)
	}
	s.until[name] = now.Round(0).Add(keepSites) // else it would be compared by a clock that stops while the device sleeps
	if s.abroad != nil {
		delete(s.abroad, maphash.String(s.seed, name))
	}
}

// Abroad tells whether name turned out not to be a domestic site.
func (s *Sites) Abroad(name string, now time.Time) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.abroad == nil {
		return false
	}
	left := s.abroad[maphash.String(s.seed, site(name))] - now.Unix()
	return 0 < left && left <= int64(keepAbroad/time.Second) // more if the clock was set back
}

// AddAbroad takes a name on no list that is not that of a domestic site.
func (s *Sites) AddAbroad(name string, now time.Time) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.abroad == nil {
		s.abroad, s.seed = make(map[uint64]int64), maphash.MakeSeed()
	}
	key := maphash.String(s.seed, site(name))
	if _, known := s.abroad[key]; !known && len(s.abroad) >= maxAbroad {
		oldest, first := uint64(0), int64(0)
		for k, until := range s.abroad {
			if first == 0 || until < first {
				oldest, first = k, until
			}
		}
		delete(s.abroad, oldest)
	}
	s.abroad[key] = now.Add(keepAbroad).Unix()
}

// Drop forgets a name if what the direct resolver answered, with this response code, says that it is no domestic site. That
// the resolver failed says nothing.
func (s *Sites) Drop(name string, code int) {
	if code != codeSuccess && code != codeNoName {
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.until, site(name))
}

func site(name string) string { return strings.ToLower(strings.TrimSuffix(name, ".")) }
