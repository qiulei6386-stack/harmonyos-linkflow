package minibox

import (
	"context"
	"net/netip"
	"slices"
	"strings"
	"time"

	"linkflow.local/mini-box/directdns"
	"linkflow.local/mini-box/dnswire"
	"linkflow.local/mini-box/policy"
)

// A site on no list was taken for a domestic one only if its address was domestic for the node as well. But many domestic
// sites have servers abroad for visitors from there, and that is what a node is. They went through the node although their
// servers at home are much closer.
//
// Together with the question for such a name the node's resolver is therefore asked what it would tell a visitor from home.
// That visitor is anybody in Config.HomeSubnet, never this device or its network. The second question goes out with the
// first one, on the connection that is open anyway, and its answer as a rule comes with the first one's.
//
// A domestic address for visitors from home is not enough: Google, Apple and others have such servers too, and they stay on
// the node. The site must also be that of a domestic company:
//
//   - what it leads to abroad is on the domestic list, usually the name of a Chinese CDN. What it leads to at home says
//     nothing, foreign companies use Chinese CDNs there;
//   - or the primary name server of the site's own zone is on that list.
//
// Only then the direct resolver hears the name. Whatever goes wrong, the first answer is used as it was before, a little
// later. What was found out is remembered (directdns.Sites): this happens about once a day for each name.
const (
	homeViewPatience = 400 * time.Millisecond  // for the second answer, once the first one is there
	homeZoneLimit    = 1500 * time.Millisecond // to find the zone
	homeZoneNames    = 3                       // the name, and as many above it as this leaves
	maxHomeViews     = 128                     // at the same time
)

// homeView is one name seen from home. All that is asked about the name at the same time, its addresses and the record of
// its service, gets the same verdict: they must not lead to different servers.
type homeView struct {
	cancel  context.CancelFunc
	waiters int           // under the engine's lock
	abroad  chan []byte   // takes the first answer that is not that of a domestic site
	judged  chan struct{} // closed once home is set
	home    bool          // the site is to be asked for at home
}

// viewFromHome joins the view of name, or starts it. The caller leaves it again. nil: it is known not to be a domestic
// site, or this cannot be found out.
func (e *Engine) viewFromHome(name string, epoch uint64) *homeView {
	if e.homeDomains == nil || !e.homeSubnet.IsValid() || !strings.Contains(name, ".") || e.sites.Abroad(name, time.Now()) {
		return nil
	}
	e.mu.Lock()
	defer e.mu.Unlock()
	v := e.dnsViews[name]
	if v == nil {
		if e.state.Closed || e.dnsEpoch != epoch || len(e.dnsViews) >= maxHomeViews {
			return nil
		}
		ctx, cancel := context.WithCancel(context.Background())
		v = &homeView{cancel: cancel, abroad: make(chan []byte, 1), judged: make(chan struct{})}
		if e.dnsViews == nil {
			e.dnsViews = map[string]*homeView{}
		}
		e.dnsViews[name] = v
		go e.judgeFromHome(ctx, v, name, epoch)
	}
	v.waiters++
	return v
}

func (e *Engine) leaveView(name string, v *homeView) {
	e.mu.Lock()
	defer e.mu.Unlock()
	if v.waiters--; v.waiters == 0 {
		v.cancel()
		if e.dnsViews[name] == v {
			delete(e.dnsViews, name)
		}
	}
}

// isHome waits for the verdict. abroad is the answer that the node got.
func (v *homeView) isHome(ctx context.Context, abroad []byte) bool {
	select {
	case v.abroad <- abroad:
	default: // another kind of record was there first, and leads to the same place
	}
	select {
	case <-v.judged:
		return v.home
	case <-ctx.Done():
		return false
	}
}

func (e *Engine) judgeFromHome(ctx context.Context, v *homeView, name string, epoch uint64) {
	defer close(v.judged)
	onNode := func(ctx context.Context, q []byte) ([]byte, error) {
		return e.askOnShare(ctx, q, epoch, policy.Route{Action: policy.Proxy}, e.proxyDNS)
	}
	ask := func(ctx context.Context, kind uint16, host string, visitor netip.Prefix) []byte {
		q := dnswire.Ask(host, kind, visitor)
		var reply []byte
		var err error
		if kind == 6 && host != name {
			// Sibling aliases often ask the very same parents at once.
			// Share only outstanding probes, never an application's SOA
			// query (its own rule may select a different resolver).
			reply, err = e.batchIn(ctx, q, epoch, &e.dnsParents, onNode)
		} else {
			reply, err = onNode(ctx, q)
		}
		if err != nil || !conclusive(reply) {
			return nil
		}
		return reply
	}
	seen := make(chan []byte, 1)
	go func() { seen <- ask(ctx, 1, name, e.homeSubnet) }()
	var abroad, home []byte
	select {
	case abroad = <-v.abroad:
	case <-ctx.Done():
		return
	}
	patience := time.NewTimer(homeViewPatience)
	defer patience.Stop()
	select {
	case home = <-seen:
	case <-patience.C:
	case <-ctx.Done():
	}
	if home == nil {
		return // not found out, and not remembered
	}
	sure := true
	if e.domesticAnswer(home) {
		ctx, cancel := context.WithTimeout(ctx, homeZoneLimit)
		defer cancel()
		v.home, sure = e.ofHomeCompany(name, abroad, func(zone string) []byte { return ask(ctx, 6, zone, netip.Prefix{}) })
	}
	if sure && !v.home {
		e.sites.AddAbroad(name, time.Now())
	}
}

// ofHomeCompany tells whether the DNS shows that a site belongs to a domestic company. sure: it does, or it does not.
func (e *Engine) ofHomeCompany(name string, abroad []byte, zoneOf func(string) []byte) (yes, sure bool) {
	aliases := dnswire.Aliases(abroad)
	if slices.ContainsFunc(aliases, e.listedAtHome) {
		return true, true
	}
	// Without a CNAME we normally learn the enclosing zone from one
	// question. Only ask the parents when it was inconclusive (a CDN
	// can redirect just the SOA query). With an alias, ask in parallel
	// as before to avoid adding a round trip to the common CDN path.
	proof := func(r []byte) (bool, bool) {
		zone, primary := dnswire.Zone(r)
		if !strings.Contains(zone, ".") || (zone != name && !strings.HasSuffix(name, "."+zone)) {
			return false, false
		}
		return e.listedAtHome(primary), true
	}
	first, left := name, homeZoneNames
	if len(aliases) == 0 {
		r := zoneOf(name)
		if r == nil {
			return false, false
		}
		if local, found := proof(r); found {
			return local, true
		}
		_, first, _ = strings.Cut(first, ".")
		left--
	}
	var asked []chan []byte
	for at := first; strings.Contains(at, ".") && len(asked) < left; _, at, _ = strings.Cut(at, ".") {
		reply := make(chan []byte, 1)
		go func() { reply <- zoneOf(at) }()
		asked = append(asked, reply)
	}
	for _, reply := range asked {
		r := <-reply
		if r == nil {
			return false, false
		}
		if local, found := proof(r); found {
			return local, true
		}
	}
	return false, true
}

// listedAtHome: on the domestic list, and not one of the names that go direct because they are local ones.
func (e *Engine) listedAtHome(name string) bool {
	action, unlisted := e.table.DecideFallback(name, netip.Addr{}, "udp", 53)
	return action == policy.Direct && !unlisted && !directdns.IsLocal(name) && e.homeDomains != nil &&
		e.homeDomains.Decide(name, netip.Addr{}, "udp", 53) == policy.Direct
}

// conclusive tells an answer, be it that there is no such name, from a resolver's failure.
func conclusive(reply []byte) bool { code := reply[3] & 0x0f; return code == 0 || code == 3 }
