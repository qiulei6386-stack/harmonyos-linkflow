package dnswire

import (
	"bytes"
	"context"
	"errors"
	"io"
	"net"
	"strings"
	"testing"
	"time"
)

func query() []byte {
	return []byte("\x12\x34\x01\x00\x00\x01\x00\x00\x00\x00\x00\x00\x04TeSt\x07example\x00\x00\x01\x00\x01")
}

func response(truncated bool) []byte {
	p := query()
	p[2], p[3], p[7], p[13] = 0x81, 0x80, 1, 't'
	if truncated {
		p[2] |= 2
		return p
	}
	return append(p, 0xc0, 12, 0, 1, 0, 1, 0, 0, 0, 30, 0, 4, 192, 0, 2, 1)
}

func TestQuestion(t *testing.T) {
	root := append(query()[:12], 0, 0, 2, 0, 1)
	if name, err := Question(root); err != nil || name != "." {
		t.Fatalf("root name %q, error %v", name, err)
	}
	p := query()
	p[11] = 1
	p = append(p, 0, 0, 41, 4, 208, 0, 0, 128, 0, 0, 5, 0, 12, 0, 1, 0)
	for _, valid := range [][]byte{query(), p} {
		if got, err := Question(valid); err != nil || got != "test.example" {
			t.Fatalf("name %q, error %v", got, err)
		}
		for n := range valid {
			if _, err := Question(valid[:n]); err == nil {
				t.Fatalf("accepted %d-byte prefix", n)
			}
		}
	}
	for off, b := range map[int]byte{
		2: 0x81, 3: 2, 5: 2, 7: 1, 9: 1, 11: 2, 12: 192, 13: '.', 14: 0, 17: 64,
		27: 0, 29: 3, 32: 1, 36: 1, 38: 1, 40: 6, 44: 2,
	} {
		bad := bytes.Clone(p)
		bad[off] = b
		if _, err := Question(bad); err == nil {
			t.Errorf("accepted invalid byte at %d", off)
		}
	}
	tooLong := append(query()[:12], bytes.Repeat([]byte("\x3f"+strings.Repeat("x", 63)), 4)...)
	if _, err := Question(append(tooLong, 0, 0, 1, 0, 1)); err == nil {
		t.Error("accepted overlong name")
	}
	if _, err := Question(append(query(), 0)); err == nil {
		t.Error("accepted trailing data")
	}
}

// All sockets bind or connect to literal loopback addresses only.
func upstream(t *testing.T, udpReply, tcpFrame []byte, received chan struct{}) func(context.Context, string) (net.Conn, error) {
	t.Helper()
	u, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { u.Close() })
	go func() {
		var buf [512]byte
		n, addr, err := u.ReadFromUDP(buf[:])
		if err != nil || !bytes.Equal(buf[:n], query()) {
			return
		}
		if received != nil {
			close(received)
		}
		if udpReply != nil {
			u.WriteToUDP(udpReply, addr)
		}
	}()
	var tcpAddr string
	if tcpFrame != nil {
		l, err := net.Listen("tcp4", "127.0.0.1:0")
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { l.Close() })
		tcpAddr = l.Addr().String()
		go func() {
			c, err := l.Accept()
			if err != nil {
				return
			}
			defer c.Close()
			c.SetDeadline(time.Now().Add(2 * time.Second))
			want := frame(query())
			buf := make([]byte, len(want))
			if _, err := io.ReadFull(c, buf); err != nil || !bytes.Equal(buf, want) {
				return
			}
			for _, b := range tcpFrame {
				if _, err := c.Write([]byte{b}); err != nil {
					return
				}
			}
		}()
	}
	dials := 0
	tcpAttempt := 2
	if udpReply == nil && tcpFrame != nil {
		tcpAttempt = 1
	}
	return func(ctx context.Context, network string) (net.Conn, error) {
		dials++
		addr := u.LocalAddr().String()
		if dials == tcpAttempt && network == "tcp" && tcpAddr != "" {
			addr = tcpAddr
		} else if tcpAttempt == 1 || dials != 1 || network != "udp" {
			t.Fatalf("unexpected dial %s on attempt %d", network, dials)
		}
		return (&net.Dialer{}).DialContext(ctx, network+"4", addr)
	}
}

func TestExchangeTCP(t *testing.T) {
	t.Parallel()
	got, err := ExchangeTCP(t.Context(), query(), upstream(t, nil, frame(response(false)), nil))
	if err != nil || !bytes.Equal(got, response(false)) {
		t.Fatalf("direct TCP failed, error %v", err)
	}
	if _, err := ExchangeTCP(t.Context(), query(), upstream(t, nil, frame(response(true)), nil)); !errors.Is(err, errReply) {
		t.Errorf("truncated TCP returned %v", err)
	}
}

func frame(p []byte) []byte {
	return append([]byte{byte(len(p) >> 8), byte(len(p))}, p...)
}

type trackedConn struct {
	net.Conn
	closed chan<- struct{}
}

func (c trackedConn) Close() error {
	err := c.Conn.Close()
	c.closed <- struct{}{}
	return err
}

func TestExchangeLoopback(t *testing.T) {
	t.Parallel()
	for _, tcp := range []bool{false, true} {
		var fallback []byte
		expected := 1
		if tcp {
			fallback = frame(response(false))
			expected++
		}
		dial := upstream(t, response(tcp), fallback, nil)
		closed := make(chan struct{}, 4)
		got, err := Exchange(t.Context(), query(), func(ctx context.Context, network string) (net.Conn, error) {
			conn, err := dial(ctx, network)
			if err != nil {
				return nil, err
			}
			return trackedConn{conn, closed}, nil
		})
		if err != nil || !bytes.Equal(got, response(false)) {
			t.Fatalf("tcp=%v, error %v, wrong response", tcp, err)
		}
		if len(closed) != expected {
			t.Fatalf("tcp=%v, closed %d connections, want %d", tcp, len(closed), expected)
		}
	}
}

func TestRejectBadReplies(t *testing.T) {
	t.Parallel()
	for off, b := range map[int]byte{0: 0, 2: 1, 5: 0, 7: 2, 13: 'z', 27: 28, 29: 3, 31: 30, 41: 5} {
		r := response(false)
		r[off] = b
		if _, err := Exchange(t.Context(), query(), upstream(t, r, nil, nil)); !errors.Is(err, errReply) {
			t.Errorf("bad byte %d, got %v", off, err)
		}
	}
	mismatch := response(true)
	mismatch[1]++
	if _, err := Exchange(t.Context(), query(), upstream(t, mismatch, nil, nil)); !errors.Is(err, errReply) {
		t.Errorf("mismatched TC, got %v", err)
	}
	for _, bad := range [][]byte{{0}, {0, 1, 0}, {0, 40, 1}, frame(response(true)), frame(query())} {
		if _, err := Exchange(t.Context(), query(), upstream(t, response(true), bad, nil)); err == nil {
			t.Error("accepted incomplete or invalid TCP response")
		}
	}
}

func TestCancelAndTimeout(t *testing.T) {
	t.Parallel()
	ctx, cancel := context.WithTimeout(t.Context(), 2*time.Second)
	defer cancel()
	received := make(chan struct{})
	go func() {
		select {
		case <-received:
			cancel()
		case <-ctx.Done():
		}
	}()
	if _, err := Exchange(ctx, query(), upstream(t, nil, nil, received)); !errors.Is(err, context.Canceled) {
		t.Errorf("cancellation returned %v", err)
	}
	ctx2, cancel2 := context.WithTimeout(t.Context(), 50*time.Millisecond)
	defer cancel2()
	if _, err := Exchange(ctx2, query(), upstream(t, nil, nil, nil)); !errors.Is(err, context.DeadlineExceeded) {
		t.Errorf("timeout returned %v", err)
	}
}

func TestPrivacy(t *testing.T) {
	dials := 0
	dial := func(context.Context, string) (net.Conn, error) {
		dials++
		return nil, errors.New("test.example")
	}
	for _, p := range [][]byte{query()[:15], query()} {
		if _, err := Exchange(t.Context(), p, dial); err == nil || strings.Contains(err.Error(), "test.example") {
			t.Errorf("missing or unsafe error")
		}
	}
	if dials != 1 {
		t.Errorf("%d dials", dials)
	}
}
