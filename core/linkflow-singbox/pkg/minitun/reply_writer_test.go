//go:build singbox

package minitun

import (
	"bytes"
	"context"
	"io"
	"net"
	"reflect"
	"sync"
	"testing"
	"testing/synctest"

	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/waiter"
)

type replyStep struct {
	accepted int
	err      tcpip.Error
}

// A TCP endpoint can copy the whole payload, recheck its send window and
// enqueue fewer bytes. Only the count it returns can advance the reply.
type replyEndpoint struct {
	queuedEndpoint // addresses for gonet errors
	queue          waiter.Queue
	steps          []replyStep
	blocked        bool
	kept           []tcpip.Payloader
	got            bytes.Buffer
}

func (e *replyEndpoint) Write(p tcpip.Payloader, _ tcpip.WriteOptions) (int64, tcpip.Error) {
	e.kept = append(e.kept, p)
	if e.aborted {
		return 0, &tcpip.ErrClosedForSend{}
	}
	step := replyStep{accepted: p.Len()}
	if len(e.steps) > 0 {
		step, e.steps = e.steps[0], e.steps[1:]
	} else if e.blocked {
		return 0, &tcpip.ErrWouldBlock{}
	}
	data, _ := io.ReadAll(p)
	if step.accepted >= 0 && step.accepted <= len(data) {
		e.got.Write(data[:step.accepted])
	}
	return int64(step.accepted), step.err
}

func (e *replyEndpoint) Abort() {
	e.aborted = true
	e.queue.Notify(waiter.EventOut)
}

func (e *replyEndpoint) checkReleased(t *testing.T) {
	t.Helper()
	for i, p := range e.kept {
		switch held := p.(type) {
		case *bytes.Reader:
			// A reader consumed to EOF or reset to data[:0] still pins the page.
			if !reflect.DeepEqual(held, bytes.NewReader(nil)) {
				t.Errorf("reader %d still holds a page", i)
			}
		case *streamPayload:
			if held.Payloader != nil {
				t.Errorf("gonet retry %d retained its payload", i)
			}
		default:
			t.Errorf("unexpected retained payload %T", p)
		}
	}
}

func TestReplyWriterCounts(t *testing.T) {
	const size = 128<<10 + 17
	_, data := readRecords(size)
	block := &tcpip.ErrWouldBlock{}
	reset := &tcpip.ErrConnectionReset{}
	for _, tc := range []struct {
		name        string
		steps       []replyStep
		want, calls int
		fail        bool
	}{
		{"full", nil, size, 1, false},
		{"short_then_short", []replyStep{{17, nil}, {13, nil}}, size, 3, false},
		{"blocked_then_short", []replyStep{{0, block}, {23, nil}}, size, 3, false},
		{"partial_block", []replyStep{{41, block}}, size, 2, false},
		{"failed", []replyStep{{0, reset}}, 0, 1, true},
		{"partial_failure", []replyStep{{8, reset}}, 8, 1, true},
		{"failure_after_all", []replyStep{{size, reset}}, size, 1, true},
		{"retry_failed", []replyStep{{7, nil}, {31, reset}}, 38, 2, true},
		{"negative", []replyStep{{-1, nil}}, 0, 1, true},
		{"oversized", []replyStep{{size + 1, nil}}, 0, 1, true},
	} {
		t.Run(tc.name, func(t *testing.T) {
			e := &replyEndpoint{steps: tc.steps}
			r := &relay{local: newStream(&e.queue, e)}
			n, err := r.send(r.local, data)
			if n != tc.want || (err != nil) != tc.fail || !bytes.Equal(data[:tc.want], e.got.Bytes()) || len(e.kept) != tc.calls {
				t.Fatalf("n=%d err=%v delivered=%d writes=%d", n, err, e.got.Len(), len(e.kept))
			}
			if r.reply == nil || e.kept[0] != r.reply {
				t.Fatal("local write bypassed the fast path")
			}
			e.checkReleased(t)
		})
	}
}

type truncatedReply struct{ *recordsIn }

func (c truncatedReply) Read(p []byte) (int, error) {
	n, _ := c.recordsIn.Read(p)
	return n, io.ErrUnexpectedEOF
}

func TestReplyWriterTruncated(t *testing.T) {
	// A truncated record must still deliver the available bytes. The error
	// prevents relay.run from treating a partial response as a clean FIN.
	e := new(replyEndpoint)
	in, data := readRecords(53)
	r := &relay{local: newStream(&e.queue, e)}
	n, err := r.pass(r.local, truncatedReply{in}, make([]byte, quietBuffer))
	if n != len(data) || err != io.ErrUnexpectedEOF || !bytes.Equal(e.got.Bytes(), data) {
		t.Fatalf("read=%d delivered=%d err=%v", n, e.got.Len(), err)
	}
	e.checkReleased(t)
}

func TestReplyWriterBackpressure(t *testing.T) {
	for _, cancelled := range []bool{false, true} {
		synctest.Test(t, func(t *testing.T) {
			e := &replyEndpoint{steps: []replyStep{{11, nil}}, blocked: true}
			remote, peer := net.Pipe()
			defer peer.Close()
			r := newRelay(newStream(&e.queue, e), remote)
			defer r.end()
			ctx, cancel := context.WithCancel(t.Context())
			defer cancel()
			stop := context.AfterFunc(ctx, r.end)
			defer stop()
			in, data := readRecords(quietBuffer)
			done := make(chan error, 1)
			go func() {
				n, err := r.pass(r.local, in, make([]byte, len(data)))
				if n != len(data) {
					t.Errorf("lost input count: %d", n)
				}
				done <- err
			}()
			synctest.Wait()
			if e.queue.Events()&waiter.WritableEvents == 0 || len(done) != 0 || !bytes.Equal(e.got.Bytes(), data[:11]) {
				t.Fatal("missing write waiter or premature completion")
			}
			e.checkReleased(t)
			want := io.EOF // last read included both data and EOF
			if cancelled {
				want = errPassing
				cancel()
			} else {
				e.blocked = false
				e.queue.Notify(waiter.EventOut)
			}
			synctest.Wait()
			if len(done) != 1 {
				t.Fatal("write did not finish")
			}
			if err := <-done; err != want {
				t.Errorf("pass returned %v, want %v", err, want)
			}
			if cancelled {
				data = data[:11]
			}
			if e.aborted != cancelled || !bytes.Equal(e.got.Bytes(), data) || e.queue.Events()&waiter.WritableEvents != 0 {
				t.Fatalf("aborted=%v delivered=%d waiters=%x", e.aborted, e.got.Len(), e.queue.Events())
			}
			e.checkReleased(t)
		})
	}
}

func TestReplyWriterIndependentPages(t *testing.T) {
	var budget downloadBudget
	var wg sync.WaitGroup
	for id := range downloadSlots + 3 {
		wg.Go(func() {
			e := new(replyEndpoint)
			in, want := readRecords(quietBuffer, downloadSize, 2*downloadSize+7)
			for i := range want {
				want[i] ^= byte(id)
			}
			r := &relay{local: newStream(&e.queue, e), remote: in}
			if err := r.downloadWith(make([]byte, quietBuffer), &budget); err != io.EOF || !bytes.Equal(e.got.Bytes(), want) {
				t.Errorf("flow %d delivered %d bytes, err=%v", id, e.got.Len(), err)
			}
			for _, p := range e.kept {
				if p != r.reply {
					t.Errorf("flow %d failed to reuse its reader", id)
				}
			}
			e.checkReleased(t)
		})
	}
	wg.Wait()
	if budget.active.Load() != 0 {
		t.Error("bulk page not returned")
	}
}

func TestReplyWriterOnlyOwnStream(t *testing.T) {
	local, other := new(replyEndpoint), new(replyEndpoint)
	r := &relay{local: newStream(&local.queue, local)}
	to := newStream(&other.queue, other)
	in, data := readRecords(51)
	n, err := r.pass(to, in, make([]byte, len(data)))
	if err != io.EOF || n != len(data) || r.reply != nil || !bytes.Equal(other.got.Bytes(), data) || len(local.kept) != 0 {
		t.Fatalf("other stream: n=%d err=%v delivered=%d", n, err, other.got.Len())
	}
	other.checkReleased(t)
}
