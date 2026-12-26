//go:build singbox

package minitun

import (
	"context"
	"io"
	"net"
	"strconv"
	"testing"
)

// No sockets or timers on the mock endpoints. Include relay setup,
// one successful transfer per packet and final shutdown.
type udpIdleBenchConn struct {
	net.Conn
	remaining int
	done      chan struct{}
}

func (c *udpIdleBenchConn) Read(b []byte) (int, error) {
	if c.done != nil {
		<-c.done
		return 0, io.EOF
	}
	if c.remaining == 0 {
		return 0, io.EOF
	}
	c.remaining--
	return 1200, nil
}

func (c *udpIdleBenchConn) Write(b []byte) (int, error) { return len(b), nil }

func (c *udpIdleBenchConn) Close() error {
	if c.done != nil {
		close(c.done)
	}
	return nil
}

func BenchmarkDatagramIdleWork(b *testing.B) {
	for _, packets := range []int{2, 256, 4096} {
		b.Run(strconv.Itoa(packets), func(b *testing.B) {
			b.ReportAllocs()
			for b.Loop() {
				local := &udpIdleBenchConn{remaining: packets}
				remote := &udpIdleBenchConn{done: make(chan struct{})}
				carryDatagrams(context.Background(), local, remote, quicIdle, nil)
			}
		})
	}
}
