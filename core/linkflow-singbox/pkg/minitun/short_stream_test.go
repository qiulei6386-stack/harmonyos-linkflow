//go:build singbox

package minitun

import (
	"bytes"
	"net"
	"testing"
	"time"
)

func TestShortStreamScratch(t *testing.T) {
	s := new(Stack)
	b := new(streamScratch)
	for i := range b {
		b[i] = 0xaa
	}
	s.recycleStream(b)
	s.recycleStream(new(streamScratch))
	got := s.spare.Swap(nil)
	if got != b || s.spare.Swap(nil) != nil || *got != (streamScratch{}) {
		t.Fatal("uncleared or unbounded spare")
	}
	for _, n := range []int{9, 3200} {
		local, client := net.Pipe()
		query := append([]byte("GET / HTTP/1.1\r\nX-Padding: "), bytes.Repeat([]byte{'a'}, n)...)
		query = append(query, "\r\nHost: www.example.com\r\n\r\n"...)
		done := make(chan error, 1)
		go func() {
			client.SetWriteDeadline(time.Now().Add(time.Second))
			_, err := client.Write(query)
			done <- err
		}()
		first, request, ready := sniffStream(t.Context(), local, got)
		local.Close()
		client.Close()
		if err := <-done; err != nil || !ready || request.Name != "www.example.com" || !bytes.Equal(first, query) {
			t.Fatalf("prefix %d: %v %v %v", n, err, ready, request)
		}
		if (&first[0] == &got[0]) != (n < 2048) {
			t.Fatal("unexpected scratch or grown prefix")
		}
		s.recycleStream(got)
		got = s.spare.Swap(nil)
		if got != b || *got != (streamScratch{}) {
			t.Fatal("retained client data")
		}
	}
}
