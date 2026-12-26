package trojan

import (
	"bytes"
	"io"
	"strings"
	"testing"
)

func BenchmarkParseTarget(b *testing.B) {
	for _, address := range []string{"static.api.example:443", "192.0.2.1:443", "[2001:db8::1]:443"} {
		b.Run(address, func(b *testing.B) {
			b.ReportAllocs()
			for b.Loop() {
				if _, err := parseTarget(address); err != nil {
					b.Fatal(err)
				}
			}
		})
	}
}

func BenchmarkTrojanRequest(b *testing.B) {
	var c client
	b.ReportAllocs()
	for b.Loop() {
		dst, err := parseTarget("static.api.example:443")
		if err != nil {
			b.Fatal(err)
		}
		if err := c.writeRequest(io.Discard, 1, dst); err != nil {
			b.Fatal(err)
		}
	}
}

func TestRequestBoundaries(t *testing.T) {
	longest := strings.Repeat(strings.Repeat("a", 63)+".", 3) + strings.Repeat("b", 61) + "."
	var c client
	copy(c.auth[:], authLine)
	for _, name := range []string{longest, "1abc.example", "api.example."} {
		dst, err := parseTarget(name + ":443")
		if err != nil || dst.name != name {
			t.Fatalf("domain %q: %v", name, err)
		}
		var out bytes.Buffer
		if err := c.writeRequest(&out, 1, dst); err != nil {
			t.Fatal(err)
		}
		want := authLine + "\x01\x03" + string([]byte{byte(len(name))}) + name + "\x01\xbb\r\n"
		if out.String() != want {
			t.Errorf("incorrect request for %q", name)
		}
	}
	if _, err := parseTarget(longest + "x:443"); err == nil {
		t.Error("accepted oversized domain")
	}
	if dst, err := parseTarget("[abcd::1]:443"); err != nil || !dst.ip.Is6() {
		t.Fatal("IPv6 destination was not recognized")
	}
}
