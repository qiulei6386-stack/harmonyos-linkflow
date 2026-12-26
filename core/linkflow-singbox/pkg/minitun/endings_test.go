//go:build singbox

package minitun

import (
	"context"
	"errors"
	"io"
	"net"
	"net/netip"
	"sync/atomic"
	"syscall"
	"testing"
	"testing/synctest"
	"time"

	"github.com/sagernet/gvisor/pkg/tcpip/header"
)

// An application that waits for a message sends nothing, so it finds out by itself only at its next heartbeat that its
// connection went with the old network. It has to be told, and not as if the other side had finished.
func TestWaitingApplicationsHearThatTheirConnectionsAreGone(t *testing.T) {
	p := newPhone(t, echoes(t), nil, 0)
	const waiting = 40
	heard := make(chan error, waiting)
	for range waiting {
		c := p.open()
		ask(t, c, 100)
		go func() {
			_, err := c.Read(make([]byte, 1))
			heard <- err
		}()
	}
	if err := p.under.Close(); err != nil {
		t.Fatal(err)
	}
	limit := time.After(2 * time.Second)
	for i := range waiting {
		select {
		case err := <-heard:
			if err == nil || err == io.EOF {
				t.Fatalf("it looks like an ordinary end: %v", err)
			}
		case <-limit:
			t.Fatalf("%d of %d applications still wait", waiting-i, waiting)
		}
	}
}

// They have heard by the time Reset returns: the TUN is closed right after it.
func TestResetTellsBeforeItReturns(t *testing.T) {
	const open = 40
	p := newPhone(t, echoes(t), nil, 0)
	for range open {
		ask(t, p.open(), 100)
	}
	var told atomic.Int32
	watch := func(b []byte) {
		if h := header.IPv4(b); h.TransportProtocol() == header.TCPProtocolNumber && header.TCP(h.Payload()).Flags().Contains(header.TCPFlagRst) {
			told.Add(1)
		}
	}
	p.watch.Store(&watch)
	p.under.Reset()
	if n := told.Load(); n != open {
		t.Errorf("%d of %d applications have been told", n, open)
	}
}

// A stack has ended when nobody works for it any more, however long a node takes to let go. Whoever comes next relies on that.
func TestCloseWaitsForEveryone(t *testing.T) {
	var began, left atomic.Int32
	slow := func(ctx context.Context) error {
		began.Add(1)
		<-ctx.Done()
		time.Sleep(50 * time.Millisecond)
		left.Add(1)
		return ctx.Err()
	}
	p := newPhone(t, func(ctx context.Context, _, _ string) (net.Conn, error) { return nil, slow(ctx) },
		func(ctx context.Context, _ []byte) ([]byte, error) { return nil, slow(ctx) }, 0)
	p.open()
	for port, b := range map[uint16][]byte{443: []byte("hello"), 53: lookupFor(1)} {
		if _, err := p.datagrams(port).Write(b); err != nil {
			t.Fatal(err)
		}
	}
	for since := time.Now(); began.Load() != 3 && time.Since(since) < 5*time.Second; {
		time.Sleep(time.Millisecond)
	}
	if err := p.under.Close(); err != nil {
		t.Fatal(err)
	}
	if began.Load() != 3 || left.Load() != 3 {
		t.Errorf("%d of a connection, a datagram flow and a lookup began, and %d had ended when the stack was closed", began.Load(), left.Load())
	}
}

// A stack that cannot write any more keeps no connection to a node, although nobody has closed it yet.
func TestStackThatFailsLetsTheNodesGo(t *testing.T) {
	sites := make(chan *site, 2)
	p := newPhone(t, func(context.Context, string, string) (net.Conn, error) {
		a, _ := net.Pipe()
		s := newSite(a)
		s.write = func(b []byte) (int, error) { return len(b), nil }
		sites <- s
		return s, nil
	}, nil, 0)
	p.open()
	if _, err := p.datagrams(443).Write([]byte("hello")); err != nil {
		t.Fatal(err)
	}
	open := []*site{<-sites, <-sites}
	p.under.fail(io.ErrClosedPipe)
	for i, s := range open {
		select {
		case <-s.closed:
		case <-time.After(2 * time.Second):
			t.Errorf("connection %d is still open", i+1)
		}
	}
	if err := p.under.Close(); !errors.Is(err, io.ErrClosedPipe) {
		t.Errorf("it ends with %v", err)
	}
	p.under.outputErr = nil // newPhone looks at it again
}

// What the application sees of the ways in which the node's side ends.
func TestHowAConnectionEnds(t *testing.T) {
	const size = 100_000
	for _, tc := range []struct {
		name  string
		end   error
		whole bool
	}{
		{"a whole reply", io.EOF, true},
		{"a truncated stream", io.ErrUnexpectedEOF, false},
		{"an incomplete frame", &net.OpError{Op: "read", Net: "tcp", Err: io.ErrUnexpectedEOF}, false},
		{"a connection that broke", syscall.ECONNRESET, false},
		{"a network that is gone", net.ErrClosed, false},
	} {
		t.Run(tc.name, func(t *testing.T) {
			p := newPhone(t, func(context.Context, string, string) (net.Conn, error) {
				a, _ := net.Pipe()
				s, left := newSite(a), size
				s.read = func(b []byte) (int, error) {
					if left == 0 {
						return 0, tc.end
					}
					n := min(left, len(b))
					left -= n
					return n, nil
				}
				return s, nil
			}, nil, 0)
			c := p.open()
			_ = c.SetReadDeadline(time.Now().Add(5 * time.Second))
			got, err := io.ReadAll(c)
			var timeout net.Error
			if errors.As(err, &timeout) && timeout.Timeout() {
				t.Fatalf("it hears nothing after %d bytes", len(got))
			}
			if tc.whole && (err != nil || len(got) != size) {
				t.Errorf("%d bytes of %d, %v", len(got), size, err)
			}
			if !tc.whole && err == nil {
				t.Errorf("%d bytes look like the whole reply", len(got))
			}
		})
	}
}

// Both sides have finished, and the application has yet to read most of the reply, which the stack still holds.
func TestSlowApplicationGetsTheWholeReply(t *testing.T) {
	const size = 30_000
	over := make(chan struct{})
	p := newPhone(t, func(context.Context, string, string) (net.Conn, error) {
		a, _ := net.Pipe()
		s, left := newSite(a), size
		s.write = func(b []byte) (int, error) { return len(b), nil }
		s.read = func(b []byte) (int, error) {
			if left == 0 {
				return 0, io.EOF
			}
			n := min(left, len(b))
			left -= n
			return n, nil
		}
		go func() { <-s.closed; close(over) }()
		return s, nil
	}, nil, 8<<10)
	c := p.open()
	if _, err := c.Write([]byte("GET /")); err != nil {
		t.Fatal(err)
	}
	if err := c.CloseWrite(); err != nil {
		t.Fatal(err)
	}
	select {
	case <-over:
	case <-time.After(5 * time.Second):
		t.Fatal("the node's connection is still open")
	}
	time.Sleep(20 * time.Millisecond)
	_ = c.SetReadDeadline(time.Now().Add(5 * time.Second))
	if got, err := io.ReadAll(c); err != nil || len(got) != size {
		t.Errorf("%d bytes of %d, %v", len(got), size, err)
	}
}

func TestUnreachableSiteIsNoEmptyReply(t *testing.T) {
	p := newPhone(t, func(context.Context, string, string) (net.Conn, error) { return nil, errors.New("no way there") }, nil, 0)
	c, err := p.dial(443, 0)
	if err == nil { // else it heard while it was still connecting
		defer c.Close()
		_ = c.SetReadDeadline(time.Now().Add(2 * time.Second))
		_, err = c.Read(make([]byte, 1))
	}
	var timeout net.Error
	if err == nil || err == io.EOF || errors.As(err, &timeout) && timeout.Timeout() {
		t.Errorf("the application sees %v", err)
	}
}

// The other way round: the node's connection goes as soon as the application's is gone.
func TestApplicationThatIsGoneHoldsNothing(t *testing.T) {
	sites := make(chan *site, 1)
	p := newPhone(t, func(context.Context, string, string) (net.Conn, error) {
		a, _ := net.Pipe()
		s := newSite(a)
		sites <- s
		return s, nil
	}, nil, 0)
	c := p.open()
	s := <-sites
	for _, e := range p.ns.RegisteredEndpoints() {
		e.Abort()
	}
	select {
	case <-s.closed:
	case <-time.After(2 * time.Second):
		t.Error("the node's connection is still open")
	}
	c.Close()
}

// A server that has said everything closes first. The application may use its port again at once.
func TestPortIsFreeAgainAfterTheEnd(t *testing.T) {
	p := newPhone(t, func(context.Context, string, string) (net.Conn, error) {
		a, _ := net.Pipe()
		s := newSite(a)
		s.read = func([]byte) (int, error) { return 0, io.EOF }
		return s, nil
	}, nil, 0)
	for i := range 3 {
		c, err := p.dial(443, 40000)
		if err != nil {
			t.Fatalf("connection %d: %v", i+1, err)
		}
		_ = c.SetReadDeadline(time.Now().Add(2 * time.Second))
		if _, err := c.Read(make([]byte, 1)); err != io.EOF {
			t.Fatal(err)
		}
		began := time.Now()
		c.Close()
		// Our end is gone a moment after the phone's.
		for len(p.ns.RegisteredEndpoints())+len(p.under.ns.RegisteredEndpoints()) != 0 && time.Since(began) < 2*time.Second {
			time.Sleep(time.Millisecond)
		}
	}
}

// An application that has sent its request ends its half and reads a reply that takes long. It is cut off when nothing
// comes, not when a time is over.
func TestLongReplyAfterTheRequestIsNotCut(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		toApp, app := net.Pipe()
		defer app.Close()
		toPeer, peer := net.Pipe()
		defer peer.Close()
		s := startPrefix(t, &finishedRequest{Conn: toApp}, func(context.Context, string, netip.AddrPort, string) (net.Conn, error) {
			return newSite(toPeer), nil
		})
		defer s.cancel()
		if _, err := io.ReadFull(peer, make([]byte, len(prefixHead+prefixTail))); err != nil {
			t.Fatal(err)
		}
		for i := range 10 {
			time.Sleep(20 * time.Second)
			go io.WriteString(peer, "part")
			if _, err := io.ReadFull(app, make([]byte, 4)); err != nil {
				t.Fatalf("cut after %d s: %v", 20*(i+1), err)
			}
		}
		began := time.Now()
		waitPrefix(t, s)
		if quiet := time.Since(began); quiet != 30*time.Second {
			t.Errorf("ended after %v without a word", quiet)
		}
	})
}

// A datagram flow ends a minute after the last datagram, whichever side that came from, and one of QUIC after half a minute.
func TestDatagramFlowLastsWhileItIsUsed(t *testing.T) {
	for _, c := range []struct {
		name         string
		fromNode     bool
		idle         time.Duration
		pause, limit time.Duration
	}{
		{"the node sends", true, datagramIdle, 40 * time.Second, time.Minute},
		{"the application sends", false, datagramIdle, 40 * time.Second, time.Minute},
		{"a QUIC server sends", true, quicIdle, 25 * time.Second, 30 * time.Second},
		{"a QUIC client sends", false, quicIdle, 25 * time.Second, 30 * time.Second},
	} {
		t.Run(c.name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				toApp, app := net.Pipe()
				toPeer, peer := net.Pipe()
				over := make(chan struct{})
				go func() {
					defer close(over)
					carryDatagrams(t.Context(), toApp, toPeer, c.idle, nil)
				}()
				from, to := app, peer
				if c.fromNode {
					from, to = peer, app
				}
				for i := range 10 {
					time.Sleep(c.pause)
					go from.Write([]byte("datagram"))
					if _, err := io.ReadFull(to, make([]byte, 8)); err != nil {
						t.Fatalf("ended after %v: %v", time.Duration(i+1)*c.pause, err)
					}
				}
				began := time.Now()
				<-over
				if quiet := time.Since(began); quiet != c.limit {
					t.Errorf("ended after %v without a datagram", quiet)
				}
			})
		})
	}
}

type finishedRequest struct {
	net.Conn
	done bool
}

func (c *finishedRequest) Read(b []byte) (int, error) {
	if c.done {
		return 0, io.EOF
	}
	c.done = true
	return copy(b, prefixHead+prefixTail), nil
}
