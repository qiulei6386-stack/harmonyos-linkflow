//go:build singbox

package minitun

import (
	"context"
	"io"
	"net"
	"net/netip"
	"strings"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	"linkflow.local/mini-box/sniff"
)

func TestPrefixBoundedClassification(t *testing.T) {
	for _, tc := range []struct {
		label, input string
		permitted    bool
	}{
		{"http_unfinished", "GET / HTTP/1.1\r\nX-Fill: " + strings.Repeat("x", sniff.MaxPrefix) + "\r\nHost: media.service.test\r\n\r\n", false},
		{"hello_over_limit", "\x16\x03\x03\x00\x04\x01\x00\x21\x00", false},
		{"completed_no_host", "GET / HTTP/1.0\r\n\r\n", true},
		{"raw_protocol", "opaque", true},
	} {
		t.Run(tc.label, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				a, b := net.Pipe()
				defer b.Close()
				var dials atomic.Int32
				s := startPrefix(t, a, func(context.Context, string, netip.AddrPort, string) (net.Conn, error) {
					dials.Add(1)
					return nil, net.ErrClosed
				})
				defer s.cancel()
				n, _ := io.WriteString(b, tc.input)
				waitPrefix(t, s)
				if n != min(len(tc.input), sniff.MaxPrefix) {
					t.Errorf("unexpected bytes consumed: %d", n)
				}
				if (dials.Load() == 1) != tc.permitted {
					t.Errorf("permitted=%v, dials=%d", tc.permitted, dials.Load())
				}
			})
		})
	}
}

func TestPrefixAbsoluteBudget(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		a, b := net.Pipe()
		defer b.Close()
		var dials atomic.Int32
		start := time.Now()
		s := startPrefix(t, a, func(context.Context, string, netip.AddrPort, string) (net.Conn, error) {
			dials.Add(1)
			return nil, net.ErrClosed
		})
		defer s.cancel()
		_, _ = io.WriteString(b, prefixHead)
		for range 7 {
			time.Sleep(250 * time.Millisecond)
			if _, err := io.WriteString(b, "x"); err != nil {
				t.Fatalf("premature end after %v", time.Since(start))
			}
		}
		waitPrefix(t, s)
		if dials.Load() != 0 || time.Since(start) != 2*time.Second {
			t.Errorf("unexpected dials=%d wait=%v", dials.Load(), time.Since(start))
		}
	})
}
