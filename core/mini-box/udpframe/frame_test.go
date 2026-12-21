package udpframe

import (
	"bytes"
	"encoding/binary"
	"encoding/hex"
	"net/netip"
	"testing"
)

// Fixed synthetic vectors computed independently with explicit IPv4 and IPv6
// pseudo-headers. The odd request is "abcde" and the even reply is "xyz123".
const (
	request4 = "450000210000400040114e8ec0000201c63364099c400035000d4d596162636465"
	reply4   = "450000220000400040114e8dc6336409c000020100359c40000e524078797a313233"
	request6 = "60000000000d114020010db800000000000000000000000120010db80002000000000000000000099c400035000dde196162636465"
	reply6   = "60000000000e114020010db800020000000000000000000920010db800000000000000000000000100359c40000ee30078797a313233"
)

func decode(t testing.TB, s string) []byte {
	t.Helper()
	p, err := hex.DecodeString(s)
	if err != nil {
		t.Fatal(err)
	}
	return p
}

func TestVectors(t *testing.T) {
	for _, tc := range []struct {
		name, request, reply, source, dest, zero string
		header, max                              int
	}{
		{"v4", request4, reply4, "192.0.2.1:40000", "198.51.100.9:53", "7726", 20, 65507},
		{"v6", request6, reply6, "[2001:db8::1]:40000", "[2001:db8:2::9]:53", "07e7", 40, 65527},
	} {
		t.Run(tc.name, func(t *testing.T) {
			packet := decode(t, tc.request)
			d, err := Parse(packet)
			if err != nil {
				t.Fatal(err)
			}
			if d.Source.String() != tc.source || d.Destination.String() != tc.dest || string(d.Payload) != "abcde" {
				t.Fatalf("wrong datagram: %+v", d)
			}
			response := []byte("xyz123")
			reply, err := d.Reply(response)
			if err != nil {
				t.Fatal(err)
			}
			clear(response)
			if !bytes.Equal(reply, decode(t, tc.reply)) {
				t.Fatalf("unexpected wire reply %x", reply)
			}
			if !bytes.Equal(packet, decode(t, tc.request)) {
				t.Fatal("input packet changed")
			}
			// A computed zero checksum must be represented by all ones on the wire.
			reply, err = d.Reply(decode(t, tc.zero))
			if err != nil || binary.BigEndian.Uint16(reply[tc.header+6:]) != 0xffff {
				t.Fatalf("zero checksum reply %x, %v", reply, err)
			}
			if _, err := Parse(reply); err != nil {
				t.Fatal(err)
			}
			for _, length := range []int{0, 1, 2, 3, 127, 128, tc.max - 1, tc.max} {
				body := bytes.Repeat([]byte{0xff}, length)
				result, err := d.Reply(body)
				if err != nil {
					t.Fatal(err)
				}
				parsed, err := Parse(result)
				if err != nil || parsed.Source != d.Destination || parsed.Destination != d.Source || !bytes.Equal(parsed.Payload, body) {
					t.Fatalf("length %d: round trip failed, %v", length, err)
				}
			}
			if result, err := d.Reply(make([]byte, tc.max+1)); err != ErrLength || result != nil {
				t.Fatal("accepted oversized payload")
			}
			for n := 0; n < len(packet); n++ {
				if _, err := Parse(packet[:n]); err == nil {
					t.Fatalf("accepted %d-byte truncation", n)
				}
			}
			if _, err := Parse(append(packet, 0)); err != ErrLength {
				t.Fatal("accepted trailing byte")
			}
			clear(packet[tc.header+6 : tc.header+8])
			_, err = Parse(packet)
			if (tc.header == 20 && err != nil) || (tc.header == 40 && err != ErrChecksum) {
				t.Fatalf("unexpected zero UDP checksum result: %v", err)
			}
		})
	}
}

func TestRejectPackets(t *testing.T) {
	for _, tc := range []struct {
		name, input string
		offset      int
		replacement byte
		want        error
	}{
		{"version", request4, 0, 0x70, ErrUnsupported},
		{"options", request4, 0, 0x46, ErrUnsupported},
		{"IPv4 length", request4, 3, 20, ErrLength},
		{"more fragments", request4, 6, 0x20, ErrFragment},
		{"fragment offset", request4, 7, 1, ErrFragment},
		{"TTL", request4, 8, 0, ErrUnsupported},
		{"TCP", request4, 9, 6, ErrUnsupported},
		{"IP checksum", request4, 10, 0, ErrChecksum},
		{"UDP checksum", request4, 32, 0, ErrChecksum},
		{"short UDP", request4, 25, 7, ErrLength},
		{"IPv6 payload length", request6, 5, 12, ErrLength},
		{"fragment header", request6, 6, 44, ErrFragment},
		{"extension", request6, 6, 0, ErrUnsupported},
		{"hop limit", request6, 7, 0, ErrUnsupported},
		{"multicast", request6, 24, 0xff, ErrEndpoint},
		{"pseudo-header", request6, 39, 7, ErrChecksum},
		{"UDP length", request6, 45, 14, ErrLength},
		{"UDP checksum v6", request6, 52, 0, ErrChecksum},
		{"port zero", request6, 43, 0, ErrEndpoint},
	} {
		packet := decode(t, tc.input)
		packet[tc.offset] = tc.replacement
		if _, err := Parse(packet); err != tc.want {
			t.Errorf("%s: got %v, want %v", tc.name, err, tc.want)
		}
	}
}

func TestRejectEndpoints(t *testing.T) {
	for _, s := range []string{
		"0.0.0.0:1", "0.1.2.3:9", "255.255.255.255:53", "224.0.0.1:53", "192.0.2.2:0",
		"[::]:53", "[ff02::1]:53", "[::ffff:192.0.2.1]:53", "[fe80::1%zone]:53",
	} {
		src := netip.MustParseAddrPort(s)
		dst := netip.MustParseAddrPort("192.0.2.1:1")
		if src.Addr().Is6() {
			dst = netip.MustParseAddrPort("[2001:db8::1]:1")
		}
		d := Datagram{Source: src, Destination: dst}
		if result, err := d.Reply(nil); err != ErrEndpoint || result != nil {
			t.Errorf("accepted %s", s)
		}
	}
	mixed := Datagram{Source: netip.MustParseAddrPort("192.0.2.2:1"), Destination: netip.MustParseAddrPort("[2001:db8::1]:1")}
	if _, err := mixed.Reply(nil); err != ErrEndpoint {
		t.Fatal("mixed address families accepted")
	}
	if _, err := (Datagram{}).Reply(nil); err != ErrEndpoint {
		t.Fatal("invalid datagram accepted")
	}
}

func BenchmarkDatagram1200(b *testing.B) {
	for _, tc := range []struct{ name, request string }{{"ipv4", request4}, {"ipv6", request6}} {
		d, err := Parse(decode(b, tc.request))
		if err != nil {
			b.Fatal(err)
		}
		payload := bytes.Repeat([]byte{0x5a}, 1200)
		packet, err := d.Reply(payload)
		if err != nil {
			b.Fatal(err)
		}
		b.Run(tc.name+"/parse", func(b *testing.B) {
			b.ReportAllocs()
			for b.Loop() {
				if _, err := Parse(packet); err != nil {
					b.Fatal(err)
				}
			}
		})
		b.Run(tc.name+"/reply", func(b *testing.B) {
			b.ReportAllocs()
			for b.Loop() {
				if _, err := d.Reply(payload); err != nil {
					b.Fatal(err)
				}
			}
		})
	}
}
