// Package policy evaluates ordered destination rules without doing DNS or I/O.
package policy

import (
	"fmt"
	"net/netip"
	"slices"
	"strings"
)

// Action is the explicit disposition of a flow.
type Action string

const (
	Direct Action = "direct"
	Proxy  Action = "proxy"
	Block  Action = "block"
)

func (a Action) valid() bool { return a == Direct || a == Proxy || a == Block }

// Rule matches any listed exact name, suffix (including its apex), or prefix.
// Network and Ports further restrict the match. A transport-only rule applies
// to every destination. Use the fallback for an unconditional action.
// Outbound names the proxy exit a Proxy rule uses; "" is the primary node.
type Rule struct {
	Action   Action   `json:"action"`
	Outbound string   `json:"outbound,omitempty"`
	Domains  []string `json:"domains,omitempty"`
	Suffixes []string `json:"suffixes,omitempty"`
	CIDRs    []string `json:"cidrs,omitempty"`
	Network  string   `json:"network,omitempty"`
	Ports    []uint16 `json:"ports,omitempty"`
}

// Route is a decision with the proxy exit it uses: Outbound is set only for Proxy, and "" there is the
// primary node. The fallback always uses the primary node.
type Route struct {
	Action   Action
	Outbound string
}

// ValidOutbound reports whether tag can name a proxy exit: 1 to 32 lower-case ASCII letters, digits or
// hyphens, starting with a letter, other than an action name.
func ValidOutbound(tag string) bool {
	if len(tag) == 0 || len(tag) > 32 || tag[0] < 'a' || tag[0] > 'z' || Action(tag).valid() {
		return false
	}
	for i := 0; i < len(tag); i++ {
		c := tag[i]
		if !(c >= 'a' && c <= 'z') && !(c >= '0' && c <= '9') && c != '-' {
			return false
		}
	}
	return true
}

type filter struct {
	action   Action
	outbound string
	network  string
	ports    []uint16
}

type prefixRule struct {
	prefix netip.Prefix
	rule   int
}

// Each length appears once, in order of the first rule that uses it.
// Once a match outranks that rule, no later length can improve it.
type prefixMask struct {
	bits, first int
}

// Table is immutable after Compile and safe for concurrent decisions.
// Index entries are rule numbers sorted in declaration order.
type Table struct {
	fallback         Action
	filters          []filter
	outbounds        []string // the exits the rules name, each once, in order of first use
	anyHost          []int
	exact, suffix    map[string][]int
	starts           *rangeStarts
	ranges           []prefixRule // disjoint, sorted by first address
	prefixes         map[netip.Prefix][]int
	v4Masks, v6Masks []prefixMask
	firstSuffix      int
}

// Compile requires an explicit fallback and validates even shadowed rules.
func Compile(rules []Rule, fallback Action) (*Table, error) {
	if !fallback.valid() {
		return nil, fmt.Errorf("invalid fallback %q", fallback)
	}
	t := &Table{
		fallback:    fallback,
		firstSuffix: len(rules),
		filters:     make([]filter, len(rules)),
		exact:       make(map[string][]int),
		suffix:      make(map[string][]int),
	}
	count := 0
	for i := range rules {
		count += len(rules[i].CIDRs)
	}
	list := make([]prefixRule, 0, count)
	var v4 [33]bool
	var v6 [129]bool
	for i, r := range rules {
		if !r.Action.valid() {
			return nil, fmt.Errorf("rules[%d]: invalid action %q", i, r.Action)
		}
		if r.Network != "" && r.Network != "tcp" && r.Network != "udp" {
			return nil, fmt.Errorf("rules[%d]: invalid network %q", i, r.Network)
		}
		if slices.Contains(r.Ports, 0) {
			return nil, fmt.Errorf("rules[%d]: invalid port 0", i)
		}
		if r.Outbound != "" {
			if r.Action != Proxy || !ValidOutbound(r.Outbound) {
				return nil, fmt.Errorf("rules[%d]: an exit belongs to a proxy rule and needs a valid tag", i)
			}
			if !slices.Contains(t.outbounds, r.Outbound) {
				t.outbounds = append(t.outbounds, r.Outbound)
			}
		}
		ports := slices.Clone(r.Ports)
		slices.Sort(ports)
		t.filters[i] = filter{r.Action, r.Outbound, r.Network, slices.Compact(ports)}
		if len(r.Domains)+len(r.Suffixes)+len(r.CIDRs) == 0 {
			if r.Network == "" && len(ports) == 0 {
				return nil, fmt.Errorf("rules[%d]: missing match conditions", i)
			}
			t.anyHost = append(t.anyHost, i)
			continue
		}
		for j, s := range r.Domains {
			name, ok := domain(s)
			if !ok {
				return nil, fmt.Errorf("rules[%d].domains[%d]: invalid domain", i, j)
			}
			t.exact[name] = append(t.exact[name], i)
		}
		for j, s := range r.Suffixes {
			name, ok := domain(strings.TrimPrefix(s, "."))
			if !ok {
				return nil, fmt.Errorf("rules[%d].suffixes[%d]: invalid suffix", i, j)
			}
			t.suffix[name] = append(t.suffix[name], i)
			t.firstSuffix = min(t.firstSuffix, i)
		}
		for j, s := range r.CIDRs {
			p, err := netip.ParsePrefix(s)
			if err != nil || p != p.Masked() {
				return nil, fmt.Errorf("rules[%d].cidrs[%d]: expected a network prefix", i, j)
			}
			if p.Addr().Is4In6() {
				// A masked IPv4-mapped prefix necessarily includes all 96 marker bits.
				p = netip.PrefixFrom(p.Addr().Unmap(), p.Bits()-96)
			}
			list = append(list, prefixRule{p, i})
			n := p.Bits()
			if p.Addr().Is4() {
				if !v4[n] {
					t.v4Masks = append(t.v4Masks, prefixMask{n, i})
					v4[n] = true
				}
			} else if !v6[n] {
				t.v6Masks = append(t.v6Masks, prefixMask{n, i})
				v6[n] = true
			}
		}
	}
	t.indexPrefixes(list)
	return t, nil
}

// The shipped ranges do not overlap but use dozens of masks. A single
// predecessor lookup suffices. Keep the mask index for a few masks or
// overlapping rules, where first applicable rule wins (not longest prefix).
func (t *Table) indexPrefixes(list []prefixRule) {
	if len(list) == 0 {
		return
	}
	if (len(t.v4Masks) == 0 || len(t.v4Masks) >= 4) && (len(t.v6Masks) == 0 || len(t.v6Masks) >= 4) {
		slices.SortFunc(list, func(a, b prefixRule) int {
			if d := a.prefix.Addr().Compare(b.prefix.Addr()); d != 0 {
				return d
			}
			return a.rule - b.rule
		})
		disjoint := true
		for i := 1; i < len(list); i++ {
			if list[i-1].prefix.Contains(list[i].prefix.Addr()) {
				disjoint = false
				break
			}
		}
		if disjoint {
			t.ranges = list
			t.starts = indexRangeStarts(list)
			return
		}
	}
	// Breaking address ties by rule number preserves the original priority of duplicate prefixes.
	t.prefixes = make(map[netip.Prefix][]int)
	for _, entry := range list {
		t.prefixes[entry.prefix] = append(t.prefixes[entry.prefix], entry.rule)
	}
}

// rangeStarts[k] is the first prefix whose first octet sorts at or
// after k. IPv4 precedes IPv6, as in netip.Addr.Compare. The last slot
// is the end of the list. Keep this optional accelerator near 1 KiB.
type rangeStarts [2*256 + 1]uint16

func rangeKey(ip netip.Addr) int {
	if ip.Is4() {
		return int(ip.As4()[0])
	}
	return 256 + int(ip.As16()[0])
}

func indexRangeStarts(list []prefixRule) *rangeStarts {
	if len(list) < 512 || len(list) >= 1<<16 {
		return nil // small packs and those whose end cannot fit in uint16
	}
	starts := new(rangeStarts)
	next := 0
	for i, r := range list {
		key := rangeKey(r.prefix.Addr())
		for next <= key {
			starts[next] = uint16(i)
			next++
		}
	}
	for ; next < len(starts); next++ {
		starts[next] = uint16(len(list))
	}
	return starts
}

// Find the last prefix starting at or before ip. Only starts in this
// bucket need searching, but a wider prefix may span empty buckets:
// lo-1 may be in an earlier bucket. The caller still checks Contains.
func (t *Table) predecessor(ip netip.Addr) int {
	lo, hi := 0, len(t.ranges)
	if t.starts != nil {
		key := rangeKey(ip)
		lo, hi = int(t.starts[key]), int(t.starts[key+1])
	}
	for lo < hi {
		mid := lo + (hi-lo)/2
		if ip.Less(t.ranges[mid].prefix.Addr()) {
			hi = mid
		} else {
			lo = mid + 1
		}
	}
	return lo - 1
}

// domain accepts ASCII host names (including IDNA A-labels), with an optional
// root dot. Validate before folding case so Unicode cannot become an ASCII alias.
func domain(s string) (string, bool) {
	s = strings.TrimSuffix(s, ".")
	if len(s) == 0 || len(s) > 253 {
		return "", false
	}
	numeric := true
	for label := range strings.SplitSeq(s, ".") {
		if len(label) == 0 || len(label) > 63 || label[0] == '-' || label[len(label)-1] == '-' {
			return "", false
		}
		for i := 0; i < len(label); i++ {
			c := label[i]
			if c >= '0' && c <= '9' {
				continue
			}
			if c != '-' && !(c >= 'a' && c <= 'z') && !(c >= 'A' && c <= 'Z') {
				return "", false
			}
			numeric = false
		}
	}
	if numeric {
		return "", false
	}
	return strings.ToLower(s), true
}

// Decide uses the first matching rule across all indexes. A host may be
// omitted if ip is known. A missing table or malformed flow is blocked.
func (t *Table) Decide(host string, ip netip.Addr, network string, port uint16) Action {
	route, _ := t.decide(host, ip, network, port)
	return route.Action
}

// DecideFallback is Decide that also reports whether no rule matched and the fallback decided. DNS uses it
// to tell a name a rule lists from a name only the fallback sends somewhere.
func (t *Table) DecideFallback(host string, ip netip.Addr, network string, port uint16) (Action, bool) {
	route, fallback := t.decide(host, ip, network, port)
	return route.Action, fallback
}

// DecideRoute is DecideFallback with the proxy exit of the matching rule.
func (t *Table) DecideRoute(host string, ip netip.Addr, network string, port uint16) (Route, bool) {
	return t.decide(host, ip, network, port)
}

// Outbounds lists the proxy exits the rules name, each once, in order of first use. The engine refuses a
// table whose exits it was not given.
func (t *Table) Outbounds() []string {
	if t == nil {
		return nil
	}
	return slices.Clone(t.outbounds)
}

func (t *Table) decide(host string, ip netip.Addr, network string, port uint16) (Route, bool) {
	if t == nil || !t.fallback.valid() || (network != "tcp" && network != "udp") || port == 0 || ip.Zone() != "" {
		return Route{Action: Block}, false
	}
	ip = ip.Unmap()
	if host != "" {
		name, ok := domain(host)
		if !ok {
			addr, err := netip.ParseAddr(host)
			if err != nil || addr.Zone() != "" || (ip.IsValid() && ip != addr.Unmap()) {
				return Route{Action: Block}, false
			}
			ip = addr.Unmap()
		}
		host = name
	} else if !ip.IsValid() {
		return Route{Action: Block}, false
	}

	best := len(t.filters)
	consider := func(ids []int) {
		for _, id := range ids {
			if id >= best {
				break
			}
			f := t.filters[id]
			if f.network != "" && f.network != network {
				continue
			}
			if len(f.ports) > 0 {
				if _, ok := slices.BinarySearch(f.ports, port); !ok {
					continue
				}
			}
			best = id
			break
		}
	}
	consider(t.anyHost)
	if host != "" {
		consider(t.exact[host])
		for host != "" && best > t.firstSuffix {
			consider(t.suffix[host])
			_, host, _ = strings.Cut(host, ".")
		}
	}
	if ip.IsValid() && best > 0 {
		masks := t.v6Masks
		if ip.Is4() {
			masks = t.v4Masks
		}
		if len(t.ranges) != 0 {
			if len(masks) > 0 && masks[0].first < best {
				i := t.predecessor(ip)
				if i >= 0 && t.ranges[i].prefix.Contains(ip) {
					consider([]int{t.ranges[i].rule})
				}
			}
		} else {
			for _, m := range masks {
				if m.first >= best {
					break
				}
				consider(t.prefixes[netip.PrefixFrom(ip, m.bits).Masked()])
			}
		}
	}
	if best == len(t.filters) {
		return Route{Action: t.fallback}, true
	}
	f := t.filters[best]
	return Route{Action: f.action, Outbound: f.outbound}, false
}
