package sniff_test

import (
	"bytes"
	"testing"

	"linkflow.local/mini-box/sniff"
)

// Repeated peeks at an incomplete record must leave the replay buffer intact.
func TestPrefixKeepsOriginal(t *testing.T) {
	for _, stride := range []int{1, 3, 7, 256} {
		p := refragment(hello(1, sni("media.service.test")), stride)
		before := bytes.Clone(p)
		for end := 1; end <= len(p); end++ {
			r, state := sniff.Parse(p[:end])
			if !bytes.Equal(before, p) {
				t.Fatalf("input changed at %d", end)
			}
			if end == len(p) && (state != sniff.Done || r.Name != "media.service.test") {
				t.Fatalf("unexpected classification %+v", r)
			}
		}
	}
}

// One record still arriving over a sequence of 64-byte reads.
func BenchmarkPrefixPartial(b *testing.B) {
	prefix := make([]byte, 4096)
	copy(prefix, []byte{0x16, 0x03, 0x03, 0x10, 0, 1, 0, 0x0f, 0xfc})
	b.ReportAllocs()
	b.ResetTimer()
	for range b.N {
		for n := 64; n <= len(prefix); n += 64 {
			if _, st := sniff.Parse(prefix[:n]); st != sniff.NeedMore {
				b.Fatal("premature completion")
			}
		}
	}
}
