//go:build singbox

package engine

import (
	"context"
	"io"
	"net"
	"testing"
	"testing/synctest"
	"time"
)

func TestRadioWaiter(t *testing.T) {
	// No network namespace or real five-second sleeps. A timed-out probe may
	// close the socket, but the resulting Read must not become a remote loss.
	for _, mode := range []string{"silent", "blocked-write", "wrong-echo", "fragmented"} {
		t.Run(mode, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				var phase radioPhase
				phase.set("window")
				local, peer := net.Pipe()
				defer peer.Close()
				w := newRadioWaiter(local, 0, time.Now(), &phase, func(ctx context.Context) (net.Conn, error) {
					<-ctx.Done()
					return nil, ctx.Err()
				})
				if mode != "blocked-write" {
					go func() {
						var frame [200]byte
						if _, err := io.ReadFull(peer, frame[:]); err != nil {
							return
						}
						switch mode {
						case "wrong-echo":
							// Registration or stale data is the right length but the wrong nonce.
							frame[15] = 0
							peer.Write(frame[:])
						case "fragmented":
							peer.Write(frame[:3])
							peer.Write(frame[3:])
						}
					}()
				}
				w.message()
				w.stop()
				want := radioStats{attempted: 1, sent: 1}
				switch mode {
				case "blocked-write":
					want.sent = 0
					want.late = 1
				case "silent":
					want.late = 1
				case "wrong-echo":
					want.mismatch = 1
				case "fragmented":
					want.echoed = 1
				}
				if w.stats != want {
					t.Fatalf("observed %+v, want %+v", w.stats, want)
				}
			})
		})
	}
}

func TestRadioWaiterReplacement(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var phase radioPhase
		phase.set("postcheck")
		local, peer := net.Pipe()
		retry, echo := net.Pipe()
		defer echo.Close()
		tries := 0
		w := newRadioWaiter(local, 1, time.Now(), &phase, func(context.Context) (net.Conn, error) {
			tries++
			if tries < 3 {
				return nil, net.ErrClosed
			}
			return retry, nil
		})
		w.mu.Lock()
		old := w.current
		w.mu.Unlock()
		go func() {
			var request [200]byte
			io.ReadFull(peer, request[:])
			peer.Close()
		}()
		go func() { io.Copy(echo, echo) }()
		w.message()
		time.Sleep(3 * time.Second)
		synctest.Wait()
		// A delayed callback from generation one must not close generation two.
		w.retire(old, "timeout-close", radioTimeout)
		w.message()
		w.stop()
		want := radioStats{attempted: 2, sent: 2, echoed: 1, read: 1, redials: 1, dialErrors: 2}
		if w.stats != want {
			t.Fatalf("observed %+v, want %+v", w.stats, want)
		}
	})
}

// A complete, correctly sized frame with the next sequence number is still
// unsolicited when no request is outstanding.
func TestRadioWaiterUnsolicited(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var phase radioPhase
		phase.set("window")
		local, peer := net.Pipe()
		defer peer.Close()
		w := newRadioWaiter(local, 0, time.Now(), &phase, func(ctx context.Context) (net.Conn, error) {
			<-ctx.Done()
			return nil, ctx.Err()
		})
		defer w.stop()
		w.mu.Lock()
		forged := w.current.frame(1)
		w.mu.Unlock()
		if _, err := peer.Write(forged[:]); err != nil {
			t.Fatal(err)
		}
		synctest.Wait()
		w.message()
		w.stop()
		if w.stats != (radioStats{mismatch: 1, attempted: 1, offline: 1}) {
			t.Fatalf("unsolicited reply accepted: %+v", w.stats)
		}
	})
}
