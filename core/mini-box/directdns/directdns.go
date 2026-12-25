// Package directdns answers the questions that do not go through a node: for a domestic site, for the node itself, and for
// what only the local network knows. They all go to one public resolver, and where that is blocked, broken or slow nothing
// domestic opened and the node was not found. The network the phone is on has resolvers of its own.
//
// The public resolver stays the first to be asked, and usually the only one. The network's own are asked
//
//   - first, for names that mean something only on the local network;
//   - as well, when the public one has not answered for a second. A lost packet is all it takes, so it is asked again too;
//   - as well, when it answers that there is no such name: it may be one of a company's own. That counts only if it leads to
//     a private address, because some providers answer every misspelled name with an advertisement.
//
// Names that belong to a node's side are never asked here: that is decided before.
package directdns

import (
	"context"
	"errors"
	"net/netip"
	"slices"
	"strings"
	"sync/atomic"
	"time"
)

const (
	patience = time.Second            // for one resolver, before the others are asked as well
	again    = 2 * time.Second        // later, everybody once more, and again as much later
	grace    = 500 * time.Millisecond // for somebody who knows better than "no such name"
	most     = 2                      // of a network's resolvers
)

// localNames mean something only on the local network.
var localNames = []string{"local", "lan", "home.arpa", "localhost", "internal", "localdomain"}

// routerNames are where routers show their settings. Only the router itself knows its own address; elsewhere some of them
// are ordinary sites.
var routerNames = []string{
	"tplogin.cn", "melogin.cn", "falogin.cn", "miwifi.com", "tendawifi.com", "wifi.cmcc", "tplinkwifi.net", "tplinklogin.net",
	"routerlogin.net", "routerlogin.com", "router.asus.com", "asusrouter.com", "homerouter.cpe", "mywifiext.net", "fritz.box",
}

// LocalNames are the names of both lists, which go directly. The App has the same (BUILTIN_LAN_DOMAIN_SUFFIXES).
func LocalNames() []string { return slices.Concat(localNames, routerNames) }

// IsLocal tells whether name is one of them, or below one.
func IsLocal(name string) bool { return matches(name, localNames) || matches(name, routerNames) }

// Resolvers are the current network's own. The zero value, and nil, know none.
type Resolvers struct{ current atomic.Pointer[network] }

type network struct {
	own    []netip.AddrPort
	silent atomic.Bool // the public one did not answer here when it was last asked
}

// Set takes the resolvers of the network that is used from now on.
func (r *Resolvers) Set(own []netip.AddrPort) {
	r.current.Store(&network{own: slices.Clone(own[:min(len(own), most)])})
}

func (r *Resolvers) get() *network {
	if r != nil {
		if n := r.current.Load(); n != nil {
			return n
		}
	}
	return &network{}
}

// Reply is what an answer says.
type Reply struct {
	Code      int // DNS response code
	Addresses []netip.Addr
}

const (
	codeSuccess = 0
	codeNoName  = 3
)

// Question is one question, in the form its core has it in.
type Question[R any] struct {
	Name   string
	Node   bool // for the address of a node, which is never one of the local network
	Public netip.AddrPort
	// Ask sends it to one resolver and returns the answer, or an error at the latest when its context ends.
	Ask  func(context.Context, netip.AddrPort) (R, error)
	Read func(R) Reply
}

// ErrNoAnswer: whoever answered was not to be believed.
var ErrNoAnswer = errors.New("directdns: no usable answer")

type answer[R any] struct {
	reply  R
	err    error
	public bool
}

// Ask returns the best answer. It ends with its context at the latest.
func Ask[R any](ctx context.Context, r *Resolvers, q Question[R]) (R, error) {
	n := r.get()
	own := slices.DeleteFunc(slices.Clone(n.own), func(a netip.AddrPort) bool { return a == q.Public })
	knows := len(own) != 0 // somebody else to ask
	silent := knows && n.silent.Load()
	local := knows && matches(q.Name, localNames)
	first := local || knows && matches(q.Name, routerNames) // the network's own are asked first

	ctx, cancel := context.WithCancel(ctx)
	defer cancel()
	answers := make(chan answer[R], 3*(1+len(own))) // nobody waits to hand one in
	waiting, waitingOwn := 0, 0
	ask := func(to netip.AddrPort) {
		waiting++
		go func() {
			ctx := ctx
			if silent && to == q.Public {
				// The network's own answer sooner. This only tells whether they are still needed.
				later, done := context.WithTimeout(context.WithoutCancel(ctx), patience)
				defer done()
				ctx = later
			}
			reply, err := q.Ask(ctx, to)
			if to == q.Public && err == nil {
				n.silent.Store(false)
			}
			answers <- answer[R]{reply, err, to == q.Public}
		}()
	}
	var askedPublic time.Time
	askedOwn := false
	askPublic := func() {
		if askedPublic.IsZero() {
			askedPublic = time.Now()
		}
		ask(q.Public)
	}
	askOwn := func() {
		askedOwn = true
		waitingOwn += len(own)
		for _, a := range own {
			ask(a)
		}
	}
	if !first {
		askPublic()
	}
	if first || silent {
		askOwn()
	}
	timer := time.NewTimer(patience)
	defer timer.Stop()

	var last *answer[R]              // what there is if nothing better comes
	noName, answered := false, false // the public one says so, or says anything
	for round := 0; ; {
		select {
		case <-ctx.Done():
			if last != nil && last.err == nil {
				return last.reply, nil
			}
			var none R
			return none, ctx.Err()
		case <-timer.C:
			if last != nil && last.err == nil && q.Read(last.reply).Code == codeNoName {
				return last.reply, nil
			}
			if round++; round <= 2 {
				askPublic()
				askOwn()
				timer.Reset(again)
			}
			continue
		case a := <-answers:
			waiting--
			if !a.public {
				waitingOwn--
			}
			if a.err != nil {
				if last == nil {
					last = &a
				}
				break
			}
			answered = answered || a.public
			switch said := q.Read(a.reply); {
			case said.Code == codeSuccess && (a.public || first || q.believes(said, noName)):
				// Resolver priority never relaxes the address policy for a node. Reject an
				// unusable answer here so a local name is not retried on a public resolver.
				if q.Node && !q.believes(said, !a.public && noName) {
					var none R
					return none, ErrNoAnswer
				}
				if !a.public && !answered && !askedPublic.IsZero() && time.Since(askedPublic) >= patience {
					n.silent.Store(true)
				}
				return a.reply, nil
			case said.Code == codeSuccess: // not to be believed
			case said.Code == codeNoName && (a.public || !noName):
				noName = noName || a.public
				last = &a
				timer.Reset(grace)
			case last == nil || last.err != nil:
				last = &a
			}
		}
		// That did not settle it. Whoever has not been asked yet may know.
		if !askedOwn {
			askOwn()
		}
		if askedPublic.IsZero() && !(local && last != nil && last.err == nil) {
			askPublic()
		}
		if waiting == 0 || noName && waitingOwn == 0 {
			if last == nil {
				var none R
				return none, ErrNoAnswer
			}
			return last.reply, last.err
		}
	}
}

// believes checks node addresses from every resolver and site addresses from fallback resolvers.
func (q Question[R]) believes(said Reply, noName bool) bool {
	private := func(a netip.Addr) bool { return a.IsPrivate() || a.IsLinkLocalUnicast() }
	if q.Node {
		// A network that wants a login first leads every name to itself.
		return !noName && !slices.ContainsFunc(said.Addresses, func(a netip.Addr) bool { return private(a) || !a.IsGlobalUnicast() })
	}
	return !noName || len(said.Addresses) != 0 && !slices.ContainsFunc(said.Addresses, func(a netip.Addr) bool { return !private(a) })
}

func matches(name string, list []string) bool {
	name = strings.ToLower(strings.TrimSuffix(name, "."))
	return slices.ContainsFunc(list, func(s string) bool {
		return name == s || strings.HasSuffix(name, "."+s)
	})
}
