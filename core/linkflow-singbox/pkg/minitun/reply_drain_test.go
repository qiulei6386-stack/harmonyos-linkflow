//go:build singbox

package minitun

import (
	"context"
	"errors"
	"io"
	"net"
	"net/netip"
	"strings"
	"testing"
	"testing/synctest"
	"time"
)

// The application finishes sending one complete HTTP request, then reads
// the reply. Its upload EOF must not close the independent download side.
type finishedUpload struct {
	*observedPipe
	request *strings.Reader
}

func (c *finishedUpload) Read(b []byte) (int, error) { return c.request.Read(b) }

type drainRemote struct {
	*observedPipe
	result error
}

func (c *drainRemote) CloseWrite() error { return c.result }

func TestMiniTCPReplyDrain(t *testing.T) {
	for _, tc := range []string{"unsupported", "supported", "silent", "cancel", "deadline_error", "close_error", "write_blocked"} {
		t.Run(tc, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				toApp, app := net.Pipe()
				defer app.Close()
				toPeer, peer := net.Pipe()
				defer peer.Close()
				request := prefixHead + prefixTail
				local := &finishedUpload{&observedPipe{Conn: toApp}, strings.NewReader(request)}
				remote := &drainRemote{&observedPipe{Conn: toPeer, denyDeadline: tc == "deadline_error"}, errors.ErrUnsupported}
				if tc == "supported" {
					remote.result = nil
				}
				if tc == "close_error" {
					remote.result = net.ErrClosed
				}
				s := startPrefix(t, local, func(context.Context, string, netip.AddrPort, string) (net.Conn, error) { return remote, nil })
				defer s.cancel()
				buf := make([]byte, len(request))
				if _, err := io.ReadFull(peer, buf); err != nil || string(buf) != request {
					t.Fatal("bad request", err)
				}
				synctest.Wait()
				started := time.Now()
				var want time.Duration
				switch tc {
				case "supported", "unsupported":
					want = 400 * time.Millisecond
					time.Sleep(want)
					go func() {
						defer peer.Close()
						io.WriteString(peer, "reply")
					}()
					b, err := io.ReadAll(app)
					if string(b) != "reply" || err != nil {
						t.Errorf("lost buffered reply, bytes=%d err=%v", len(b), err)
					}
				case "silent", "deadline_error": // the bound does not rest on the adapter's deadlines
					want = 30 * time.Second
				case "write_blocked":
					want = 30 * time.Second
					if _, err := io.WriteString(peer, "unread"); err != nil {
						t.Error("premature close", err)
					}
				case "cancel":
					if remote.closes.Load() != 0 {
						t.Error("closed before cancellation")
					}
					s.cancel()
				}
				waitPrefix(t, s)
				if elapsed := time.Since(started); elapsed != want || remote.closes.Load() != 1 || local.closes.Load() != 1 {
					t.Errorf("elapsed=%v want=%v closes=%d/%d", elapsed, want, remote.closes.Load(), local.closes.Load())
				}
			})
		})
	}
}
