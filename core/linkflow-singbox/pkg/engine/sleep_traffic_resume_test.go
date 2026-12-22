//go:build singbox

package engine

import (
	"io"
	"os"
	"runtime"
	"syscall"
	"testing"
	"time"
)

type startFunc func(StartParams) (Instance, error)

func (startFunc) IsLinked() bool                          { return true }
func (f startFunc) Start(p StartParams) (Instance, error) { return f(p) }

// A phone locked in the sleep profile starts moving data again (a download resumes, a call comes in). Both
// cores must leave the sleep memory cap on that traffic alone, and return to it when the traffic ends.
func TestSleepProfileFollowsResumedTraffic(t *testing.T) {
	for name, backend := range map[string]Backend{
		"sing-box": &singBoxBackend{},
		"mini-box": startFunc(func(p StartParams) (Instance, error) {
			return startMiniInstance(p, routedMiniSpec(t, testPlan()), miniFakeOutbounds(make(chan miniDial, 1)), nil)
		}),
	} {
		t.Run(name, func(t *testing.T) {
			restorePowerAfter(t)
			miniTestProtector(t, func(int) int32 { return 0 })
			// The measured signal here is bytes at the TUN boundary, not packet framing.
			// Darwin can exhaust the AF_UNIX datagram queue (ENOBUFS) during
			// a burst. A stream preserves every byte and provides backpressure.
			kind := syscall.SOCK_DGRAM
			if runtime.GOOS == "darwin" {
				kind = syscall.SOCK_STREAM
			}
			pair, err := syscall.Socketpair(syscall.AF_UNIX, kind, 0)
			if err != nil {
				t.Fatal(err)
			}
			defer syscall.Close(pair[0])
			if runtime.GOOS == "darwin" {
				// Keep Darwin's small socket buffers from pacing the synthetic
				// burst one scheduler wakeup at a time under the race detector.
				for _, fd := range pair {
					for _, option := range []int{syscall.SO_SNDBUF, syscall.SO_RCVBUF} {
						if err := syscall.SetsockoptInt(fd, syscall.SOL_SOCKET, option, 256<<10); err != nil {
							syscall.Close(pair[1])
							t.Fatal(err)
						}
					}
				}
			}
			if err = syscall.SetNonblock(pair[1], true); err != nil {
				t.Fatal(err)
			}
			peer := os.NewFile(uintptr(pair[1]), "synthetic-tun")
			defer peer.Close()
			go io.Copy(io.Discard, peer) // a system TUN always takes what a core writes
			c := NewController(backend)
			c.screenOffQuietWindow, c.screenOffMaxDelay = 150*time.Millisecond, 300*time.Millisecond
			start := c.Start(StartParams{TunFd: pair[0], ConfigJSON: validTestConfig, WorkDir: t.TempDir(), CacheDir: t.TempDir()})
			if !start.OK {
				t.Fatal(start.ErrorMessage)
			}
			defer c.Stop()
			// Only the header's version matters: the bytes cross the TUN and are then dropped as malformed.
			packet := make([]byte, 1024)
			packet[0] = 0x45
			send := func(n int) {
				t.Helper()
				if err := peer.SetWriteDeadline(time.Now().Add(5 * time.Second)); err != nil {
					t.Fatal(err)
				}
				chunk := packet
				if runtime.GOOS == "darwin" {
					// Stream reads may split at any byte: make every offset look like
					// a deliberately invalid IPv4 header (version 4, IHL zero).
					chunk = make([]byte, 32<<10)
					for j := range chunk {
						chunk[j] = 0x40
					}
				}
				for left := n * len(packet); left > 0; {
					part := chunk[:min(left, len(chunk))]
					if n, err := peer.Write(part); err != nil {
						t.Fatal(err)
					} else if n != len(part) {
						t.Fatal(io.ErrShortWrite)
					}
					left -= len(part)
				}
			}
			sleep := func() {
				t.Helper()
				if r := c.UpdatePowerMode(PowerModeScreenOff + ":nofree"); !r.OK {
					t.Fatal(r.ErrorMessage)
				}
			}
			sleep()
			send(40)
			time.Sleep(50 * time.Millisecond)
			if s := c.Status(); s.PowerMode != PowerModeScreenOff {
				t.Fatalf("a short sync of 40 KiB left the sleep profile: %s", s.PowerMode)
			}
			send(1200)
			waitMini(t, "the transfer profile", func() bool {
				s := c.Status()
				return s.PowerMode == PowerModeScreenOffActive && s.MemLimitMB == 32 && s.EffectiveGoGC == 30
			})
			waitMini(t, "the sleep profile after the transfer", func() bool {
				s := c.Status()
				return s.PowerMode == PowerModeScreenOff && s.MemLimitMB == 28 && s.EffectiveGoGC == 25
			})
			c.mu.Lock()
			armed := c.screenOffQuietTimer != nil
			c.mu.Unlock()
			if armed {
				t.Fatal("a timer outlived the transfer")
			}
			// It works again after that, and never overrides what the host set since.
			send(1200)
			waitMini(t, "a second transfer", func() bool { return c.Status().PowerMode == PowerModeScreenOffActive })
			if r := c.UpdatePowerMode(PowerModeNormal); !r.OK {
				t.Fatal(r.ErrorMessage)
			}
			send(2400)
			time.Sleep(50 * time.Millisecond)
			if s := c.Status(); s.PowerMode != PowerModeNormal || s.SessionID != start.SessionID || !s.Running {
				t.Fatalf("traffic changed the awake profile: %+v", s)
			}
			if m := c.Metrics(); m.ForcedFreeOsCount != 0 {
				t.Fatalf("a :nofree session returned memory %d times", m.ForcedFreeOsCount)
			}
		})
	}
}
