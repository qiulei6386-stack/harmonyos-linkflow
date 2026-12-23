//go:build singbox

package engine

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"io"
	"net"
	"net/http"
	"os"
	"sync"
	"testing"
	"testing/synctest"
	"time"

	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-box/transport/v2raygrpclite"
	M "github.com/sagernet/sing/common/metadata"
	"golang.org/x/net/http2"
	"golang.org/x/net/http2/hpack"
)

// The gRPC transport frame by frame. Streams, datagrams, aborts and refusals against sing-box's own server run in
// mini_node_interop_test.go and mini_transport_interop_test.go.

// rawGRPC is the server's end of one connection.
type rawGRPC struct {
	far    net.Conn
	credit bool        // return flow control, as a server that reads does
	queue  chan []byte // what the server sends, so that it can go on reading, as with a socket; nil hangs up

	mu     sync.Mutex
	wire   bytes.Buffer
	out    *http2.Framer
	fields bytes.Buffer
	encode *hpack.Encoder
	body   []byte
	ended  bool // END_STREAM
	frames int
	pongs  int
}

func openRawGRPC(t *testing.T, credit bool) (net.Conn, *rawGRPC) {
	t.Helper()
	g, err := newMiniGRPCTransport("tls.example.test", 443, miniGRPC{On: true, Service: "svc"})
	if err != nil {
		t.Fatal(err)
	}
	near, far := net.Pipe()
	s := &rawGRPC{far: far, credit: credit, queue: make(chan []byte, 4096)}
	s.out, s.encode = http2.NewFramer(&s.wire, nil), hpack.NewEncoder(&s.fields)
	go s.read()
	go func() {
		defer far.Close()
		for p := range s.queue {
			if p == nil {
				return
			}
			_, _ = far.Write(p)
		}
	}()
	c, err := g.over(near)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { far.Close(); c.Close(); s.queue <- nil })
	synctest.Wait() // the request is there
	return c, s
}

func (s *rawGRPC) read() {
	if _, err := io.ReadFull(s.far, make([]byte, len(http2.ClientPreface))); err != nil {
		return
	}
	in := http2.NewFramer(nil, s.far)
	in.SetMaxReadFrameSize(1 << 20)
	for {
		f, err := in.ReadFrame()
		if err != nil {
			return
		}
		s.mu.Lock()
		s.frames++
		s.mu.Unlock()
		switch f := f.(type) {
		case *http2.SettingsFrame:
			if !f.IsAck() {
				s.write(func(out *http2.Framer) { _ = out.WriteSettings(); _ = out.WriteSettingsAck() })
			}
		case *http2.PingFrame:
			if f.IsAck() {
				s.mu.Lock()
				s.pongs++
				s.mu.Unlock()
			}
		case *http2.DataFrame:
			s.mu.Lock()
			s.body = append(s.body, f.Data()...)
			s.ended = s.ended || f.StreamEnded()
			s.mu.Unlock()
			if n := uint32(len(f.Data())); n > 0 && s.credit {
				s.write(func(out *http2.Framer) { _ = out.WriteWindowUpdate(0, n); _ = out.WriteWindowUpdate(1, n) })
			}
		}
	}
}

func (s *rawGRPC) write(frames func(*http2.Framer)) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.wire.Reset()
	frames(s.out)
	s.queue <- bytes.Clone(s.wire.Bytes())
}

func (s *rawGRPC) headers(end bool, pairs ...string) {
	s.write(func(out *http2.Framer) {
		s.fields.Reset()
		for i := 0; i < len(pairs); i += 2 {
			_ = s.encode.WriteField(hpack.HeaderField{Name: pairs[i], Value: pairs[i+1]})
		}
		_ = out.WriteHeaders(http2.HeadersFrameParam{StreamID: 1, BlockFragment: s.fields.Bytes(), EndHeaders: true, EndStream: end})
	})
}

func (s *rawGRPC) data(end bool, p []byte) {
	s.write(func(out *http2.Framer) { _ = out.WriteData(1, end, p) })
}

func (s *rawGRPC) seen() (body []byte, ended bool, frames, pongs int) {
	s.mu.Lock()
	defer s.mu.Unlock()
	return bytes.Clone(s.body), s.ended, s.frames, s.pongs
}

func grpcMessage(p string) []byte {
	m := append([]byte{0x0a}, binary.AppendUvarint(nil, uint64(len(p)))...)
	m = append(m, p...)
	return append(binary.BigEndian.AppendUint32([]byte{0}, uint32(len(m))), m...)
}

// What the stream says is what arrived, and it never takes a failure for the end.
func TestMiniGRPCMessages(t *testing.T) {
	ok := func(s *rawGRPC) { s.headers(false, ":status", "200", "content-type", "application/grpc") }
	long := string(bytes.Repeat([]byte("0123456789"), 30))
	for name, tc := range map[string]struct {
		send func(*rawGRPC)
		want string
		end  error // nil: any failure but a clean end
	}{
		"one":           {func(s *rawGRPC) { ok(s); s.data(true, grpcMessage("hello")) }, "hello", io.EOF},
		"two together":  {func(s *rawGRPC) { ok(s); s.data(true, append(grpcMessage("one "), grpcMessage(long)...)) }, "one " + long, io.EOF},
		"none":          {func(s *rawGRPC) { ok(s); s.data(true, nil) }, "", io.EOF},
		"with a status": {func(s *rawGRPC) { ok(s); s.data(false, grpcMessage("hello")); s.headers(true, "grpc-status", "0") }, "hello", io.EOF},
		"byte by byte": {func(s *rawGRPC) {
			ok(s)
			for _, b := range grpcMessage(long) {
				s.data(false, []byte{b})
			}
			s.data(true, nil)
		}, long, io.EOF},
		"empty ones between": {func(s *rawGRPC) {
			ok(s)
			s.data(false, append(make([]byte, 5), grpcMessage("")...))
			s.data(true, grpcMessage("hello"))
		}, "hello", io.EOF},
		"cut in the payload":    {func(s *rawGRPC) { ok(s); s.data(true, grpcMessage("hello")[:10]) }, "hel", io.ErrUnexpectedEOF},
		"cut after the head":    {func(s *rawGRPC) { ok(s); s.data(true, grpcMessage("hello")[:7]) }, "", io.ErrUnexpectedEOF},
		"cut before the length": {func(s *rawGRPC) { ok(s); s.data(true, grpcMessage("hello")[:6]) }, "", io.ErrUnexpectedEOF},
		"cut in the head":       {func(s *rawGRPC) { ok(s); s.data(true, grpcMessage("hello")[:3]) }, "", io.ErrUnexpectedEOF},
		"connection lost":       {func(s *rawGRPC) { ok(s); s.data(false, grpcMessage("hello")); s.queue <- nil }, "hello", io.ErrUnexpectedEOF},
		"compressed":            {func(s *rawGRPC) { ok(s); m := grpcMessage("hello"); m[0] = 1; s.data(true, m) }, "", nil},
		"another field":         {func(s *rawGRPC) { ok(s); m := grpcMessage("hello"); m[5] = 0x12; s.data(true, m) }, "", nil},
		"lengths that disagree": {func(s *rawGRPC) { ok(s); m := grpcMessage("hello"); m[4]++; s.data(true, append(m, 0)) }, "", nil},
		"a failed call":         {func(s *rawGRPC) { ok(s); s.data(false, grpcMessage("hello")); s.headers(true, "grpc-status", "14") }, "hello", nil},
		"a refused call":        {func(s *rawGRPC) { s.headers(true, ":status", "200", "grpc-status", "12") }, "", nil},
		"no such page":          {func(s *rawGRPC) { s.headers(false, ":status", "404"); s.data(true, []byte("<html>")) }, "", nil},
	} {
		t.Run(name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				c, s := openRawGRPC(t, true)
				go tc.send(s)
				got, err := io.ReadAll(c)
				if err == nil {
					err = io.EOF
				}
				if string(got) != tc.want || tc.end != nil && err != tc.end || tc.end == nil && err == io.EOF {
					t.Errorf("%q, %v", got, err)
				}
				// However it ended, nothing is left to wait for.
				start := time.Now()
				_ = c.Close()
				if took := time.Since(start); took != 0 {
					t.Errorf("closing took %v", took)
				}
			})
		})
	}
}

func TestMiniGRPCTimeLimits(t *testing.T) {
	exchange := func(t *testing.T, c net.Conn, s *rawGRPC) {
		t.Helper()
		if _, err := c.Write([]byte("ask")); err != nil {
			t.Fatal(err)
		}
		s.data(false, grpcMessage("answer"))
		b := make([]byte, 6)
		if _, err := io.ReadFull(c, b); err != nil || string(b) != "answer" {
			t.Fatalf("%q %v", b, err)
		}
	}
	took := func(t *testing.T, want time.Duration, run func() error) {
		t.Helper()
		start := time.Now()
		if err := run(); !errors.Is(err, os.ErrDeadlineExceeded) || time.Since(start) != want {
			t.Errorf("%v after %v, want %v", err, time.Since(start), want)
		}
	}
	for name, run := range map[string]func(t *testing.T){
		// As mini-box's DNS client uses a stream: a limit on each question, never taken back.
		"one that passes between calls ends nothing": func(t *testing.T) {
			c, s := openRawGRPC(t, true)
			s.headers(false, ":status", "200")
			for range 3 {
				_ = c.SetDeadline(time.Now().Add(5 * time.Second))
				exchange(t, c, s)
				time.Sleep(time.Hour)
			}
			took(t, 0, func() error { _, err := c.Write([]byte("late")); return err })
			took(t, 0, func() error { _, err := c.Read(make([]byte, 8)); return err })
			_ = c.SetDeadline(time.Time{})
			exchange(t, c, s)
		},
		"one that passes in a read": func(t *testing.T) {
			c, s := openRawGRPC(t, true)
			s.headers(false, ":status", "200")
			_ = c.SetReadDeadline(time.Now().Add(3 * time.Second))
			took(t, 3*time.Second, func() error { _, err := c.Read(make([]byte, 8)); return err })
			_ = c.SetReadDeadline(time.Time{})
			took(t, 0, func() error { _, err := c.Read(make([]byte, 8)); return err })
		},
		"one that passes before the answer": func(t *testing.T) {
			c, _ := openRawGRPC(t, true)
			_ = c.SetReadDeadline(time.Now().Add(3 * time.Second))
			took(t, 3*time.Second, func() error { _, err := c.Read(make([]byte, 8)); return err })
		},
		"one that is set while a read waits": func(t *testing.T) {
			c, _ := openRawGRPC(t, true)
			time.AfterFunc(time.Second, func() { _ = c.SetReadDeadline(time.Now().Add(time.Second)) })
			took(t, 2*time.Second, func() error { _, err := c.Read(make([]byte, 8)); return err })
		},
		"one that is moved while a read waits": func(t *testing.T) {
			c, _ := openRawGRPC(t, true)
			_ = c.SetReadDeadline(time.Now().Add(2 * time.Second))
			time.AfterFunc(time.Second, func() { _ = c.SetReadDeadline(time.Now().Add(9 * time.Second)) })
			took(t, 10*time.Second, func() error { _, err := c.Read(make([]byte, 8)); return err })
		},
		"a node that takes no more": func(t *testing.T) {
			c, _ := openRawGRPC(t, false)
			_ = c.SetWriteDeadline(time.Now().Add(2 * time.Second))
			took(t, 2*time.Second, func() error { _, err := c.Write(make([]byte, 1<<20)); return err })
		},
	} {
		t.Run(name, func(t *testing.T) { synctest.Test(t, run) })
	}
}

func TestMiniGRPCGoodbye(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		c, s := openRawGRPC(t, true)
		if _, err := c.Write([]byte("last words")); err != nil {
			t.Fatal(err)
		}
		if err := c.Close(); err != nil {
			t.Fatal(err)
		}
		synctest.Wait()
		if body, ended, _, _ := s.seen(); !bytes.Equal(body, grpcMessage("last words")) || !ended {
			t.Errorf("the node got %q, ended=%t", body, ended)
		}
		if _, err := c.Write([]byte("x")); !errors.Is(err, net.ErrClosed) {
			t.Errorf("a write after the end: %v", err)
		}
		if _, err := c.Read(make([]byte, 1)); !errors.Is(err, net.ErrClosed) {
			t.Errorf("a read after the end: %v", err)
		}
	})
	synctest.Test(t, func(t *testing.T) {
		c, _ := openRawGRPC(t, false)
		go func() { _, _ = c.Write(make([]byte, 1<<20)) }() // more than the node takes
		synctest.Wait()
		start := time.Now()
		_ = c.Close()
		if took := time.Since(start); took > miniGRPCGoodbye {
			t.Errorf("a goodbye nobody takes took %v", took)
		}
	})
}

// A push connection that is silent for hours sends nothing. A server that asks whether it is there gets its answer.
func TestMiniGRPCAnswersOnlyWhenAsked(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		c, s := openRawGRPC(t, true)
		s.headers(false, ":status", "200")
		read := make(chan error, 1)
		go func() { _, err := c.Read(make([]byte, 8)); read <- err }()
		synctest.Wait()
		_, _, before, _ := s.seen()
		time.Sleep(8 * time.Hour)
		synctest.Wait()
		if _, _, frames, _ := s.seen(); frames != before {
			t.Errorf("%d frames on a silent connection", frames-before)
		}
		s.write(func(out *http2.Framer) { _ = out.WritePing(false, [8]byte{1}) })
		synctest.Wait()
		if _, _, frames, pongs := s.seen(); frames != before+1 || pongs != 1 {
			t.Errorf("%d frames and %d answers to a ping", frames-before, pongs)
		}
		s.data(false, grpcMessage("news"))
		if err := <-read; err != nil {
			t.Fatal(err)
		}
	})
}

// An application that stops reading, as a paused video does, stops the node. Otherwise the data waits in a process the
// system ends when memory is short.
func TestMiniGRPCHoldsLittleForAReaderThatStops(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		g, err := newMiniGRPCTransport("tls.example.test", 443, miniGRPC{On: true, Service: "svc"})
		if err != nil {
			t.Fatal(err)
		}
		near, far := net.Pipe()
		var mu sync.Mutex
		sent := 0
		side := &transportSide{serve: func(c net.Conn) {
			for {
				n, err := c.Write(make([]byte, 16<<10))
				mu.Lock()
				sent += n
				mu.Unlock()
				if err != nil {
					return
				}
			}
		}}
		go side.grpc(far, miniGRPC{On: true, Service: "svc"})
		c, err := g.over(near)
		if err != nil {
			t.Fatal(err)
		}
		if _, err := io.ReadFull(c, make([]byte, 1)); err != nil {
			t.Fatal(err)
		}
		synctest.Wait()
		mu.Lock()
		held := sent
		mu.Unlock()
		if held < miniGRPCWindow/2 || held > miniGRPCWindow+64<<10 {
			t.Errorf("%d KiB held for one flow", held>>10)
		}
		// It goes on where it stopped.
		if n, err := io.CopyN(io.Discard, c, 8<<20); err != nil {
			t.Errorf("%d bytes, then %v", n, err)
		}
		_ = c.Close()
		far.Close()
	})
}

// The node cannot tell this request from the one sing-box makes for the same node.
func TestMiniGRPCAsksLikeSingBox(t *testing.T) {
	for _, service := range []string{"synthetic.Service_1", "a-b", ""} {
		var asked []string
		for _, open := range []func(net.Conn) (net.Conn, error){
			func(c net.Conn) (net.Conn, error) {
				g, err := newMiniGRPCTransport("tls.example.test", 8443, miniGRPC{On: true, Service: service})
				if err != nil {
					return nil, err
				}
				return g.over(c)
			},
			func(c net.Conn) (net.Conn, error) {
				client := v2raygrpclite.NewClient(context.Background(), miniHandover{conn: c}, M.ParseSocksaddr("tls.example.test:8443"),
					option.V2RayGRPCOptions{ServiceName: service}, nil)
				return client.DialContext(context.Background())
			},
		} {
			near, far := net.Pipe()
			got := make(chan string, 1)
			go (&http2.Server{}).ServeConn(far, &http2.ServeConnOpts{Handler: http.HandlerFunc(func(_ http.ResponseWriter, r *http.Request) {
				first := make([]byte, len(grpcMessage("first")))
				_, err := io.ReadFull(r.Body, first)
				got <- fmt.Sprintf("%s %s %s %v %d %x %v", r.Method, r.Host, r.RequestURI, r.Header, r.ContentLength, first, err)
			})})
			c, err := open(near)
			if err != nil {
				t.Fatal(err)
			}
			if _, err := c.Write([]byte("first")); err != nil {
				t.Fatal(err)
			}
			select {
			case text := <-got:
				asked = append(asked, text)
			case <-time.After(5 * time.Second):
				t.Fatal("no request")
			}
			_ = c.Close()
			far.Close()
		}
		if asked[0] != asked[1] {
			t.Errorf("mini-box: %s\nsing-box: %s", asked[0], asked[1])
		}
	}
}
