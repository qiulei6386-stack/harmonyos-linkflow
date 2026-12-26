package dnswire

import (
	"net/netip"
	"strings"
)

// Ask builds a question of this side's own about name, which is as Question returns it. With a subnet the resolver is asked
// for what it tells a visitor from there (RFC 7871). nil: that is no name.
func Ask(name string, typ uint16, visitor netip.Prefix) []byte {
	q := make([]byte, headerSize, headerSize+len(name)+2+4+optSize+4+4+16)
	q[2], q[5] = 1, 1 // recursion desired, one question
	for label := range strings.SplitSeq(name, ".") {
		if len(label) == 0 || len(label) > 63 {
			return nil
		}
		q = append(append(q, byte(len(label))), label...)
	}
	if q = append(q, 0); len(q)-headerSize > 255 {
		return nil
	}
	q = append(q, byte(typ>>8), byte(typ), 0, 1)
	if visitor.IsValid() {
		family := byte(1)
		if visitor.Addr().Is6() {
			family = 2
		}
		network := visitor.Masked().Addr().AsSlice()[:(visitor.Bits()+7)/8]
		n := byte(4 + len(network))
		q[11] = 1
		q = append(q, 0, 0, 41, 0x04, 0xd0, 0, 0, 0, 0, 0, 4+n, 0, 8, 0, n, 0, family, byte(visitor.Bits()), 0)
		q = append(q, network...)
	}
	return q
}

// eachRecord calls use for the IN records in the answer and the authority section of a reply that Exchange returned, until
// it says that this is enough. owner and data are offsets. A malformed packet yields what precedes the fault.
func eachRecord(p []byte, use func(answer bool, owner int, typ uint16, data, end int) bool) {
	if len(p) < headerSize {
		return
	}
	_, off, ok := readQuestion(p)
	if !ok {
		return
	}
	answers := int(be.Uint16(p[6:]))
	for i := range answers + int(be.Uint16(p[8:])) {
		owner := off
		if off = skipName(p, off); off < 0 || off+10 > len(p) {
			return
		}
		typ, class, data := be.Uint16(p[off:]), be.Uint16(p[off+2:]), off+10
		if off = data + int(be.Uint16(p[off+8:])); off > len(p) {
			return
		}
		if class == 1 && !use(i < answers, owner, typ, data, off) {
			return
		}
	}
}

// Found tells whether an answer has a record of the kind in the question, and not only aliases or nothing.
func Found(p []byte) (found bool) {
	q, _, _ := readQuestion(p)
	eachRecord(p, func(answer bool, _ int, typ uint16, _, _ int) bool {
		found = answer && typ == q.typ
		return answer && !found
	})
	return found
}

// Aliases are the names that the one in the question leads to, in the order of the answer.
func Aliases(p []byte) (names []string) {
	eachRecord(p, func(answer bool, _ int, typ uint16, data, end int) bool {
		if answer && typ == 5 && skipName(p, data) == end {
			names = append(names, addressOwner(p, data))
		}
		return answer
	})
	return names
}

// Zone reads the answer to a question for the SOA record: the zone that it is about, and the zone's primary name server. For
// a name that is not itself a zone the resolver names the one it is in. Both are empty if there is none.
func Zone(p []byte) (zone, primary string) {
	eachRecord(p, func(_ bool, owner int, typ uint16, data, end int) bool {
		if typ != 6 {
			return true
		}
		// Both names must be followed by the five 32-bit fields.
		if next := skipName(p, data); next > 0 && next < end-20 && skipName(p, next) == end-20 {
			zone, primary = addressOwner(p, owner), addressOwner(p, data)
		}
		return false
	})
	return zone, primary
}
