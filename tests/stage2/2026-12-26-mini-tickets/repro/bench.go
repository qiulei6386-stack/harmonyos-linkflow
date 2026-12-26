//go:build singbox

package minitun

import (
	"context"
	"io"
  "net"
	"testing"
	"testing/synctest"
	"time"

	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/adapters/gonet"
	"github.com/sagernet/gvisor/pkg/waiter"
)

type queuedEndpoint struct {
	tcpip.Endpoint
	pieces           []string
	moderated, calls int
	aborted          bool
}

func (e *queuedEndpoint) Abort()                { e.aborted = true }
func (e *queuedEndpoint) ModerateRecvBuf(n int) { e.moderated += n }
func (e *queuedEndpoint) Read(w io.Writer, _ tcpip.ReadOptions) (tcpip.ReadResult, tcpip.Error) {
	e.calls++
	if len(e.pieces) == 0 {
		return tcpip.ReadResult{}, &tcpip.ErrWouldBlock{}
	}
	piece := e.pieces[0]
	e.pieces = e.pieces[1:]
	if piece == "blocked" {
		return tcpip.ReadResult{}, &tcpip.ErrWouldBlock{}
	}
	if piece == "reset" {
		return tcpip.ReadResult{}, &tcpip.ErrConnectionReset{}
	}
	n, _ := io.WriteString(w, piece)
	return tcpip.ReadResult{Count: n}, nil
}
func TestQueuedPrefix(t *testing.T) {
	for _, test := range []struct {
		name   string
		pieces []string
		ok     bool
		wait   time.Duration
	}{
		{"complete", []string{prefixHead + prefixTail}, true, 0},
		{"split", []string{prefixHead, prefixTail}, true, 0},
		{"not yet", []string{"blocked", prefixHead + prefixTail}, true, 0},
		{"truncated", []string{prefixHead}, false, prefixLimit},
		{"reset", []string{"reset"}, false, 0},
		{"retired", []string{prefixHead + prefixTail}, false, 0},
	} {
		t.Run(test.name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				ep := &queuedEndpoint{pieces: test.pieces}
				local := &stream{events: events{ep: ep}}
				// A complete prefix must not install a gonet deadline or block.
				if test.name != "complete" {
					local.TCPConn = gonet.NewTCPConn(new(waiter.Queue), ep)
				}
				ctx, cancel := context.WithCancel(t.Context())
				defer cancel()
				if test.name == "retired" {
					cancel()
				}
				begin := time.Now()
				b, r, ok := sniffStream(ctx, local, new(streamScratch))
				if ok != test.ok || ep.aborted == ok || time.Since(begin) != test.wait {
					t.Fatalf("ok=%t aborted=%t elapsed=%s", ok, ep.aborted, time.Since(begin))
				}
				if ok && (string(b) != prefixHead+prefixTail || r.Name != "media.service.test" || ep.moderated != len(b)) {
					t.Fatalf("bad replay, name or accounting %d %d %q", len(b), ep.moderated, r.Name)
				}
				if ok && ep.calls != len(test.pieces) {
					t.Fatal(ep.calls)
				}
			})
		})
	}
}

func TestHalfQuietProgress(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		ended := make(chan struct{}, 2)
		r := &relay{end: func() { ended <- struct{}{} }}
		r.half()
		origin := r.armed
		for range 1000 {
			r.moved()
		}
		if r.armed != origin {
			t.Fatal("timer churn")
		}
		time.Sleep(halfTime - time.Second)
		r.moved()
		r.expire() // an old callback scheduled before progress
		time.Sleep(halfTime - time.Millisecond)
		synctest.Wait()
		if len(ended) != 0 {
			t.Fatal("stale callback closed an active stream")
		}
		time.Sleep(time.Millisecond)
		synctest.Wait()
		if len(ended) != 1 {
			t.Fatal("quiet stream was not released once")
		}
		r.stopWatch()
		r.expire()
		if len(ended) != 1 {
			t.Fatal("repeated expiry")
		}
	})
}
func TestHalfQuietLateProgress(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		ended := make(chan struct{}, 1)
		r := &relay{end: func() { ended <- struct{}{} }}
		r.half()
		time.Sleep(time.Second)
		r.moved()
		time.Sleep(halfTime - time.Second)
		synctest.Wait()
		if len(ended) != 0 {
			t.Fatal("partial window ignored")
		}
		r.stopWatch()
		time.Sleep(halfTime)
		synctest.Wait()
		if len(ended) != 0 {
			t.Fatal("watch restarted on stop")
		}
	})
}

// gonet includes both ends in its deadline error.
func (*queuedEndpoint) GetLocalAddress() (tcpip.FullAddress, tcpip.Error) {
	return tcpip.FullAddress{}, nil
}
func (*queuedEndpoint) GetRemoteAddress() (tcpip.FullAddress, tcpip.Error) {
	return tcpip.FullAddress{}, nil
}

func BenchmarkQueued(b *testing.B) {
  for _,name:=range []string{"deadline","ready"}{
   b.Run(name,func(b *testing.B){
    ep:=&queuedEndpoint{}
    q:=new(waiter.Queue)
    var local net.Conn = newStream(q, ep)
    if name=="deadline" { local=struct{net.Conn}{local} }
    scratch:=new(streamScratch)
    ctx:=b.Context()
    buf:=[]string{prefixHead+prefixTail}
    b.ReportAllocs()
    for b.Loop() {
     ep.pieces=buf
     first,r,ok:=sniffStream(ctx,local,scratch)
     if !ok || r.Name!="media.service.test" || len(first)!=len(buf[0]) {b.Fatal("invalid prefix")}
    }
   })
  }
}
