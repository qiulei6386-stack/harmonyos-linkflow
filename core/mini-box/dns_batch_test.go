package minibox

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"net"
	"net/netip"
	"testing"
	"time"

	"linkflow.local/mini-box/policy"
)

type batchResult struct {
	packet []byte
	err    error
}

type batchPeer struct {
	net.Conn
	request []byte
}

func batchEngine(t *testing.T) (*Engine, <-chan net.Conn) {
	t.Helper()
	peers := make(chan net.Conn, 40)
	addr := netip.MustParseAddrPort("192.0.2.53:53")
	e := newTest(t, Config{Default: policy.Direct, DirectDNS: addr}, Outbounds{
		Direct: func(_ context.Context, network, target string) (net.Conn, error) {
			if network != "udp" || target != addr.String() {
				return nil, ErrOutbound
			}
			c, p := net.Pipe()
			peers <- p
			return c, nil
		},
	})
	return e, peers
}

func batchAsk(ctx context.Context, e *Engine, q []byte) <-chan batchResult {
	out := make(chan batchResult, 1)
	go func() {
		p, err := e.ExchangeDNS(ctx, q)
		out <- batchResult{p, err}
	}()
	return out
}

func batchNext[T any](t *testing.T, c <-chan T) T {
	t.Helper()
	select {
	case v := <-c:
		return v
	case <-time.After(2 * time.Second):
		t.Fatal("DNS exchange timed out")
	}
	var zero T
	return zero
}

// Hold each reply until all clients have joined the intended request.
func batchRead(t *testing.T, peers <-chan net.Conn) batchPeer {
	t.Helper()
	p := batchNext(t, peers)
	t.Cleanup(func() { p.Close() })
	if err := p.SetDeadline(time.Now().Add(2 * time.Second)); err != nil {
		t.Fatal(err)
	}
	b := make([]byte, 512)
	n, err := p.Read(b)
	if err != nil {
		t.Fatal(err)
	}
	return batchPeer{p, b[:n]}
}

func (p batchPeer) reply(t *testing.T) {
	t.Helper()
	p.request[2] |= 0x80
	if _, err := p.Write(p.request); err != nil {
		t.Fatal(err)
	}
}

func batchCheck(t *testing.T, c <-chan batchResult, q []byte) {
	t.Helper()
	got := batchNext(t, c)
	want := bytes.Clone(q)
	want[2] |= 0x80
	if got.err != nil || !bytes.Equal(got.packet, want) {
		t.Fatalf("invalid DNS reply for ID %d: %v", binary.BigEndian.Uint16(q), got.err)
	}
}

func batchWait(t *testing.T, e *Engine, want int) {
	t.Helper()
	end := time.Now().Add(2 * time.Second)
	for {
		e.mu.Lock()
		n := len(e.dnsBatch)
		total := 0
		for _, r := range e.dnsBatch {
			total += r.waiters
		}
		idle := len(e.flows) == e.state.SharedDNS && e.state.SharedDNS <= 1 // the one lookups share may stay
		e.mu.Unlock()
		if (want == 0 && n == 0 && idle) || (want > 0 && n == 1 && total == want) {
			return
		}
		if time.Now().After(end) {
			t.Fatalf("want %d DNS waiters, got %d across %d requests, idle=%v", want, total, n, idle)
		}
		time.Sleep(time.Millisecond)
	}
}

// dnsLeftover reports whatever is open or being opened besides the one connection that lookups share.
func dnsLeftover(e *Engine) bool {
	s := e.Stats()
	return s.Pending != 0 || s.Active != s.SharedDNS || s.SharedDNS > 1
}

// sharedNow wants that many shared connections and nothing else.
func sharedNow(t *testing.T, e *Engine, want int) {
	t.Helper()
	if s := e.Stats(); s.Active != want || s.SharedDNS != want || s.Pending != 0 {
		t.Errorf("want %d shared connections and nothing else: %+v", want, s)
	}
}

func TestBatchSeparateIDsNoCaching(t *testing.T) {
	e, peers := batchEngine(t)
	const size = 32
	var replies [size]<-chan batchResult
	var queries [size][]byte
	for i := range replies {
		q := testQuery()
		binary.BigEndian.PutUint16(q, uint16(i*257))
		queries[i] = q
		replies[i] = batchAsk(t.Context(), e, q)
	}
	p := batchRead(t, peers)
	batchWait(t, e, size)
	p.reply(t)
	for i, c := range replies {
		batchCheck(t, c, queries[i])
	}
	batchWait(t, e, 0)
	if n := e.Stats().Opened; n != 1 {
		t.Fatalf("opened %d resolver connections", n)
	}
	next := batchAsk(t.Context(), e, queries[0])
	batchRead(t, peers).reply(t)
	batchCheck(t, next, queries[0])
	if n := e.Stats().Opened; n != 2 {
		t.Fatalf("second lookup reused a completed request, opened=%d", n)
	}
}

func TestBatchCancelWaiters(t *testing.T) {
	e, peers := batchEngine(t)
	for _, cancelBoth := range []bool{false, true} {
		first, stopFirst := context.WithCancel(t.Context())
		second, stopSecond := context.WithCancel(t.Context())
		defer stopFirst()
		defer stopSecond()
		a := batchAsk(first, e, testQuery())
		p := batchRead(t, peers)
		q := testQuery()
		q[1]++
		b := batchAsk(second, e, q)
		batchWait(t, e, 2)
		stopFirst()
		if r := batchNext(t, a); !errors.Is(r.err, context.Canceled) || r.packet != nil {
			t.Fatalf("first waiter: %v", r.err)
		}
		batchWait(t, e, 1)
		if cancelBoth {
			stopSecond()
			if r := batchNext(t, b); !errors.Is(r.err, context.Canceled) || r.packet != nil {
				t.Fatalf("last waiter: %v", r.err)
			}
		} else {
			p.reply(t)
			batchCheck(t, b, q)
		}
		batchWait(t, e, 0)
	}
}

func TestBatchDistinctWireQuestions(t *testing.T) {
	e, peers := batchEngine(t)
	variants := [][]byte{testQuery(), testQuery(), testQuery(), testQuery(), testQuery()}
	variants[1][len(variants[1])-3] = 28
	variants[2][3] = 0x10
	for _, i := range []int{3, 4} {
		variants[i][11] = 1
		variants[i] = append(variants[i], 0, 0, 41, 4, 208, 0, 0, 0, 0, 0, 0)
	}
	variants[4][len(variants[4])-4] = 0x80
	var pending []batchPeer
	var results []<-chan batchResult
	for _, q := range variants {
		results = append(results, batchAsk(t.Context(), e, q))
		pending = append(pending, batchRead(t, peers))
	}
	for i, p := range pending {
		p.reply(t)
		batchCheck(t, results[i], variants[i])
	}
	batchWait(t, e, 0)
}

func TestBatchNetworkChange(t *testing.T) {
	e, peers := batchEngine(t)
	old := batchAsk(t.Context(), e, testQuery())
	p := batchRead(t, peers)
	second := batchAsk(t.Context(), e, testQuery())
	batchWait(t, e, 2)
	if err := e.UpdateNetwork("next", true); err != nil {
		t.Fatal(err)
	}
	current := batchAsk(t.Context(), e, testQuery())
	next := batchRead(t, peers)
	p.request[2] |= 0x80
	if _, err := p.Write(p.request); err == nil {
		t.Fatal("retired connection accepted late reply")
	}
	for _, ch := range []<-chan batchResult{old, second} {
		if r := batchNext(t, ch); !errors.Is(r.err, ErrChanged) || r.packet != nil {
			t.Fatal("old lookup survived network transition")
		}
	}
	batchWait(t, e, 1)
	next.reply(t)
	batchCheck(t, current, testQuery())
	batchWait(t, e, 0)
	if e.Stats().Opened != 2 {
		t.Fatal("unexpected resolver connection count")
	}
}
