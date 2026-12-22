package sniff_test

import (
	"bytes"
	"encoding/hex"
	"fmt"
	"math/rand"
	"slices"
	"strings"
	"testing"

	"linkflow.local/mini-box/sniff"
	"linkflow.local/mini-box/sniff/snifftest"
)

var quicID = []byte{0x83, 0x94, 0xc8, 0xf0, 0x3e, 0x51, 0x57, 0x08}

// The client's first packet as RFC 9001 appendix A.2 and RFC 9369 appendix A.2 print it. The packets are
// sealed here and compared with the printed bytes, so neither side can be wrong in the same way as the other.
func TestQUICReadsTheExamplesOfTheRFCs(t *testing.T) {
	frame, err := hex.DecodeString("060040f1010000ed0303ebf8fa56f12939b9584a3896472ec40bb863cfd3e868" +
		"04fe3a47f06a2b69484c00000413011302010000c000000010000e00000b6578" +
		"616d706c652e636f6dff01000100000a00080006001d00170018001000070005" +
		"04616c706e000500050100000000003300260024001d00209370b2c9caa47fba" +
		"baf4559fedba753de171fa71f50f1ce15d43e994ec74d748002b000302030400" +
		"0d0010000e0403050306030203080408050806002d00020101001c0002400100" +
		"3900320408ffffffffffffffff05048000ffff07048000ffff08011001048000" +
		"75300901100f088394c8f03e51570806048000ffff")
	if err != nil {
		t.Fatal(err)
	}
	for _, tc := range []struct {
		version     uint32
		start, last string
	}{
		{snifftest.V1, "c000000001088394c8f03e5157080000449e7b9aec34d1b1c98dd7689fb8ec11", "e221af44860018ab0856972e194cd934"},
		{snifftest.V2, "d76b3343cf088394c8f03e5157080000449ea0c95e82ffe67b6abcdb4298b485", ""},
	} {
		packet := snifftest.Initial{Version: tc.version, ID: quicID, Number: 2, NumberSize: 4}.Seal(frame, 1200)
		if text := hex.EncodeToString(packet); !strings.HasPrefix(text, tc.start) || !strings.HasSuffix(text, tc.last) || len(packet) != 1200 {
			t.Errorf("version %x: %d bytes, %s ... %s", tc.version, len(packet), text[:64], text[len(text)-32:])
		}
		var q sniff.QUIC
		if got, st := q.Add(packet); st != sniff.Done || got != (sniff.Result{Name: "example.com", Protocol: "quic"}) {
			t.Errorf("version %x: %+v %v", tc.version, got, st)
		}
	}
}

// Whatever the order of the datagrams, the name is known with the last one that was missing and not before.
func TestQUICAcrossDatagrams(t *testing.T) {
	for _, version := range []uint32{snifftest.V1, snifftest.V2} {
		for _, id := range [][]byte{quicID, quicID[:1], bytes.Repeat(quicID, 3)[:20]} {
			for _, size := range []int{250, 1800, 4000, sniff.MaxPrefix} {
				for _, ech := range []bool{false, true} {
					flight := snifftest.Flight(version, id, snifftest.Hello("WWW.YouTube.com", ech, size))
					if want := (size + 799) / 800; len(flight) != want {
						t.Fatalf("%d bytes in %d datagrams, want %d", size, len(flight), want)
					}
					for turn := range len(flight) {
						order := slices.Concat(flight[turn:], flight[:turn])
						if turn%2 == 1 {
							slices.Reverse(order)
						}
						var q sniff.QUIC
						for i, datagram := range order {
							sent := bytes.Clone(datagram)
							got, st := q.Add(datagram)
							if !bytes.Equal(sent, datagram) {
								t.Fatal("the datagram was changed")
							}
							want, wantState := sniff.Result{Protocol: "quic"}, sniff.NeedMore
							if i == len(order)-1 {
								want, wantState = sniff.Result{Name: "www.youtube.com", Protocol: "quic", ECH: ech}, sniff.Done
							}
							if got != want || st != wantState {
								t.Fatalf("version %x, %d bytes, datagram %d of %d: %+v %v", version, size, i+1, len(order), got, st)
							}
							// The same again, as a client repeats what is not acknowledged.
							if again, state := q.Add(datagram); again != got || state != st {
								t.Fatalf("a repeated datagram changed %+v to %+v", got, again)
							}
						}
					}
				}
			}
		}
	}
}

func TestQUICCannotBeRead(t *testing.T) {
	good := snifftest.Flight(snifftest.V1, quicID, snifftest.Hello("a.test", false, 250))[0]
	edit := func(change func(b []byte)) []byte { b := bytes.Clone(good); change(b); return b }
	stun := append([]byte{0, 1, 0, 0, 0x21, 0x12, 0xa4, 0x42}, make([]byte, 12)...)
	for name, datagram := range map[string][]byte{
		"empty":             {},
		"text":              []byte("opaque"),
		"stun":              stun,
		"rtp":               append([]byte{0x80, 0x60}, make([]byte, 160)...),
		"short header":      append([]byte{0x41}, make([]byte, 60)...),
		"other version":     edit(func(b []byte) { b[4] = 0x1d }),
		"no version":        edit(func(b []byte) { b[4] = 0 }),
		"0-RTT":             edit(func(b []byte) { b[0] = b[0]&^0x30 | 0x10 }),
		"handshake":         edit(func(b []byte) { b[0] = b[0]&^0x30 | 0x20 }),
		"retry":             edit(func(b []byte) { b[0] |= 0x30 }),
		"altered":           edit(func(b []byte) { b[len(b)-1] ^= 1 }),
		"altered key":       edit(func(b []byte) { b[7] ^= 1 }),
		"no connection ID":  snifftest.Initial{Version: 1, NumberSize: 1}.Seal(snifftest.Crypto(0, snifftest.Hello("a.test", false, 0)), 1200),
		"long ID":           snifftest.Initial{Version: 1, ID: make([]byte, 21), NumberSize: 1}.Seal(snifftest.Crypto(0, snifftest.Hello("a.test", false, 0)), 1200),
		"length too large":  edit(func(b []byte) { b[16] |= 0x3f }),
		"token beyond end":  edit(func(b []byte) { b[15] = 0x3f; b[16] = 0 })[:40],
		"only the header":   good[:18],
		"cut in the middle": good[:700],
	} {
		var q sniff.QUIC
		if got, st := q.Add(datagram); st != sniff.Done || got != (sniff.Result{}) {
			t.Errorf("%s: %+v %v", name, got, st)
		}
	}
}

func TestQUICUnusualHellos(t *testing.T) {
	seal := func(frames []byte) []byte {
		return snifftest.Initial{Version: 1, ID: quicID, Token: make([]byte, 90), Number: 300, NumberSize: 2}.Seal(frames, 0)
	}
	plain := snifftest.Hello("a.test", false, 0)
	server := bytes.Clone(plain)
	server[0] = 2
	big := snifftest.Hello("a.test", false, sniff.MaxPrefix+1)
	for name, tc := range map[string]struct {
		datagram []byte
		want     sniff.Result
		state    sniff.Status
	}{
		"with a token":      {seal(snifftest.Crypto(0, plain)), sniff.Result{Name: "a.test", Protocol: "quic"}, sniff.Done},
		"no name":           {seal(snifftest.Crypto(0, snifftest.Hello("", false, 0))), sniff.Result{Protocol: "quic"}, sniff.Done},
		"an address":        {seal(snifftest.Crypto(0, snifftest.Hello("192.0.2.1", false, 0))), sniff.Result{Protocol: "quic"}, sniff.Done},
		"ech without name":  {seal(snifftest.Crypto(0, snifftest.Hello("", true, 0))), sniff.Result{Protocol: "quic", ECH: true}, sniff.Done},
		"not a ClientHello": {seal(snifftest.Crypto(0, server)), sniff.Result{Protocol: "quic"}, sniff.Done},
		"too long":          {seal(snifftest.Crypto(0, big[:500])), sniff.Result{Protocol: "quic", Limited: true}, sniff.Done},
		"a piece too far":   {seal(snifftest.Crypto(sniff.MaxPrefix, plain)), sniff.Result{Protocol: "quic", Limited: true}, sniff.Done},
		"only a ping":       {seal([]byte{1}), sniff.Result{Protocol: "quic"}, sniff.NeedMore},
		"piece past its packet": {seal(append(snifftest.Crypto(0, plain)[:5], 0x7f, 0xff, 1, 2)), sniff.Result{Protocol: "quic"},
			sniff.NeedMore},
		"another frame first": {seal(append([]byte{0x1c, 0, 0, 0}, snifftest.Crypto(0, plain)...)), sniff.Result{Protocol: "quic"}, sniff.NeedMore},
		// Behind the Initial packet: early data under keys of its own, and bytes that are no packet.
		"with early data": {slices.Concat(seal(snifftest.Crypto(0, plain[:9])), []byte{0xd0, 0, 0, 0, 1, 1, 7, 0, 3, 1, 2, 3},
			seal(snifftest.Crypto(9, plain[9:])), []byte{0, 0, 0}), sniff.Result{Name: "a.test", Protocol: "quic"}, sniff.Done},
	} {
		var q sniff.QUIC
		if got, st := q.Add(tc.datagram); st != tc.state || got != tc.want {
			t.Errorf("%s: %+v %v, want %+v %v", name, got, st, tc.want, tc.state)
		}
	}

	// What does not belong to the connection neither helps nor harms it.
	flight := snifftest.Flight(snifftest.V1, quicID, snifftest.Hello("a.test", false, 1500))
	other := snifftest.Flight(snifftest.V1, quicID[:7], snifftest.Hello("b.test", false, 1500))
	second := snifftest.Flight(snifftest.V2, quicID, snifftest.Hello("c.test", false, 1500))
	var q sniff.QUIC
	for i, datagram := range [][]byte{flight[0], other[1], second[1], []byte("stray"), flight[1]} {
		got, st := q.Add(datagram)
		if (st == sniff.Done) != (i == 4) || (got.Name == "a.test") != (i == 4) {
			t.Fatalf("datagram %d: %+v %v", i, got, st)
		}
	}
}

// Every beginning of a datagram, and damaged ones: no panic, and never a name that was not sent.
func TestQUICDamagedDatagrams(t *testing.T) {
	flight := snifftest.Flight(snifftest.V1, quicID, snifftest.Hello("a.test", false, 1500))
	for end := range flight[0] {
		var q sniff.QUIC
		if got, st := q.Add(flight[0][:end]); st != sniff.Done || got != (sniff.Result{}) {
			t.Fatalf("%d bytes: %+v %v", end, got, st)
		}
	}
	random := rand.New(rand.NewSource(1))
	for range 20000 {
		var q sniff.QUIC
		for _, datagram := range flight {
			b := bytes.Clone(datagram)
			for range random.Intn(4) {
				b[random.Intn([]int{24, len(b)}[random.Intn(2)])] = byte(random.Intn(256))
			}
			if got, _ := q.Add(b[:random.Intn(len(b)+1)]); got.Name != "" && got.Name != "a.test" {
				t.Fatalf("read %q", got.Name)
			}
		}
		// Frames of any content, properly sealed.
		frames := make([]byte, 1+random.Intn(60))
		random.Read(frames)
		frames[0] = 6
		var r sniff.QUIC
		r.Add(snifftest.Initial{Version: 1, ID: quicID, NumberSize: 1 + random.Intn(4)}.Seal(frames, 0))
	}
}

func BenchmarkQUIC(b *testing.B) {
	for _, size := range []int{300, 1800} {
		flight := snifftest.Flight(snifftest.V1, quicID, snifftest.Hello("www.youtube.com", true, size))
		b.Run(fmt.Sprintf("%d datagrams", len(flight)), func(b *testing.B) {
			b.ReportAllocs()
			for b.Loop() {
				var q sniff.QUIC
				for _, datagram := range flight {
					q.Add(datagram)
				}
			}
		})
	}
}
