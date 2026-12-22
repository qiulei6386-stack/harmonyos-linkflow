package minibox

import (
	"context"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/netip"
	"testing"
	"time"

	"linkflow.local/mini-box/policy"
)

// A valid OPT record with EDNS padding puts the query above the batch limit.
func paddedResetQuery() []byte {
	const pad = 1200
	q := dcQuery(1, "update.example.test", 1)
	q[11] = 1
	q = append(q, 0, 0, 41, 0x10, 0, 0, 0, 0, 0)
	q = binary.BigEndian.AppendUint16(q, pad+4)
	q = binary.BigEndian.AppendUint16(q, 12)
	q = binary.BigEndian.AppendUint16(q, pad)
	return append(q, make([]byte, pad)...)
}

func TestResetDNSRetiresUnbatchedResolversOnly(t *testing.T) {
	for _, reason := range []string{"padded", "full"} {
		t.Run(reason, func(t *testing.T) {
			e, peers := batchEngine(t)
			e.limit = 2
			q := paddedResetQuery()
			if reason == "full" {
				// Occupy all batch keys without opening 128 unrelated sockets.
				e.dnsBatch = make(map[string]*dnsPending)
				for i := range 128 {
					e.dnsBatch[string(rune(i))] = &dnsPending{cancel: func() {}}
				}
				q = testQuery()
			}
			// Same endpoint, ordinary client connection. It must survive the reset.
			client, err := e.DialContext(t.Context(), "udp", e.directDNS.String())
			if err != nil {
				t.Fatal(err)
			}
			defer client.Close()
			defer batchNext(t, peers).Close()
			gen := e.Stats().Generation
			old := batchAsk(t.Context(), e, q)
			peer := batchNext(t, peers)
			defer peer.Close()
			if err := peer.SetDeadline(time.Now().Add(2 * time.Second)); err != nil {
				t.Fatal(err)
			}
			if _, err := io.ReadFull(peer, make([]byte, len(q))); err != nil {
				t.Fatal(err)
			}
			e.ResetDNS()
			if s := e.Stats(); s.Active != 1 || s.Pending != 0 || s.Generation != gen {
				t.Fatalf("ordinary flow must be the only survivor: %+v", s)
			}
			if err := client.SetDeadline(time.Time{}); err != nil {
				t.Fatal("ordinary flow closed", err)
			}
			// Immediately reuse the resolver slot without waiting for the old caller.
			next := batchAsk(t.Context(), e, testQuery())
			batchRead(t, peers).reply(t)
			batchCheck(t, next, testQuery())
			if r := batchNext(t, old); r.packet != nil || !errors.Is(r.err, ErrChanged) {
				t.Fatalf("stale query: %v", r.err)
			}
		})
	}
}

func TestResetDNSCancelsUnbatchedDial(t *testing.T) {
	entered := make(chan struct{})
	e := newTest(t, Config{Default: policy.Direct, DirectDNS: netip.MustParseAddrPort("192.0.2.53:53")},
		Outbounds{Direct: func(ctx context.Context, _, _ string) (net.Conn, error) {
			close(entered)
			<-ctx.Done()
			return nil, ctx.Err()
		}})
	old := batchAsk(t.Context(), e, paddedResetQuery())
	batchNext(t, entered)
	e.ResetDNS()
	if r := batchNext(t, old); r.packet != nil || !errors.Is(r.err, ErrChanged) {
		t.Fatalf("old dial: %v", r.err)
	}
	if s := e.Stats(); s.Pending != 0 || s.Active != 0 {
		t.Fatalf("dial still held: %+v", s)
	}
}
