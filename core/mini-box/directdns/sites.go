package directdns

import (
	"strings"
	"sync"
	"time"
)

// Sites are the domestic sites that are on no list, as far as they are known. A site on no list is asked for through the
// node, and if the answer is a domestic address, then the direct resolver is asked as well and its answer is used. That was
// done again each time an answer expired and after every change of the network, and while the node was down such a site did
// not open at all.
//
// A site for which both had a domestic address is remembered here, and only the direct resolver is asked for it from then
// on. It has heard the name before, so it learns nothing new. As soon as it says anything that does not fit a domestic site,
// the name is dropped and asked for in full again. The same happens after a week.
//
// The names are kept in memory only, and only for cores with the very same rules. The zero value is ready for use.
type Sites struct {
	mu    sync.Mutex
	until map[string]time.Time // on the wall clock, which goes on while the device sleeps
}

const (
	maxSites  = 512
	keepSites = 7 * 24 * time.Hour
)

// Known tells whether name turned out to be a domestic site.
func (s *Sites) Known(name string, now time.Time) bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	until, ok := s.until[site(name)]
	return ok && now.Before(until)
}

// Add takes a name on no list for which both the node's resolver and the direct one have just had a domestic address.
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
