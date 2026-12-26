package dnswire

import (
	"net/netip"
	"strings"
)

// MatchAddressAnswer is a conservative filter for optional resolver selection.
// A negative result does not reject the original packet: the caller keeps the
// original resolver. Only unambiguous A/AAAA sets for this question qualify.
// Match every address, even if the first already matches. A CNAME chain must
// be in order, short and acyclic, with no conflicting policy for its targets.
func MatchAddressAnswer(p []byte, allowIP func(netip.Addr) bool, allowAlias func(string) bool) bool {
	return matchSiteAnswer(p, allowIP, allowAlias, false, false)
}

// SingleLoopbackA recognises one A record for 127.0.0.1. Reject CNAMEs,
// service records, mixed sets and malformed packets.
func SingleLoopbackA(p []byte) bool {
	return len(p) >= headerSize && be.Uint16(p[6:]) == 1 &&
		MatchAddressAnswer(p, func(ip netip.Addr) bool {
			return ip == netip.AddrFrom4([4]byte{127, 0, 0, 1})
		}, nil)
}

// MatchSiteAnswer also handles service records for the same target. Only
// the direct resolver may return NODATA for an optional AAAA or service.
func MatchSiteAnswer(p []byte, allowIP func(netip.Addr) bool, allowAlias func(string) bool, allowEmpty bool) bool {
	return matchSiteAnswer(p, allowIP, allowAlias, true, allowEmpty)
}

func matchSiteAnswer(p []byte, allowIP func(netip.Addr) bool, allowAlias func(string) bool, services, allowEmpty bool) bool {
	// Standard response, no truncation and no error.
	if len(p) < headerSize || len(p) > maxMessage || be.Uint16(p[2:])&0xfa4f != qr || be.Uint16(p[4:]) != 1 || allowIP == nil {
		return false
	}
	q, off, ok := readQuestion(p)
	service := services && (q.typ == 64 || q.typ == 65)
	if !ok || (q.typ != 1 && q.typ != 28 && !service) {
		return false
	}
	const maxAliases = 8
	var parents [maxAliases]string
	nAlias := 0
	owner := q.name
	found := false
	n := int(be.Uint16(p[6:]))
	total := n + int(be.Uint16(p[8:])) + int(be.Uint16(p[10:]))
	// The optional optimisation should never need unbounded per-record work.
	if n > 64 || total > 128 {
		return false
	}
	for i := 0; i < total; i++ {
		start := off
		off = skipName(p, off)
		if off < 0 || off+10 > len(p) {
			return false
		}
		typ, class := be.Uint16(p[off:]), be.Uint16(p[off+2:])
		size := int(be.Uint16(p[off+8:]))
		data := off + 10
		off = data + size
		if off > len(p) {
			return false
		}
		if i >= n {
			// OPT carries the upper response code and the EDNS version.
			if typ == 41 && be.Uint16(p[data-6:]) != 0 {
				return false
			}
			continue
		}
		if class != 1 {
			return false
		}
		if typ == 46 { // RRSIG carries no address.
			continue
		}
		// The usual owner is a pointer to the question. Avoid decoding it per address.
		questionOwner := nAlias == 0 && p[start] == 0xc0 && p[start+1] == headerSize
		if !questionOwner && addressOwner(p, start) != owner {
			return false
		}
		switch typ {
		case 5:
			if found || nAlias == maxAliases || allowAlias == nil || skipName(p, data) != off {
				return false
			}
			target := addressOwner(p, data)
			if target == "" || target == owner || !allowAlias(target) {
				return false
			}
			for _, previous := range parents[:nAlias] {
				if previous == target {
					return false
				}
			}
			parents[nAlias] = owner
			nAlias++
			owner = target
		case q.typ:
			if service {
				if !matchService(p[data:off], allowIP) {
					return false
				}
				found = true
				continue
			}
			if q.typ == 1 && size != 4 || q.typ == 28 && size != 16 {
				return false
			}
			ip, ok := netip.AddrFromSlice(p[data:off])
			if !ok || ip.Is4In6() || !allowIP(ip) {
				return false
			}
			found = true
		default:
			return false
		}
	}
	return (found || allowEmpty && q.typ != 1) && off == len(p)
}

// Only ServiceMode for the owner itself is unambiguous. A different
// target would require a separate routing decision. Check every IP hint.
func matchService(data []byte, allowIP func(netip.Addr) bool) bool {
	if len(data) < 3 || be.Uint16(data) == 0 || data[2] != 0 {
		return false
	}
	last := -1
	for data = data[3:]; len(data) != 0; {
		if len(data) < 4 {
			return false
		}
		key, length := int(be.Uint16(data)), int(be.Uint16(data[2:]))
		if key <= last || length > len(data)-4 {
			return false
		}
		value := data[4 : 4+length]
		data, last = data[4+length:], key
		if key != 4 && key != 6 {
			continue
		}
		width := 4
		if key == 6 {
			width = 16
		}
		if length == 0 || length%width != 0 {
			return false
		}
		for ; len(value) != 0; value = value[width:] {
			ip, _ := netip.AddrFromSlice(value[:width])
			if ip.Is4In6() || !allowIP(ip) {
				return false
			}
		}
	}
	return true
}

// EachAddress calls use for every IN A and AAAA record in the answer section of a reply that Exchange returned,
// aliases included: the resolver has already followed them. A malformed packet yields what precedes the fault.
func EachAddress(p []byte, use func(netip.Addr, uint32)) {
	_, off, ok := readQuestion(p)
	if !ok {
		return
	}
	for range int(be.Uint16(p[6:])) {
		if off = skipName(p, off); off < 0 || off+10 > len(p) {
			return
		}
		typ, class, ttl := be.Uint16(p[off:]), be.Uint16(p[off+2:]), be.Uint32(p[off+4:])
		data := off + 10
		if off = data + int(be.Uint16(p[off+8:])); off > len(p) {
			return
		}
		if class == 1 && (typ == 1 && off-data == 4 || typ == 28 && off-data == 16) {
			ip, _ := netip.AddrFromSlice(p[data:off])
			use(ip.Unmap(), ttl)
		}
	}
}

// Decode a name only after skipName has checked its boundaries and pointers.
// A pointer back to the question is common. Do not match an embedded dot in
// a wire label as a separator between two labels.
func addressOwner(p []byte, off int) string {
	var name strings.Builder
	for hops := 0; hops < 256 && off < len(p); hops++ {
		length := int(p[off])
		if length == 0 {
			return name.String()
		}
		if length >= 192 {
			off = int(be.Uint16(p[off:]) & 0x3fff)
			continue
		}
		off++
		if name.Len() > 0 {
			name.WriteByte('.')
		}
		for _, c := range p[off : off+length] {
			switch {
			case c >= 'A' && c <= 'Z':
				c += 'a' - 'A'
			case c >= 'a' && c <= 'z', c >= '0' && c <= '9', c == '-', c == '_':
			default:
				return ""
			}
			name.WriteByte(c)
		}
		off += length
	}
	return ""
}
