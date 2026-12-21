// Package dnswire validates and forwards single-question DNS messages.
package dnswire

import (
	"encoding/binary"
	"errors"
	"strings"
)

const (
	headerSize = 12
	maxMessage = 65535
	qr         = 0x8000
	tc         = 0x0200
)

var (
	errQuery = errors.New("invalid DNS query")
	errReply = errors.New("invalid DNS reply")
	be       = binary.BigEndian
)

type question struct {
	name       string
	typ, class uint16
}

// Question returns a lowercase ASCII name without a trailing dot (or "." for
// the root). Only ordinary IN queries with an optional EDNS(0) OPT are accepted.
func Question(packet []byte) (string, error) {
	q, err := parseQuery(packet)
	return q.name, err
}

func parseQuery(p []byte) (question, error) {
	// Only RD, AD and CD can be set by a client.
	if len(p) < headerSize || len(p) > maxMessage || be.Uint16(p[2:])&^0x0130 != 0 ||
		be.Uint16(p[4:]) != 1 || be.Uint32(p[6:]) != 0 {
		return question{}, errQuery
	}
	q, off, ok := readQuestion(p)
	if !ok {
		return question{}, errQuery
	}
	switch be.Uint16(p[10:]) {
	case 0:
		if off == len(p) {
			return q, nil
		}
	case 1:
		// Root owner, OPT type, zero extended RCODE and EDNS version.
		if len(p)-off >= 11 && p[off] == 0 && be.Uint16(p[off+1:]) == 41 &&
			be.Uint16(p[off+5:]) == 0 && be.Uint16(p[off+7:])&^0x8000 == 0 &&
			int(be.Uint16(p[off+9:])) == len(p)-off-11 &&
			validOptions(p[off+11:]) {
			return q, nil
		}
	}
	return question{}, errQuery
}

func validOptions(data []byte) bool {
	for len(data) > 0 {
		if len(data) < 4 {
			return false
		}
		n := 4 + int(be.Uint16(data[2:]))
		if n > len(data) {
			return false
		}
		data = data[n:]
	}
	return true
}

// The first name has no earlier name to point to. Reject binary labels and
// embedded separators so two distinct wire names cannot share a policy key.
func readQuestion(p []byte) (question, int, bool) {
	var name strings.Builder
	off := headerSize
	for {
		if off >= len(p) || off-headerSize >= 255 {
			return question{}, 0, false
		}
		n := int(p[off])
		off++
		if n == 0 {
			break
		}
		if n > 63 || off+n > len(p) {
			return question{}, 0, false
		}
		if name.Len() != 0 {
			name.WriteByte('.')
		}
		for _, c := range p[off : off+n] {
			switch {
			case c >= 'A' && c <= 'Z':
				c += 'a' - 'A'
			case c >= 'a' && c <= 'z', c >= '0' && c <= '9', c == '-', c == '_', c == '*' && n == 1:
			default:
				return question{}, 0, false
			}
			name.WriteByte(c)
		}
		off += n
	}
	if off+4 > len(p) {
		return question{}, 0, false
	}
	if name.Len() == 0 {
		name.WriteByte('.')
	}
	q := question{name.String(), be.Uint16(p[off:]), be.Uint16(p[off+2:])}
	// IXFR and AXFR may need multiple reply messages.
	switch q.typ {
	case 0, 41, 251, 252, 65535:
		return question{}, 0, false
	}
	return q, off + 4, q.class == 1
}

// matchReply checks the complete question before trusting even a TC bit.
// A truncated UDP packet can end partway through its resource records.
func matchReply(p []byte, id uint16, want question) (truncated, valid bool) {
	if len(p) < headerSize || len(p) > maxMessage || be.Uint16(p) != id ||
		be.Uint16(p[2:])&0xf840 != qr || be.Uint16(p[4:]) != 1 {
		return false, false
	}
	got, off, ok := readQuestion(p)
	if !ok || got != want {
		return false, false
	}
	if be.Uint16(p[2:])&tc != 0 {
		return true, true
	}
	// Validate record boundaries without decoding or rewriting opaque RDATA.
	count := int(be.Uint16(p[6:])) + int(be.Uint16(p[8:])) + int(be.Uint16(p[10:]))
	for i := 0; i < count; i++ {
		off = skipName(p, off)
		if off < 0 || off+10 > len(p) {
			return false, false
		}
		n := int(be.Uint16(p[off+8:]))
		off += 10 + n
		if off > len(p) {
			return false, false
		}
	}
	return false, off == len(p)
}

// Follow only backward compression pointers and bound work on malformed input.
func skipName(p []byte, off int) int {
	end, ceiling, size := -1, off, 1
	for hops := 0; hops < 256 && off < len(p); hops++ {
		n := int(p[off])
		switch {
		case n == 0:
			if end >= 0 {
				return end
			}
			return off + 1
		case n <= 63:
			size += n + 1
			if size > 255 {
				return -1
			}
			off += n + 1
		case n >= 192 && off+1 < len(p):
			ptr := int(be.Uint16(p[off:]) & 0x3fff)
			if ptr < headerSize || ptr >= ceiling {
				return -1
			}
			if end < 0 {
				end = off + 2
			}
			off, ceiling = ptr, ptr
		default:
			return -1
		}
	}
	return -1
}
