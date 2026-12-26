package dnswire

import (
	"bytes"
	"net/netip"
	"slices"
	"strings"
	"testing"
)

// The questions of mini-box's own, and what it reads in the answers.

func TestAskBuildsAPlainQuestion(t *testing.T) {
	want := append([]byte{0, 0, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0}, "\x03www\x04shop\x07example\x00\x00\x06\x00\x01"...)
	got := Ask("www.shop.example", 6, netip.Prefix{})
	if !bytes.Equal(got, want) {
		t.Fatalf("got %x", got)
	}
	if name, err := Question(got); err != nil || name != "www.shop.example" {
		t.Fatalf("it is not a question that can be sent: %q, %v", name, err)
	}
}

// RFC 7871: family, the length of the subnet, scope zero, and no more of the address than that.
func TestAskForAVisitor(t *testing.T) {
	for subnet, want := range map[string][]byte{
		"203.0.113.0/24":   {0, 1, 24, 0, 203, 0, 113},
		"203.0.113.77/24":  {0, 1, 24, 0, 203, 0, 113}, // never the address itself
		"203.0.112.0/20":   {0, 1, 20, 0, 203, 0, 112},
		"203.0.113.77/20":  {0, 1, 20, 0, 203, 0, 112},
		"2001:db8:12::/48": {0, 2, 48, 0, 0x20, 0x01, 0x0d, 0xb8, 0, 0x12},
	} {
		q := Ask("shop.example", 1, netip.MustParsePrefix(subnet))
		if _, err := Question(q); err != nil {
			t.Fatalf("%s: %v", subnet, err)
		}
		_, end, _ := readQuestion(q)
		opt := append([]byte{0, 0, 41, 0x04, 0xd0, 0, 0, 0, 0, 0, byte(4 + len(want)), 0, 8, 0, byte(len(want))}, want...)
		if !bytes.Equal(q[end:], opt) || q[11] != 1 {
			t.Errorf("%s: %x, want %x", subnet, q[end:], opt)
		}
	}
}

func TestAskRefusesWhatIsNoName(t *testing.T) {
	long := strings.Repeat("a", 64)
	for _, name := range []string{"", ".", "a..example", ".example", "example.", long + ".example", strings.Repeat("abcdefg.", 32) + "example"} {
		if q := Ask(name, 1, netip.Prefix{}); q != nil {
			t.Errorf("%q: %x", name, q)
		}
	}
	name := strings.Repeat("a", 63) + "." + strings.Repeat("b", 63) + "." + strings.Repeat("c", 63) + "." + strings.Repeat("d", 61)
	if got, err := Question(Ask(name, 1, netip.Prefix{})); err != nil || got != name {
		t.Errorf("the longest name there is: %q, %v", got, err)
	}
}

func rr(owner []byte, typ uint16, data []byte) []byte {
	out := append(bytes.Clone(owner), byte(typ>>8), byte(typ), 0, 1, 0, 0, 0, 60, byte(len(data)>>8), byte(len(data)))
	return append(out, data...)
}

func wire(name string) []byte {
	var out []byte
	for _, label := range strings.Split(name, ".") {
		out = append(append(out, byte(len(label))), label...)
	}
	return append(out, 0)
}

func zoneData(primary string) []byte {
	return append(append(wire(primary), wire("hostmaster.example")...), make([]byte, 20)...)
}

// answered puts these records into the answer and the authority section of a reply.
func answered(query []byte, answers, authorities [][]byte) []byte {
	reply := bytes.Clone(query)
	be.PutUint16(reply[2:], 0x8180)
	be.PutUint16(reply[6:], uint16(len(answers)))
	be.PutUint16(reply[8:], uint16(len(authorities)))
	return append(reply, slices.Concat(slices.Concat(answers...), slices.Concat(authorities...))...)
}

var toQuestion = []byte{0xc0, headerSize}

func TestAliases(t *testing.T) {
	q := Ask("www.shop.example", 1, netip.Prefix{})
	address := rr(wire("edge.cdn.example"), 1, []byte{203, 0, 113, 9})
	first := rr(toQuestion, 5, wire("www.shop.example.CDN.example"))
	second := rr(wire("www.shop.example.cdn.example"), 5, wire("edge.cdn.example"))
	for name, c := range map[string]struct {
		reply []byte
		want  []string
	}{
		"none":                  {answered(q, [][]byte{rr(toQuestion, 1, []byte{203, 0, 113, 9})}, nil), nil},
		"two, in lower case":    {answered(q, [][]byte{first, second, address}, nil), []string{"www.shop.example.cdn.example", "edge.cdn.example"}},
		"without an address":    {answered(q, [][]byte{first}, [][]byte{rr(wire("cdn.example"), 6, zoneData("ns.example"))}), []string{"www.shop.example.cdn.example"}},
		"not an answer":         {answered(q, nil, [][]byte{first}), nil},
		"of another class":      {answered(q, [][]byte{append(append(bytes.Clone(toQuestion), 0, 5, 0, 3, 0, 0, 0, 60, 0, 9), wire("example")...)}, nil), nil},
		"cut off in the second": {answered(q, [][]byte{first, second}, nil)[:len(q)+len(first)+20], []string{"www.shop.example.cdn.example"}},
		"longer than it says":   {answered(q, [][]byte{append(rr(toQuestion, 5, wire("cdn.example"))[:len(toQuestion)+9], append([]byte{5}, wire("cdn.example")...)...)}, nil), nil},
		"nothing":               {nil, nil},
	} {
		if got := Aliases(c.reply); !slices.Equal(got, c.want) {
			t.Errorf("%s: %q, want %q", name, got, c.want)
		}
	}
}

func TestFound(t *testing.T) {
	alias, address := rr(toQuestion, 5, wire("cdn.example")), rr(wire("cdn.example"), 1, []byte{203, 0, 113, 9})
	for name, c := range map[string]struct {
		typ         uint16
		answers     [][]byte
		authorities [][]byte
		want        bool
	}{
		"an address":                {1, [][]byte{address}, nil, true},
		"behind an alias":           {1, [][]byte{alias, address}, nil, true},
		"an alias alone":            {1, [][]byte{alias}, nil, false},
		"nothing":                   {1, nil, nil, false},
		"another kind":              {65, [][]byte{alias, address}, nil, false},
		"only in the other section": {1, nil, [][]byte{address}, false},
	} {
		if got := Found(answered(Ask("www.shop.example", c.typ, netip.Prefix{}), c.answers, c.authorities)); got != c.want {
			t.Errorf("%s: %v", name, got)
		}
	}
}

func TestZone(t *testing.T) {
	q := Ask("www.shop.example", 6, netip.Prefix{})
	own := rr(wire("Shop.example"), 6, zoneData("Dns9.hichina.com"))
	for name, c := range map[string]struct {
		reply         []byte
		zone, primary string
	}{
		"its own":               {answered(q, [][]byte{rr(toQuestion, 6, zoneData("ns.example"))}, nil), "www.shop.example", "ns.example"},
		"one above":             {answered(q, nil, [][]byte{own}), "shop.example", "dns9.hichina.com"},
		"behind an alias":       {answered(q, [][]byte{rr(toQuestion, 5, wire("cdn.example"))}, [][]byte{rr(wire("cdn.example"), 6, zoneData("ns.cdn.example"))}), "cdn.example", "ns.cdn.example"},
		"the first of two":      {answered(q, [][]byte{own}, [][]byte{rr(wire("cdn.example"), 6, zoneData("ns.cdn.example"))}), "shop.example", "dns9.hichina.com"},
		"none":                  {answered(q, nil, nil), "", ""},
		"cut off in the name":   {answered(q, nil, [][]byte{own})[:len(q)+20], "", ""},
		"a name longer than it": {answered(q, nil, [][]byte{rr(wire("shop.example"), 6, []byte{3, 'n', 's'})}), "", ""},
		"only the primary":      {answered(q, nil, [][]byte{rr(wire("shop.example"), 6, wire("ns.example"))}), "", ""},
		"missing SOA field":     {answered(q, nil, [][]byte{rr(wire("shop.example"), 6, append(append(wire("ns.example"), 0), make([]byte, 16)...))}), "", ""},
		"nothing":               {nil, "", ""},
	} {
		if zone, primary := Zone(c.reply); zone != c.zone || primary != c.primary {
			t.Errorf("%s: %q and %q", name, zone, primary)
		}
	}
}

// Whatever comes in, it is read within its bounds.
func TestReadingBrokenAnswers(t *testing.T) {
	q := Ask("www.shop.example", 1, netip.Prefix{})
	whole := answered(q, [][]byte{rr(toQuestion, 5, wire("cdn.example")), rr(wire("cdn.example"), 6, zoneData("ns.example"))}, nil)
	for n := range whole {
		Aliases(whole[:n])
		Zone(whole[:n])
		broken := bytes.Clone(whole)
		for _, b := range []byte{0, 1, 63, 64, 0xc0, 0xff} {
			broken[n] = b
			Aliases(broken)
			Zone(broken)
		}
	}
}

func TestNothing(t *testing.T) {
	for _, q := range [][]byte{Ask("shop.example", 65, netip.Prefix{}), Ask("shop.example", 65, netip.MustParsePrefix("203.0.113.0/24"))} {
		q[0], q[1] = 7, 9
		reply := Nothing(q)
		want, _ := parseQuery(q)
		if truncated, valid := matchReply(reply, 0x0709, want); truncated || !valid {
			t.Fatalf("no answer to the question: %x", reply)
		}
		if reply[3]&0x0f != 0 || be.Uint16(reply[6:]) != 0 || be.Uint16(reply[10:]) != 0 {
			t.Fatalf("it says more than that there is none: %x", reply)
		}
	}
	if NoIPv6(Ask("shop.example", 65, netip.Prefix{})) != nil {
		t.Fatal("NoIPv6 answers for other kinds")
	}
}
