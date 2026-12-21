//go:build singbox

package engine

import (
	"bytes"
	"context"
	"errors"
	"net"
	"os"
	"testing"
	"time"

	"github.com/sagernet/sing-vmess/vless"
	"github.com/sagernet/sing/common/buf"
	"github.com/sagernet/sing/common/bufio"
	"github.com/sagernet/sing/common/logger"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
)

// Exercise the linked VLESS and XUDP codecs over an in-memory stream. There is
// no resolver, socket, TLS handshake, or forwarding to the fixture address.
type miniXUDPPipePeer struct {
	received chan int
}

func (*miniXUDPPipePeer) NewConnectionEx(_ context.Context, c net.Conn, _, _ M.Socksaddr, _ N.CloseHandlerFunc) {
	_ = c.Close()
}

func (p *miniXUDPPipePeer) NewPacketConnectionEx(_ context.Context, c N.PacketConn, _, _ M.Socksaddr, _ N.CloseHandlerFunc) {
	count := 0
	defer func() {
		_ = c.Close()
		p.received <- count
	}()
	for {
		b := buf.NewSize(65535)
		dst, err := c.ReadPacket(b)
		if err != nil {
			b.Release()
			return
		}
		count++
		// The mux writer prepends its own headers. Supply the required
		// headroom and hand off ownership of the input buffer.
		if _, err := bufio.WritePacketBuffer(c, b, dst); err != nil {
			return
		}
	}
}

// The test arms the signal only after the synchronous exchanges have ended.
type miniXUDPReadSignal struct {
	net.Conn
	started chan struct{}
}

func (c *miniXUDPReadSignal) Read(b []byte) (int, error) {
	if c.started != nil {
		select {
		case c.started <- struct{}{}:
		default:
		}
	}
	return c.Conn.Read(b)
}

func TestMiniXUDPLocalRecovery(t *testing.T) {
	for _, finish := range []string{"close", "abort"} {
		t.Run(finish, func(t *testing.T) {
			ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
			defer cancel()
			deadline, _ := ctx.Deadline()
			left, right := net.Pipe()
			defer left.Close()
			defer right.Close()
			for _, conn := range []net.Conn{left, right} {
				if err := conn.SetDeadline(deadline); err != nil {
					t.Fatal(err)
				}
			}

			h := &miniXUDPPipePeer{received: make(chan int, 1)}
			peer := vless.NewService[int](logger.NOP(), h)
			peer.UpdateUsers([]int{1}, []string{testVLESSUUID}, []string{""})
			stopped := make(chan struct{})
			go func() {
				defer close(stopped)
				defer right.Close()
				_ = peer.NewConnection(ctx, right, M.Socksaddr{}, nil)
			}()

			client, err := vless.NewClient(testVLESSUUID, "", logger.NOP())
			if err != nil {
				t.Fatal("create client")
			}
			const target = "198.51.100.10:443"
			stream := &miniXUDPReadSignal{Conn: left}
			packet, err := miniVLESSXUDP(client)(stream, target)
			if err != nil {
				t.Fatal("open local XUDP session")
			}
			flow := newMiniVLESSDatagram(packet, stream, target)
			defer flow.Close()

			write := func(payload []byte) {
				t.Helper()
				if n, err := flow.Write(payload); err != nil || n != len(payload) {
					t.Fatalf("write %d bytes: %d, %v", len(payload), n, err)
				}
			}
			echo := func(payload []byte) {
				t.Helper()
				write(payload)
				reply := make([]byte, len(payload))
				n, err := flow.Read(reply)
				if err != nil || n != len(payload) || !bytes.Equal(reply, payload) {
					t.Fatalf("echo %d bytes: %d, %v", len(payload), n, err)
				}
			}

			// Reject one over the limit locally, then preserve the largest
			// legal datagram. No padding or tail may spill into the next read.
			if n, err := flow.Write(make([]byte, miniVLESSMaxDatagram+1)); n != 0 || !errors.Is(err, errMiniVLESSDatagram) {
				t.Fatalf("oversized write: %d, %v", n, err)
			}
			maximum := make([]byte, miniVLESSMaxDatagram)
			for i := range maximum {
				maximum[i] = byte(i % 251)
			}
			echo(maximum)

			// An expired *idle* read consumes no data and can be reset.
			if err := flow.SetReadDeadline(time.Now().Add(-time.Second)); err != nil {
				t.Fatal(err)
			}
			if n, err := flow.Read(make([]byte, 8)); n != 0 || !errors.Is(err, os.ErrDeadlineExceeded) {
				t.Fatalf("idle deadline: %d, %v", n, err)
			}
			if err := flow.SetReadDeadline(deadline); err != nil {
				t.Fatal(err)
			}
			echo([]byte("after idle"))

			// The library drains an overlong reply before reporting the
			// short buffer. It must not deliver a prefix as a complete packet.
			write(bytes.Repeat([]byte{0x31}, 1200))
			if n, err := flow.Read(make([]byte, 7)); n != 0 || err == nil {
				t.Fatalf("short buffer returned data: %d, %v", n, err)
			}
			echo([]byte("next packet"))

			// Wait for the read to enter the underlying stream, then retire
			// the connection. No retries, polling, or synchronization sleeps.
			stream.started = make(chan struct{}, 1)
			result := make(chan bool, 1)
			go func() {
				n, err := flow.Read(make([]byte, 8))
				result <- n == 0 && errors.Is(err, net.ErrClosed)
			}()
			select {
			case <-stream.started:
			case <-ctx.Done():
				t.Fatal("pending read did not reach transport")
			}
			if finish == "abort" {
				_ = flow.Abort()
			} else {
				_ = flow.Close()
			}
			select {
			case ok := <-result:
				if !ok {
					t.Fatal("pending read survived shutdown")
				}
			case <-ctx.Done():
				t.Fatal("pending read was not released")
			}
			select {
			case <-stopped:
			case <-ctx.Done():
				t.Fatal("VLESS service did not exit")
			}
			select {
			case n := <-h.received:
				if n != 4 {
					t.Fatalf("peer received %d datagrams, want 4", n)
				}
			case <-ctx.Done():
				t.Fatal("XUDP packet handler did not exit")
			}
		})
	}
}
