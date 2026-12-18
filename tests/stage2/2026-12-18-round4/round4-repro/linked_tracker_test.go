//go:build singbox

package engine

import (
	"context"
	"github.com/sagernet/sing-box/adapter"
	N "github.com/sagernet/sing/common/network"
	"net"
	"sync/atomic"
	"testing"
	"time"
)

type inMemoryWriteClose struct {
	net.Conn
	halfCalls atomic.Int32
	fullCalls atomic.Int32
}

func (c *inMemoryWriteClose) CloseWrite() error { c.halfCalls.Add(1); return nil }
func (c *inMemoryWriteClose) Close() error      { c.fullCalls.Add(1); return c.Conn.Close() }

func TestSupplementWrapperClosure(t *testing.T) {
	tr := newLinkflowTrafficTracker()
	for j := 0; j < 12; j++ {
		for _, reason := range []ConnCloseReason{CloseReasonOffline, CloseReasonNetworkReset} {
			in, peer := net.Pipe()
			mock := &inMemoryWriteClose{Conn: in}
			tracked := tr.RoutedConnection(context.Background(), mock, adapter.InboundContext{}, nil, nil)
			blocked := make(chan error, 1)
			go func(c net.Conn) { _, err := c.Read(make([]byte, 1)); blocked <- err }(tracked)
			writer, _ := N.UnwrapCountWriter(tracked, nil)
			half, ok := N.UnwrapWriter(writer).(N.WriteCloser)
			if !ok {
				t.Fatal("missing CloseWrite")
			}
			if err := half.CloseWrite(); err != nil {
				t.Fatal(err)
			}
			_, _, before := tr.Snapshot()
			if before.ActiveTotal != 1 || before.HalfClosedActive != 1 || mock.halfCalls.Load() != 1 {
				t.Fatalf("half=%d active=%d calls=%d", before.HalfClosedActive, before.ActiveTotal, mock.halfCalls.Load())
			}
			tr.CloseAllBefore(tr.CurrentSeq(), reason)
			select {
			case err := <-blocked:
				if err == nil {
					t.Fatal("nil read error")
				}
			case <-time.After(time.Second):
				t.Fatal("read still blocked")
			}
			_ = tracked.Close()
			_ = peer.Close()
			_, _, after := tr.Snapshot()
			if after.ActiveTotal != 0 || after.HalfClosedActive != 0 || mock.fullCalls.Load() != 1 {
				t.Fatal("did not close exactly once")
			}
		}
	}
	_, _, s := tr.Snapshot()
	t.Logf("created=%d closed=%d offline=%d reset=%d active=%d", s.Stream.Created, s.Stream.Closed, s.Stream.ClosedOffline, s.Stream.ClosedNetworkReset, s.ActiveTotal)
}
