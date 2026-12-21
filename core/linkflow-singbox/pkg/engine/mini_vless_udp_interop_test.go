//go:build singbox && with_utls

package engine

import (
	"bytes"
	"context"
	"errors"
	"fmt"
	"net"
	"sync"
	"testing"
	"time"

	"github.com/sagernet/sing-box/common/tls"
	"github.com/sagernet/sing-vmess/vless"
	"github.com/sagernet/sing/common/buf"
	"github.com/sagernet/sing/common/bufio"
	"github.com/sagernet/sing/common/logger"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"

	minibox "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
)

// mini-box VLESS UDP against the real library pair on loopback: sing-box's REALITY server (built as in
// mini_vless_reality_server_test.go) and sing-vmess's VLESS service, which decodes the XUDP sessions the
// client opens, RAW and, when linked, Vision. Through the engine and the backend's connection tracking:
// UDP/443 and other ports, an IPv6 destination, a large datagram, an answer from another address (dropped),
// concurrent flows, and a network switch. Synthetic key, UUID and addresses; nothing leaves loopback: the
// service answers datagrams itself and never forwards them.
//
// Library API used besides mini_loopback_interop_test.go's: N.PacketConn's ReadPacket / WritePacket and
// buf.NewPacket / buf.As (github.com/sagernet/sing). Adjust here if that release differs.

// miniUDPEchoService answers every datagram from the address it was sent to; with foreign set it first
// answers once from that other address, which a connected flow must drop.
type miniUDPEchoService struct {
	foreign M.Socksaddr
	mu      sync.Mutex
	seen    map[string]int
}

func (h *miniUDPEchoService) NewConnectionEx(_ context.Context, c net.Conn, _, _ M.Socksaddr, _ N.CloseHandlerFunc) {
	_ = c.Close()
}

func (h *miniUDPEchoService) NewPacketConnectionEx(_ context.Context, c N.PacketConn, _, _ M.Socksaddr, _ N.CloseHandlerFunc) {
	defer c.Close()
	for {
		b := buf.NewPacket()
		dst, err := c.ReadPacket(b)
		if err != nil {
			b.Release()
			return
		}
		payload := append([]byte(nil), b.Bytes()...)
		b.Release()
		h.mu.Lock()
		h.seen[dst.String()]++
		foreign := h.foreign
		h.mu.Unlock()
		// Let the library allocate room for the XUDP header and any framing overhead.
		if foreign.IsValid() {
			if _, err := bufio.WritePacketBuffer(c, buf.As([]byte("not from your destination")), foreign); err != nil {
				return
			}
		}
		if _, err := bufio.WritePacketBuffer(c, buf.As(payload), dst); err != nil {
			return
		}
	}
}

func (h *miniUDPEchoService) count(dst string) int {
	h.mu.Lock()
	defer h.mu.Unlock()
	return h.seen[dst]
}

func (h *miniUDPEchoService) answerAlsoFrom(addr M.Socksaddr) {
	h.mu.Lock()
	h.foreign = addr
	h.mu.Unlock()
}

// startXUDPRealityNode is the loopback node: REALITY in front, the VLESS service behind it.
func startXUDPRealityNode(t *testing.T, flow string, h *miniUDPEchoService) (net.Listener, string) {
	t.Helper()
	config, publicKey := newRealityTestServerConfig(t, realityHandshakeTarget(t, nil))
	svc := vless.NewService[int](logger.NOP(), h)
	svc.UpdateUsers([]int{1}, []string{testVLESSUUID}, []string{flow})
	ln, err := net.Listen("tcp", "127.0.0.1:0")
	if err != nil {
		t.Fatal(err)
	}
	startRealityListener(t, ln, func(raw net.Conn) {
		ctx, cancel := context.WithTimeout(context.Background(), 8*time.Second)
		defer cancel()
		secure, err := tls.ServerHandshake(ctx, raw, config)
		if err != nil {
			return
		}
		_ = svc.NewConnection(ctx, secure, M.Socksaddr{}, nil)
	})
	return ln, publicKey
}

func TestMiniVLESSUDPOverRealXUDP(t *testing.T) {
	modes := []string{""}
	if miniVisionLinked {
		modes = append(modes, miniVisionFlow)
	}
	for _, flow := range modes {
		name := "raw"
		if flow != "" {
			name = "vision"
		}
		t.Run(name, func(t *testing.T) {
			h := &miniUDPEchoService{seen: map[string]int{}}
			ln, publicKey := startXUDPRealityNode(t, flow, h)
			opts := testVLESSOptions()
			opts.Flow, opts.PublicKey = flow, publicKey
			d, err := newMiniVLESSLibraryDialer(opts, func(ctx context.Context, network, address string) (net.Conn, error) {
				if network != "tcp" || address != opts.Endpoint.String() {
					return nil, errors.New("unexpected fixture request")
				}
				return (&net.Dialer{}).DialContext(ctx, "tcp4", ln.Addr().String())
			})
			if err != nil {
				t.Fatal(err)
			}
			if d.packet == nil {
				t.Fatal("the library dialer has no XUDP hook")
			}
			m := &miniInstance{registry: NewConnectionRegistry(DefaultHalfCloseLinger)}
			engine, err := minibox.Open(minibox.Config{Default: policy.Proxy}, minibox.Outbounds{Proxy: m.track(d.connect)})
			if err != nil {
				t.Fatal(err)
			}
			defer engine.Close()
			if err := engine.UpdateNetwork("1/WIFI/wlan0", true); err != nil {
				t.Fatal(err)
			}
			ctx := context.Background()
			exchange := func(c net.Conn, payload []byte) {
				t.Helper()
				_ = c.SetDeadline(time.Now().Add(5 * time.Second))
				if _, err := c.Write(payload); err != nil {
					t.Fatalf("write: %v", err)
				}
				got := make([]byte, 65535)
				n, err := c.Read(got)
				if err != nil || !bytes.Equal(got[:n], payload) {
					t.Fatalf("echo of %d bytes came back as %d: %v", len(payload), n, err)
				}
				_ = c.SetDeadline(time.Time{})
			}

			// UDP/443 (QUIC's port), another port and an IPv6 destination; small, typical and large datagrams.
			var flows []net.Conn
			for _, target := range []string{"198.51.100.50:443", "198.51.100.51:3478", "[2001:db8::50]:53"} {
				c, err := engine.DialContext(ctx, "udp", target)
				if err != nil {
					t.Fatalf("%s: %v", target, err)
				}
				for _, size := range []int{1, 1200, 8192} {
					exchange(c, bytes.Repeat([]byte{byte(size)}, size))
				}
				if got := h.count(target); got != 3 {
					t.Fatalf("%s: the service saw %d datagrams", target, got)
				}
				flows = append(flows, c)
			}

			// An answer from another address is dropped: the flow reads only its destination's echo.
			h.answerAlsoFrom(M.ParseSocksaddr("198.51.100.99:443"))
			c, err := engine.DialContext(ctx, "udp", "198.51.100.52:443")
			if err != nil {
				t.Fatal(err)
			}
			exchange(c, []byte("only the destination answers this flow"))
			h.answerAlsoFrom(M.Socksaddr{})
			flows = append(flows, c)

			// Concurrent flows, each on its own session.
			var wg sync.WaitGroup
			errs := make(chan error, 6)
			for i := 0; i < 6; i++ {
				wg.Add(1)
				go func(i int) {
					defer wg.Done()
					target := fmt.Sprintf("198.51.100.%d:%d", 60+i, 5000+i)
					c, err := engine.DialContext(ctx, "udp", target)
					if err != nil {
						errs <- err
						return
					}
					defer c.Close()
					_ = c.SetDeadline(time.Now().Add(5 * time.Second))
					got := make([]byte, 128)
					for j := 0; j < 10; j++ {
						want := fmt.Sprintf("flow %d datagram %d", i, j)
						if _, err := c.Write([]byte(want)); err != nil {
							errs <- err
							return
						}
						n, err := c.Read(got)
						if err != nil || string(got[:n]) != want {
							errs <- fmt.Errorf("flow %d: %q %v", i, got[:n], err)
							return
						}
					}
				}(i)
			}
			wg.Wait()
			close(errs)
			for err := range errs {
				t.Fatal(err)
			}

			// A network switch retires the live flows; the new network carries new ones.
			if active := m.registry.Snapshot().ActiveTotal; active != int64(len(flows)) {
				t.Fatalf("active before the switch: %d", active)
			}
			if err := engine.UpdateNetwork("2/CELLULAR/rmnet0", true); err != nil {
				t.Fatal(err)
			}
			if active := m.registry.Snapshot().ActiveTotal; active != 0 {
				t.Fatalf("active after the switch: %d", active)
			}
			for i, c := range flows {
				_ = c.SetReadDeadline(time.Now().Add(time.Second))
				if _, err := c.Read(make([]byte, 16)); err == nil {
					t.Fatalf("flow %d still reads after the switch", i)
				}
			}
			fresh, err := engine.DialContext(ctx, "udp", "198.51.100.50:443")
			if err != nil {
				t.Fatal(err)
			}
			exchange(fresh, []byte("after the switch"))
			_ = fresh.Close()
		})
	}
}
