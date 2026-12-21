//go:build unix

package platform

import (
	"context"
	"net"
	"syscall"
	"testing"
	"time"
)

// An idle tunnel sends nothing of its own: TCP keep-alive probes (Go's default is every 15 s) stay off
// unless the host asks for them.
func TestKeepAliveOnlyWhenAsked(t *testing.T) {
	ln := listenTCP(t)
	for _, tc := range []struct {
		name string
		base *net.Dialer
		want bool
	}{
		{"no base", nil, false},
		{"base without keep-alive settings", &net.Dialer{Timeout: 5 * time.Second}, false},
		{"explicit period", &net.Dialer{KeepAlive: 5 * time.Minute}, true},
		{"explicit config", &net.Dialer{KeepAliveConfig: net.KeepAliveConfig{Enable: true, Idle: 5 * time.Minute}}, true},
	} {
		for _, k := range []Kind{AndroidPhone, IPhone} {
			d, err := NewDialer(mustLookup(t, k), allow, DialerOptions{Base: tc.base})
			if err != nil {
				t.Fatal(err)
			}
			c, err := d.DialContext(context.Background(), "tcp", ln.Addr().String())
			if err != nil {
				t.Fatal(err)
			}
			raw, err := c.(*net.TCPConn).SyscallConn()
			if err != nil {
				t.Fatal(err)
			}
			var on int
			var getErr error
			if err := raw.Control(func(fd uintptr) {
				on, getErr = syscall.GetsockoptInt(int(fd), syscall.SOL_SOCKET, syscall.SO_KEEPALIVE)
			}); err != nil || getErr != nil {
				t.Fatal(err, getErr)
			}
			c.Close()
			if (on != 0) != tc.want {
				t.Errorf("%s on %s: SO_KEEPALIVE=%d", tc.name, k, on)
			}
		}
	}
}
