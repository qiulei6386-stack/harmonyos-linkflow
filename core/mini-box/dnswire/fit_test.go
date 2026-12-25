package dnswire

import (
	"bytes"
	"testing"
)

func fitQuery(offered int) []byte {
	q := []byte{0x12, 0x34, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 4, 's', 'i', 't', 'e', 4, 't', 'e', 's', 't', 0, 0, 1, 0, 1}
	if offered > 0 {
		q[11] = 1
		q = append(q, 0, 0, 41, byte(offered>>8), byte(offered), 0, 0, 0, 0, 0, 0)
	}
	return q
}

// fitReply has an alias first and then addresses, one authority record and one more.
func fitReply(addresses int) []byte {
	r := fitQuery(0)
	be.PutUint16(r[2:], 0x8180)
	be.PutUint16(r[6:], uint16(addresses+1))
	be.PutUint16(r[8:], 1)
	be.PutUint16(r[10:], 1)
	r = append(r, 0xc0, 12, 0, 5, 0, 1, 0, 0, 0, 60, 0, 6, 3, 'w', 'w', 'w', 0xc0, 12)
	for i := range addresses {
		r = append(r, 0xc0, byte(len(fitQuery(0))+12), 0, 1, 0, 1, 0, 0, 0, 60, 0, 4, 203, 0, byte(i>>8), byte(i))
	}
	r = append(r, 0xc0, 12, 0, 2, 0, 1, 0, 0, 0, 60, 0, 2, 0xc0, 12)
	return append(r, 0, 0, 41, 2, 0, 0, 0, 0, 0, 0, 0)
}

func TestFit(t *testing.T) {
	const head, alias, address = 27, 18, 16
	for _, tc := range []struct {
		name                     string
		offered, addresses       int
		limit, size, wantAnswers int // size 0: the reply as it is
	}{
		{"short", 0, 5, 1352, 0, 0},
		{"just fits", 0, (512 - head - alias - 14 - 11) / address, 1352, 0, 0},
		{"long", 0, 60, 1352, head + alias + 29*address, 30},
		{"long, and the asker offers room", 4096, 60, 1352, 0, 0},
		{"longer than a packet", 4096, 200, 1352, head + alias + 81*address + optSize, 82},
		{"longer than what is offered", 1232, 100, 1352, head + alias + 73*address + optSize, 74},
		{"an offer below what everybody takes", 100, 60, 1352, head + alias + 28*address + optSize, 29},
	} {
		query, reply := fitQuery(tc.offered), fitReply(tc.addresses)
		got := Fit(query, reply, tc.limit)
		if tc.size == 0 {
			if !bytes.Equal(got, reply) {
				t.Errorf("%s: %d bytes of %d", tc.name, len(got), len(reply))
			}
			continue
		}
		q, err := parseQuery(query)
		if err != nil {
			t.Fatal(err)
		}
		if truncated, valid := matchReply(got, 0x1234, q); !truncated || !valid {
			t.Errorf("%s: truncated=%t valid=%t", tc.name, truncated, valid)
		}
		whole := bytes.Clone(got)
		whole[2] &^= tc_ // without the bit every record has to be there
		if truncated, valid := matchReply(whole, 0x1234, q); truncated || !valid {
			t.Errorf("%s: what is left is no whole reply", tc.name)
		}
		if len(got) != tc.size || int(be.Uint16(got[6:])) != tc.wantAnswers || be.Uint16(got[8:]) != 0 || (be.Uint16(got[10:]) == 1) != (tc.offered > 0) {
			t.Errorf("%s: %d bytes, %d answers, want %d and %d; %x", tc.name, len(got), be.Uint16(got[6:]), tc.size, tc.wantAnswers, got[:12])
		}
		if !bytes.Equal(got[12:head+alias], reply[12:head+alias]) {
			t.Errorf("%s: other answers", tc.name)
		}
	}
	// Nothing here may be read beyond its end.
	reply := fitReply(60)
	for i := range reply {
		Fit(fitQuery(0), reply[:i], 100)
		Fit(fitQuery(4096)[:min(i, 38)], reply, 100)
	}
}

const tc_ = byte(tc >> 8)
