package engine

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"strings"
	"sync"
	"testing"
	"time"
)

// mini-box VLESS UDP: connected flows over XUDP sessions, with stand-ins for the REALITY layer (vlessLayer)
// and for sing-vmess's XUDP session (vlessXUDPStandIn, a test framing that reports each datagram's source as
// XUDP does). The real library pair is covered by mini_vless_udp_interop_test.go. Synthetic values only;
// every dial reaches the loopback node of mini_vless_test.go.

// vlessTestAddr is a datagram source as a session reports it.
type vlessTestAddr string

func (a vlessTestAddr) Network() string { return "udp" }
func (a vlessTestAddr) String() string  { return string(a) }

func TestMiniDatagramSource(t *testing.T) {
	// A wrapped port or a zone lost in conversion must not pin a named flow.
	d := newMiniVLESSDatagram(nil, nil, "node.example:443")
	ip := net.IPv4(198, 51, 100, 23)
	for _, src := range []net.Addr{
		nil, (*net.UDPAddr)(nil), &net.UDPAddr{Port: 443},
		&net.UDPAddr{IP: ip, Port: 443 + 65536},
		&net.UDPAddr{IP: ip, Port: 443 - 65536},
		&net.UDPAddr{IP: ip, Port: 443, Zone: "test"},
	} {
		if d.accept(src) || d.peer.IsValid() {
			t.Fatalf("invalid source %v pinned the flow", src)
		}
	}
	name := vlessTestAddr("NODE.example:443")
	if !d.accept(name) || d.peer.IsValid() {
		t.Fatal("a matching name should be accepted without pinning an address")
	}
	if !d.accept(&net.UDPAddr{IP: ip, Port: 443}) || !d.accept(&net.UDPAddr{IP: ip.To4(), Port: 443}) {
		t.Fatal("mapped IPv4 and IPv4 should agree")
	}
	other := &net.UDPAddr{IP: net.IPv4(198, 51, 100, 24), Port: 443}
	if d.accept(name) || d.accept(&net.UDPAddr{IP: ip, Port: 444}) || d.accept(other) {
		t.Fatal("accepted a different source after pinning")
	}
	v6 := newMiniVLESSDatagram(nil, nil, "[2001:db8::23]:443")
	if !v6.accept(&net.UDPAddr{IP: net.ParseIP("2001:db8::23"), Port: 443}) {
		t.Fatal("rejected IPv6 peer")
	}
}

// XUDP, TUIC, Hysteria2 and Trojan report literal sources as *net.UDPAddr.
func BenchmarkMiniDatagramSource(b *testing.B) {
	for _, target := range []string{"198.51.100.23:443", "[2001:db8::23]:443"} {
		b.Run(target, func(b *testing.B) {
			d := newMiniVLESSDatagram(nil, nil, target)
			src := net.UDPAddrFromAddrPort(d.peer)
			b.ReportAllocs()
			for b.Loop() {
				if !d.accept(src) {
					b.Fatal("rejected peer")
				}
			}
		})
	}
}

// Test framing: payload length (2 bytes), address length (1 byte), address, payload. Client frames carry
// the destination, node frames the source.
func appendVLESSTestFrame(b []byte, addr string, payload []byte) []byte {
	b = binary.BigEndian.AppendUint16(b, uint16(len(payload)))
	b = append(b, byte(len(addr)))
	b = append(b, addr...)
	return append(b, payload...)
}

func readVLESSTestFrame(r io.Reader) (string, []byte, error) {
	var head [3]byte
	if _, err := io.ReadFull(r, head[:]); err != nil {
		return "", nil, err
	}
	addr := make([]byte, head[2])
	if _, err := io.ReadFull(r, addr); err != nil {
		return "", nil, err
	}
	payload := make([]byte, binary.BigEndian.Uint16(head[:2]))
	if _, err := io.ReadFull(r, payload); err != nil {
		return "", nil, err
	}
	return string(addr), payload, nil
}

// vlessXUDPStandIn stands for the library's XUDP session on the secured stream.
type vlessXUDPStandIn struct {
	net.Conn
	target string
}

func vlessXUDPOpen(conn net.Conn, target string) (net.Conn, error) {
	return &vlessXUDPStandIn{Conn: conn, target: target}, nil
}

func (s *vlessXUDPStandIn) Write(p []byte) (int, error) {
	if _, err := s.Conn.Write(appendVLESSTestFrame(nil, s.target, p)); err != nil {
		return 0, err
	}
	return len(p), nil
}

func (s *vlessXUDPStandIn) ReadFrom(p []byte) (int, net.Addr, error) {
	src, payload, err := readVLESSTestFrame(s.Conn)
	if err != nil {
		return 0, nil, err
	}
	return copy(p, payload), vlessTestAddr(src), nil
}

func (s *vlessXUDPStandIn) Read(p []byte) (int, error) {
	n, _, err := s.ReadFrom(p)
	return n, err
}

func vlessUDPDialer(t *testing.T, node *vlessNode, secure func(context.Context, net.Conn) (net.Conn, error)) *miniVLESSDialer {
	t.Helper()
	d, err := newMiniVLESSDialer(testVLESSOptions(), node.dial, secure, vlessPassThrough)
	if err != nil {
		t.Fatal(err)
	}
	d.packet = vlessXUDPOpen
	return d
}

func vlessSecureOK(_ context.Context, raw net.Conn) (net.Conn, error) { return &vlessLayer{Conn: raw}, nil }

// vlessUDPRead reads one datagram from a flow within a bounded time.
func vlessUDPRead(t *testing.T, c net.Conn) []byte {
	t.Helper()
	_ = c.SetReadDeadline(time.Now().Add(3 * time.Second))
	p := make([]byte, 65535)
	n, err := c.Read(p)
	if err != nil {
		t.Fatalf("read: %v", err)
	}
	_ = c.SetReadDeadline(time.Time{})
	return p[:n]
}

func vlessNodeFrame(t *testing.T, peer net.Conn) (string, []byte) {
	t.Helper()
	_ = peer.SetReadDeadline(time.Now().Add(3 * time.Second))
	addr, payload, err := readVLESSTestFrame(peer)
	if err != nil {
		t.Fatalf("node read: %v", err)
	}
	return addr, payload
}

func vlessNodeSend(t *testing.T, peer net.Conn, from string, payload []byte) {
	t.Helper()
	if _, err := peer.Write(appendVLESSTestFrame(nil, from, payload)); err != nil {
		t.Fatalf("node write: %v", err)
	}
}

func TestMiniVLESSUDPFlows(t *testing.T) {
	ctx := context.Background()

	t.Run("one datagram per write and read, both ways, to several destinations", func(t *testing.T) {
		node := newVLESSNode(t)
		d := vlessUDPDialer(t, node, vlessSecureOK)
		for _, target := range []string{"198.51.100.20:443", "198.51.100.21:3478", "[2001:db8::53]:53"} {
			flow, err := d.connect(ctx, "udp", target)
			if err != nil {
				t.Fatalf("%s: %v", target, err)
			}
			peer := node.nextPeer(t)
			sizes := []int{1, 1200, 1350, 0, 512}
			for i, size := range sizes {
				if _, err := flow.Write(bytes.Repeat([]byte{byte('a' + i)}, size)); err != nil {
					t.Fatalf("%s write %d: %v", target, i, err)
				}
			}
			for i, size := range sizes {
				addr, payload := vlessNodeFrame(t, peer)
				if addr != target || len(payload) != size || (size > 0 && payload[0] != byte('a'+i)) {
					t.Fatalf("%s: datagram %d reached the node as %d bytes for %s", target, i, len(payload), addr)
				}
			}
			for i, size := range sizes {
				vlessNodeSend(t, peer, target, bytes.Repeat([]byte{byte('A' + i)}, size))
			}
			for i, size := range sizes {
				got := vlessUDPRead(t, flow)
				if len(got) != size || (size > 0 && got[0] != byte('A'+i)) {
					t.Fatalf("%s: answer %d came back as %d bytes", target, i, len(got))
				}
			}
			_ = flow.Close()
		}
		if node.dials.Load() != 3 || node.open() != 0 {
			t.Fatal("each flow has its own connection, and each was closed")
		}
	})

	t.Run("a large datagram passes whole; an oversized one is refused before anything is sent", func(t *testing.T) {
		node := newVLESSNode(t)
		d := vlessUDPDialer(t, node, vlessSecureOK)
		flow, err := d.connect(ctx, "udp", "198.51.100.22:4433")
		if err != nil {
			t.Fatal(err)
		}
		defer flow.Close()
		peer := node.nextPeer(t)
		if _, err := flow.Write(make([]byte, miniVLESSMaxDatagram+1)); !errors.Is(err, errMiniVLESSDatagram) {
			t.Fatalf("oversized: %v", err)
		}
		big := bytes.Repeat([]byte("0123456789abcdef"), miniVLESSMaxDatagram/16)
		if _, err := flow.Write(big); err != nil {
			t.Fatal(err)
		}
		if _, payload := vlessNodeFrame(t, peer); !bytes.Equal(payload, big) {
			t.Fatalf("the first frame at the node is %d bytes, not the large datagram", len(payload))
		}
		vlessNodeSend(t, peer, "198.51.100.22:4433", big)
		if got := vlessUDPRead(t, flow); !bytes.Equal(got, big) {
			t.Fatalf("large answer came back as %d bytes", len(got))
		}
	})

	t.Run("datagrams from another address are dropped, never passed on as the destination's", func(t *testing.T) {
		node := newVLESSNode(t)
		d := vlessUDPDialer(t, node, vlessSecureOK)
		flow, err := d.connect(ctx, "udp", "198.51.100.23:443")
		if err != nil {
			t.Fatal(err)
		}
		defer flow.Close()
		peer := node.nextPeer(t)
		vlessNodeSend(t, peer, "198.51.100.99:443", []byte("other host"))
		vlessNodeSend(t, peer, "198.51.100.23:8443", []byte("other port"))
		vlessNodeSend(t, peer, "[::ffff:198.51.100.23]:443", []byte("mapped"))
		if got := vlessUDPRead(t, flow); string(got) != "mapped" {
			t.Fatalf("delivered %q", got)
		}
		if n := flow.(*miniVLESSDatagram).dropped(); n != 2 {
			t.Fatalf("dropped %d", n)
		}

		// A name destination keeps the first address that answers on its port.
		named, err := d.connect(ctx, "udp", "dns.example.test:53")
		if err != nil {
			t.Fatal(err)
		}
		defer named.Close()
		npeer := node.nextPeer(t)
		vlessNodeSend(t, npeer, "192.0.2.53:5353", []byte("wrong port"))
		vlessNodeSend(t, npeer, "192.0.2.53:53", []byte("first"))
		vlessNodeSend(t, npeer, "192.0.2.54:53", []byte("second host"))
		vlessNodeSend(t, npeer, "192.0.2.53:53", []byte("again"))
		if got := vlessUDPRead(t, named); string(got) != "first" {
			t.Fatalf("named first %q", got)
		}
		if got := vlessUDPRead(t, named); string(got) != "again" {
			t.Fatalf("named pinned %q", got)
		}
		if n := named.(*miniVLESSDatagram).dropped(); n != 2 {
			t.Fatalf("named dropped %d", n)
		}
	})

	t.Run("concurrent flows stay apart, each on its own connection", func(t *testing.T) {
		node := newVLESSNode(t)
		d := vlessUDPDialer(t, node, vlessSecureOK)
		const flows, each = 8, 20
		// The node echoes every frame back from the destination it was sent to.
		go func() {
			for i := 0; i < flows; i++ {
				peer := <-node.peers
				go func(peer net.Conn) {
					for {
						addr, payload, err := readVLESSTestFrame(peer)
						if err != nil {
							return
						}
						if _, err := peer.Write(appendVLESSTestFrame(nil, addr, payload)); err != nil {
							return
						}
					}
				}(peer)
			}
		}()
		var wg sync.WaitGroup
		errs := make(chan error, flows)
		for i := 0; i < flows; i++ {
			wg.Add(1)
			go func(i int) {
				defer wg.Done()
				target := fmt.Sprintf("198.51.100.%d:%d", 30+i, 1000+i)
				flow, err := d.connect(ctx, "udp", target)
				if err != nil {
					errs <- err
					return
				}
				defer flow.Close()
				_ = flow.SetDeadline(time.Now().Add(5 * time.Second))
				p := make([]byte, 64)
				for j := 0; j < each; j++ {
					want := fmt.Sprintf("flow %d datagram %d", i, j)
					if _, err := flow.Write([]byte(want)); err != nil {
						errs <- err
						return
					}
					n, err := flow.Read(p)
					if err != nil || string(p[:n]) != want {
						errs <- fmt.Errorf("flow %d got %q: %v", i, p[:n], err)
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
		if node.dials.Load() != flows {
			t.Fatalf("dials %d", node.dials.Load())
		}
	})

	t.Run("Abort ends the flow at once: buffered and late datagrams are not delivered", func(t *testing.T) {
		node := newVLESSNode(t)
		var layers []*vlessLayer
		d := vlessUDPDialer(t, node, func(_ context.Context, raw net.Conn) (net.Conn, error) {
			l := &vlessLayer{Conn: raw}
			layers = append(layers, l)
			return l, nil
		})
		flow, err := d.connect(ctx, "udp", "198.51.100.24:443")
		if err != nil {
			t.Fatal(err)
		}
		peer := node.nextPeer(t)
		vlessNodeSend(t, peer, "198.51.100.24:443", []byte("buffered before the switch"))
		time.Sleep(20 * time.Millisecond)
		if err := flow.(interface{ Abort() error }).Abort(); err != nil {
			t.Fatal(err)
		}
		if _, err := flow.Read(make([]byte, 64)); !errors.Is(err, net.ErrClosed) {
			t.Fatalf("read after abort: %v", err)
		}
		if _, err := flow.Write([]byte("late")); !errors.Is(err, net.ErrClosed) {
			t.Fatalf("write after abort: %v", err)
		}
		vlessPeerSeesClose(t, peer)
		if layers[0].graceful.Load() != 0 {
			t.Fatal("Abort wrote a graceful close")
		}
		// A late answer to the old flow cannot reach a new one: the new flow has its own connection.
		fresh, err := d.connect(ctx, "udp", "198.51.100.24:443")
		if err != nil {
			t.Fatal(err)
		}
		fpeer := node.nextPeer(t)
		_, _ = peer.Write(appendVLESSTestFrame(nil, "198.51.100.24:443", []byte("late answer")))
		vlessNodeSend(t, fpeer, "198.51.100.24:443", []byte("new answer"))
		if got := vlessUDPRead(t, fresh); string(got) != "new answer" {
			t.Fatalf("new flow got %q", got)
		}
		_ = fresh.Close()
		vlessPeerSeesClose(t, fpeer)
		if layers[1].graceful.Load() != 1 || node.open() != 0 {
			t.Fatal("Close did not end both layers")
		}
	})

	t.Run("an idle read times out and the flow stays usable", func(t *testing.T) {
		node := newVLESSNode(t)
		d := vlessUDPDialer(t, node, vlessSecureOK)
		flow, err := d.connect(ctx, "udp", "198.51.100.25:123")
		if err != nil {
			t.Fatal(err)
		}
		defer flow.Close()
		peer := node.nextPeer(t)
		_ = flow.SetReadDeadline(time.Now().Add(30 * time.Millisecond))
		if _, err := flow.Read(make([]byte, 16)); !errors.Is(err, os.ErrDeadlineExceeded) {
			t.Fatalf("idle read: %v", err)
		}
		vlessNodeSend(t, peer, "198.51.100.25:123", []byte("after the timeout"))
		if got := vlessUDPRead(t, flow); string(got) != "after the timeout" {
			t.Fatalf("got %q", got)
		}
	})

	t.Run("a cancelled or expired handshake leaves nothing open", func(t *testing.T) {
		stuck := func(_ context.Context, raw net.Conn) (net.Conn, error) {
			_, err := raw.Read(make([]byte, 1))
			return nil, err
		}
		node := newVLESSNode(t)
		d := vlessUDPDialer(t, node, stuck)
		cctx, cancel := context.WithCancel(ctx)
		timer := time.AfterFunc(50*time.Millisecond, cancel)
		defer timer.Stop()
		if _, err := d.connect(cctx, "udp", "198.51.100.26:443"); !errors.Is(err, context.Canceled) {
			t.Fatalf("cancel: %v", err)
		}
		vlessPeerSeesClose(t, node.nextPeer(t))
		d.timeout = 100 * time.Millisecond
		if _, err := d.connect(ctx, "udp", "198.51.100.26:443"); !errors.Is(err, context.DeadlineExceeded) {
			t.Fatalf("timeout: %v", err)
		}
		vlessPeerSeesClose(t, node.nextPeer(t))
		if node.open() != 0 {
			t.Fatal("socket left open")
		}
	})

	t.Run("refusals and errors carry no library text", func(t *testing.T) {
		node := newVLESSNode(t)
		d := vlessUDPDialer(t, node, func(_ context.Context, raw net.Conn) (net.Conn, error) {
			return &vlessLeakyLayer{Conn: raw}, nil
		})
		flow, err := d.connect(ctx, "udp", "198.51.100.27:443")
		if err != nil {
			t.Fatal(err)
		}
		defer flow.Close()
		if _, err := flow.Read(make([]byte, 8)); !errors.Is(err, errMiniVLESSIO) || strings.Contains(err.Error(), testVLESSUUID) {
			t.Fatalf("read error passed on: %v", err)
		}
		for _, target := range []string{"198.51.100.27:0", "[fe80::1%eth0]:53", "bad host:53"} {
			if _, err := d.connect(ctx, "udp", target); !errors.Is(err, errMiniVLESSTarget) {
				t.Fatalf("target %q: %v", target, err)
			}
		}
		noHook := vlessUDPDialer(t, node, vlessSecureOK)
		noHook.packet = nil
		before := node.dials.Load()
		if _, err := noHook.connect(ctx, "udp", "198.51.100.27:443"); !errors.Is(err, errMiniVLESSUDP) || node.dials.Load() != before {
			t.Fatalf("a build without the XUDP hook: %v", err)
		}
	})
}
