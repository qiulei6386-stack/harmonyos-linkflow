package platform

import (
	"crypto/sha256"
	"encoding/hex"
)

// Medium is the kind of link the OS reports.
type Medium string

const (
	WiFi      Medium = "wifi"
	Cellular  Medium = "cellular"
	Ethernet  Medium = "ethernet"
	OtherLink Medium = "other"
	// A VPN interface (this tunnel's own utun/tun/Wintun, or another app's VPN). It is never a physical
	// network, so it never moves the engine.
	VirtualLink Medium = "vpn"
)

// NetworkEventKind is what the OS reported.
type NetworkEventKind string

const (
	NetAvailable   NetworkEventKind = "available"   // a network is usable; with Default it carries default traffic now
	NetChanged     NetworkEventKind = "changed"     // properties of a network changed
	NetLost        NetworkEventKind = "lost"        // one network went away
	NetUnavailable NetworkEventKind = "unavailable" // no network at all
)

// NetworkEvent is one OS network callback.
type NetworkEvent struct {
	Kind NetworkEventKind
	// The OS handle of the network: netId, interface LUID or interface name. It only feeds an opaque
	// token and is never kept or passed on as it is. Where the OS keeps one handle across an address
	// change, add the address to it. Not needed for NetUnavailable.
	ID     string
	Medium Medium
	// The OS sends default traffic, and the engine's own sockets, over this network now.
	Default bool
	// The order of the callback, stamped when the OS delivered it (Session.Stamp, or any counter that
	// only grows). Only default reports and global outages supersede other links. Zero means the host forwards
	// callbacks in the order the OS delivered them and does not stamp them.
	Seq uint64
}

type verdict int

const (
	verdictApply verdict = iota
	verdictDuplicate
	verdictReordered
	verdictVirtual
	verdictSecondary
	verdictStale
	verdictInvalid
)

// networkState follows the physical default network as the engine knows it. The zero value is
// "offline, no network known": until the OS names a default network nothing may be dialed.
//
// Only a change of the default network's identity, or of whether there is one, reaches the engine. A
// report of the current network (again, or with new properties), a network that does not carry
// default traffic, a VPN interface, the loss of a network that is no longer current, and an event
// older than one already handled never do.
type networkState struct {
	token     string // the current default network; the last one while offline
	online    bool
	lastSeq   uint64            // newest default report or global outage, not the last arbitrary callback
	lost      map[string]uint64 // per-link losses newer than lastSeq
	lossFloor uint64            // oldest callbacks that cannot safely be admitted after overflow
}

// Keep a bounded history for links lost before their default report arrived.
// A delayed assertion for such a link can supersede the previous default, but
// must never bring a disconnected link online. No handles or wall clocks kept.
const maxLostLinks = 64

func (n *networkState) rememberLoss(token string, seq uint64) {
	if n.lost == nil {
		n.lost = make(map[string]uint64)
	}
	if seq <= n.lost[token] || seq <= n.lossFloor {
		return
	}
	if len(n.lost) >= maxLostLinks && n.lost[token] == 0 {
		oldest, key := seq, ""
		for k, v := range n.lost {
			if v < oldest {
				oldest, key = v, k
			}
		}
		n.lossFloor = oldest
		if key == "" {
			return
		}
		delete(n.lost, key)
	}
	n.lost[token] = seq
}

// Only a newer assertion about the default can retire all earlier loss records.
func (n *networkState) acceptDefault(token string, seq uint64) bool {
	if seq == 0 {
		return true
	}
	n.lastSeq = seq
	valid := seq > n.lossFloor && seq > n.lost[token]
	for k, v := range n.lost {
		if v <= seq {
			delete(n.lost, k)
		}
	}
	return valid
}

func (n *networkState) offline() (verdict, string, bool) {
	if !n.online {
		return verdictDuplicate, "", false
	}
	n.online = false
	return verdictApply, n.token, false
}

// NetworkToken is the opaque identity the engine gets for a network: stable for one OS handle,
// without carrying the handle itself.
func NetworkToken(id string) string {
	sum := sha256.Sum256([]byte(id))
	return "net-" + hex.EncodeToString(sum[:8])
}

func (n *networkState) next(ev NetworkEvent) (verdict, string, bool) {
	switch ev.Kind {
	case NetAvailable, NetChanged, NetLost, NetUnavailable:
	default:
		return verdictInvalid, "", false
	}
	if ev.Medium == VirtualLink {
		return verdictVirtual, "", false
	}
	if ev.Seq != 0 && ev.Seq <= n.lastSeq {
		return verdictReordered, "", false
	}
	if ev.Kind == NetUnavailable {
		n.acceptDefault("", ev.Seq)
		return n.offline()
	}
	if ev.ID == "" {
		return verdictInvalid, "", false
	}
	if ev.Kind != NetLost && !ev.Default {
		return verdictSecondary, "", false
	}
	token := NetworkToken(ev.ID)
	current := n.online && token == n.token
	if ev.Kind == NetLost {
		if ev.Seq != 0 {
			n.rememberLoss(token, ev.Seq)
		}
		if !current {
			// An older or secondary network went away (often after its successor was reported), or
			// the current one is already known to be gone.
			return verdictStale, "", false
		}
		return n.offline()
	}
	if !n.acceptDefault(token, ev.Seq) {
		return n.offline()
	}
	if current {
		return verdictDuplicate, "", false
	}
	n.token, n.online = token, true
	return verdictApply, token, true
}
