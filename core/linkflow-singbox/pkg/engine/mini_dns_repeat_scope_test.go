//go:build singbox

package engine

import (
	"context"
	"io"
	"net"
	"net/netip"
	"sync"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	minibox "linkflow.local/mini-box"
)

// Only a DNS reset on the same network repeats a lookup, and only for a client that is still waiting. A client
// that gave up, a stop and a network switch do not, and app connections never notice any of it.
func TestMiniDNSRepeatIsOnlyForAReset(t *testing.T) {
	for _, event := range []string{"reset", "client gone", "stop", "switch", "offline"} {
		t.Run(event, func(t *testing.T) {
			miniTestProtector(t, func(int) int32 { return 0 })
			pair, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
			if err != nil {
				t.Fatal(err)
			}
			defer syscall.Close(pair[0])
			defer syscall.Close(pair[1])
			var asked atomic.Int32
			var mu sync.Mutex
			var app net.Conn
			dial := func(_ context.Context, network, address string) (net.Conn, error) {
				client, server := net.Pipe()
				if address == "192.0.2.3:53" {
					asked.Add(1)
					go io.Copy(io.Discard, server) // never answers
				} else {
					mu.Lock()
					app = server
					mu.Unlock()
				}
				return client, nil
			}
			inst, err := startMiniInstance(StartParams{TunFd: pair[0]}, routedMiniSpec(t, testPlan()), minibox.Outbounds{Proxy: dial, Direct: dial}, nil)
			if err != nil {
				t.Fatal(err)
			}
			defer inst.Stop()
			m := inst.(*miniInstance)
			flow, err := m.engine.DialFlow(context.Background(), "tcp", netip.MustParseAddrPort("203.0.113.9:443"), "www.example.com")
			if err != nil {
				t.Fatal(err)
			}
			defer flow.Close()
			ctx, cancel := context.WithCancel(context.Background())
			defer cancel()
			result := make(chan error, 1)
			go func() {
				_, err := m.exchangeDNS(ctx, routedQuery("www.bilibili.com"))
				result <- err
			}()
			waitMini(t, "the lookup", func() bool { return asked.Load() == 1 })
			want, flowSurvives := int32(1), true
			switch event {
			case "reset":
				want = 2
				_, _, _ = m.ApplyNetworkUpdate(NetworkUpdate{SoftResetOnly: true})
			case "client gone":
				cancel()
				_, _, _ = m.ApplyNetworkUpdate(NetworkUpdate{SoftResetOnly: true})
			case "stop":
				flowSurvives = false
				_ = inst.Stop()
			case "switch":
				flowSurvives = false
				_, _, _ = m.ApplyNetworkUpdate(NetworkUpdate{Bearer: "CELLULAR", IfaceName: "r0", NetID: 9, Available: true})
			case "offline":
				flowSurvives = false
				_, _, _ = m.ApplyNetworkUpdate(NetworkUpdate{Bearer: "LOST", Available: false})
			}
			if event == "reset" {
				waitMini(t, "the repeat", func() bool { return asked.Load() == 2 })
			} else {
				select {
				case err := <-result:
					if err == nil {
						t.Fatal("an answer appeared from nowhere")
					}
				case <-time.After(2 * time.Second):
					t.Fatal("the lookup outlived the event")
				}
				time.Sleep(30 * time.Millisecond)
			}
			if asked.Load() != want {
				t.Fatalf("%d lookups, want %d", asked.Load(), want)
			}
			mu.Lock()
			server := app
			mu.Unlock()
			go func() { _, _ = flow.Write([]byte("app data")) }()
			_ = server.SetReadDeadline(time.Now().Add(300 * time.Millisecond))
			n, _ := io.ReadFull(server, make([]byte, 8))
			if (n == 8) != flowSurvives {
				t.Fatalf("the app's own connection: %d bytes arrived, want it alive=%t", n, flowSurvives)
			}
		})
	}
}
