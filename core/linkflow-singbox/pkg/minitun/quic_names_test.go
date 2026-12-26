//go:build singbox

package minitun

import (
	"bytes"
	"context"
	"io"
	"net"
	"net/netip"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"

	box "linkflow.local/mini-box"
	"linkflow.local/mini-box/sniff"
	"linkflow.local/mini-box/sniff/snifftest"
)

// The datagram side of forward on a virtual clock. A pipe keeps the boundaries of what is written to it as long
// as the reader has room, so it stands for a datagram socket on both sides.

var quicID = []byte{1, 2, 3, 4, 5, 6, 7, 8}

// shortPacket is a packet of a connection whose handshake is over: nothing in it names a server.
var shortPacket = append([]byte{0x41}, make([]byte, 60)...)

// openNamed is the stack a routed instance runs.
func openNamed(e *box.Engine, emit func([]byte) error) (*Stack, error) {
	return NewRouted(1500, Routes{Flow: e.DialFlow, Outer: e.DialOuter, Recall: new(Recall)}, e.ExchangeDNS, emit)
}

type datagramDial struct {
	name  string
	outer bool
	at    time.Duration
}

type datagramRig struct {
	t      *testing.T
	stack  *Stack
	start  time.Time
	dials  chan datagramDial
	remote chan net.Conn
	fail   atomic.Bool
}

func newDatagramRig(t *testing.T, recall *Recall) *datagramRig {
	r := &datagramRig{t: t, start: time.Now(), dials: make(chan datagramDial, 8), remote: make(chan net.Conn, 8)}
	dial := func(outer bool) FlowDial {
		return func(_ context.Context, network string, dst netip.AddrPort, name string) (net.Conn, error) {
			if network != "udp" || dst != netip.MustParseAddrPort("192.0.2.2:443") {
				t.Errorf("dialed %s %s", network, dst)
			}
			r.dials <- datagramDial{name, outer, time.Since(r.start)}
			if r.fail.Load() {
				return nil, net.ErrClosed
			}
			a, b := net.Pipe()
			r.remote <- b
			return a, nil
		}
	}
	ctx, cancel := context.WithCancel(context.Background())
	r.stack = &Stack{ctx: ctx, cancel: cancel, mtu: 1500, flow: dial(false), outer: dial(true), recall: recall}
	return r
}

// open starts the flow of the client's port and returns the client's end.
func (r *datagramRig) open(port uint16) net.Conn {
	r.t.Helper()
	client, local := net.Pipe()
	if !r.stack.acquire() {
		r.t.Fatal("admission")
	}
	go func() {
		defer r.stack.release()
		r.stack.forward("udp", stack.TransportEndpointID{
			LocalPort: 443, LocalAddress: tcpip.AddrFrom4([4]byte{192, 0, 2, 2}),
			RemotePort: port, RemoteAddress: tcpip.AddrFrom4([4]byte{192, 0, 2, 1}),
		}, local)
	}()
	return client
}

func (r *datagramRig) expect(name string, outer bool, at time.Duration) {
	r.t.Helper()
	synctest.Wait()
	select {
	case d := <-r.dials:
		if d != (datagramDial{name, outer, at}) {
			r.t.Fatalf("dialed %+v, want %q outer=%v at %v", d, name, outer, at)
		}
	default:
		r.t.Fatalf("nothing was dialed, want %q", name)
	}
}

// replayed reads what the server gets and compares it datagram by datagram.
func (r *datagramRig) replayed(want ...[]byte) net.Conn {
	r.t.Helper()
	server := <-r.remote
	b := make([]byte, 2000)
	for i, w := range want {
		n, err := server.Read(b)
		if err != nil || !bytes.Equal(b[:n], w) {
			r.t.Fatalf("datagram %d of %d: %d bytes, %v, want %d", i+1, len(want), n, err, len(w))
		}
	}
	return server
}

func (r *datagramRig) finish() {
	r.t.Helper()
	r.stack.cancel()
	r.stack.workers.Wait()
	synctest.Wait()
	if r.stack.active != 0 || len(r.dials) != 0 {
		r.t.Errorf("%d flows left, %d dials nobody expected", r.stack.active, len(r.dials))
	}
}

func send(t *testing.T, client net.Conn, datagrams ...[]byte) {
	t.Helper()
	for i, d := range datagrams {
		if n, err := client.Write(d); err != nil || n != len(d) {
			t.Fatalf("datagram %d: %v", i, err)
		}
	}
}

func TestQUICFlowIsDialedByItsNameAndReplayed(t *testing.T) {
	for _, ech := range []bool{false, true} {
		synctest.Test(t, func(t *testing.T) {
			r := newDatagramRig(t, nil)
			defer r.finish()
			client := r.open(42000)
			defer client.Close()
			flight := snifftest.Flight(snifftest.V1, quicID, snifftest.Hello("media.service.test", ech, 1800))
			send(t, client, flight[:2]...)
			synctest.Wait()
			if len(r.dials) != 0 {
				t.Fatal("dialed before the ClientHello was whole")
			}
			send(t, client, flight[2])
			r.expect("media.service.test", ech, 0)
			server := r.replayed(flight...)
			defer server.Close()
			// From then on both directions are open.
			go func() { _, _ = client.Write(shortPacket) }()
			b := make([]byte, 100)
			if n, err := server.Read(b); err != nil || !bytes.Equal(b[:n], shortPacket) {
				t.Fatalf("next datagram: %d bytes %v", n, err)
			}
			go func() { _, _ = server.Write([]byte("answer")) }()
			if n, err := client.Read(b); err != nil || string(b[:n]) != "answer" {
				t.Fatalf("answer: %q %v", b[:n], err)
			}
		})
	}
}

// Anything that is not the beginning of a QUIC connection goes on with its first datagram, without a wait.
func TestOtherDatagramsDoNotWait(t *testing.T) {
	garbled := snifftest.Flight(snifftest.V1, quicID, snifftest.Hello("a.test", false, 1800))[0]
	garbled[len(garbled)-1] ^= 1
	for name, first := range map[string][]byte{
		"text": []byte("opaque"), "empty": {}, "short header": shortPacket, "garbled": garbled,
		"no name": snifftest.Flight(snifftest.V1, quicID, snifftest.Hello("", false, 0))[0],
	} {
		t.Run(name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				r := newDatagramRig(t, &Recall{})
				defer r.finish()
				client := r.open(42000)
				defer client.Close()
				send(t, client, first)
				r.expect("", false, 0)
				r.replayed(first).Close()
			})
		})
	}
}

// A UDP server on port 443 can reply after 40 seconds, even when a previous
// flow on the same ports used QUIC. A remembered name is for routing only.
func TestUDP443WaitsForLateReply(t *testing.T) {
	for _, mode := range []string{"routed", "remembered", "global"} {
		t.Run(mode, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				r := newDatagramRig(t, &Recall{})
				defer r.finish()
				name := ""
				switch mode {
				case "remembered":
					name = "media.service.test"
					id := flowID{netip.MustParseAddrPort("192.0.2.1:42000"), netip.MustParseAddrPort("192.0.2.2:443")}
					r.stack.recall.keep(id, sniff.Result{Name: name, Protocol: "quic"})
				case "global":
					dial := r.stack.flow
					r.stack.flow = nil
					r.stack.dial = func(ctx context.Context, network, address string) (net.Conn, error) {
						return dial(ctx, network, netip.MustParseAddrPort(address), "")
					}
				}
				client := r.open(42000)
				defer client.Close()
				first := []byte("request")
				// The global stack connects before reading the first datagram.
				go client.Write(first)
				server := r.replayed(first)
				defer server.Close()
				r.expect(name, false, 0)
				time.Sleep(40 * time.Second)
				go server.Write([]byte("reply"))
				buf := make([]byte, 5)
				if _, err := io.ReadFull(client, buf); err != nil || string(buf) != "reply" {
					t.Fatalf("late reply: %q, %v", buf, err)
				}
				last := time.Now()
				if _, err := server.Read(buf); err != io.EOF || time.Since(last) != time.Minute {
					t.Fatalf("flow ended after %v of silence: %v", time.Since(last), err)
				}
			})
		})
	}
}

func TestQUICHelloThatNeverEnds(t *testing.T) {
	flight := snifftest.Flight(snifftest.V1, quicID, snifftest.Hello("media.service.test", false, 1800))
	for _, tc := range []string{"silence", "repeats", "retired", "late"} {
		t.Run(tc, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				r := newDatagramRig(t, nil)
				defer r.finish()
				client := r.open(42000)
				defer client.Close()
				send(t, client, flight[0])
				switch tc {
				case "silence":
					time.Sleep(prefixLimit)
					r.expect("", false, prefixLimit)
					r.replayed(flight[0]).Close()
				case "repeats": // held only up to the limit, and not for the whole time either
					var sent [][]byte
					for range heldLimit {
						sent = append(sent, flight[0])
					}
					send(t, client, sent[1:]...)
					r.expect("", false, 0)
					r.replayed(sent...).Close()
				case "retired": // the network went away meanwhile: nothing may be dialed any more
					time.Sleep(time.Second)
					r.stack.cancel()
					r.stack.workers.Wait()
					if waited := time.Since(r.start); waited != time.Second {
						t.Errorf("the flow ended after %v", waited)
					}
				case "late": // the client repeats what it got no answer for
					time.Sleep(300 * time.Millisecond)
					send(t, client, flight...)
					r.expect("media.service.test", false, 300*time.Millisecond)
					r.replayed(append([][]byte{flight[0]}, flight...)...).Close()
				}
			})
		})
	}
}

// A connection that goes on after its flow ended keeps its name, also on the stack of the next network, and only
// that connection does.
func TestQUICFlowIsRecalled(t *testing.T) {
	for _, ech := range []bool{false, true} {
		synctest.Test(t, func(t *testing.T) {
			var recall Recall
			r := newDatagramRig(t, &recall)
			flight := snifftest.Flight(snifftest.V1, quicID, snifftest.Hello("media.service.test", ech, 0))
			client := r.open(42000)
			send(t, client, flight...)
			r.expect("media.service.test", ech, 0)
			server := r.replayed(flight...)
			// Half a minute of silence ends the flow; the connection does not know.
			if _, err := server.Read(make([]byte, 1)); err != io.EOF || time.Since(r.start) != 30*time.Second {
				t.Fatalf("the flow ended with %v after %v", err, time.Since(r.start))
			}
			client.Close()
			time.Sleep(90 * time.Second)
			client = r.open(42000)
			send(t, client, shortPacket)
			r.expect("media.service.test", ech, 2*time.Minute)
			r.replayed(shortPacket)
			// Another client port is another connection.
			stranger := r.open(42001)
			send(t, stranger, shortPacket)
			r.expect("", false, 2*time.Minute)
			r.replayed(shortPacket)
			stranger.Close()
			r.finish()
			client.Close()

			r = newDatagramRig(t, &recall) // the next network
			time.Sleep(recallTime - time.Second)
			client = r.open(42000)
			send(t, client, shortPacket)
			r.expect("media.service.test", ech, recallTime-time.Second)
			r.replayed(shortPacket)
			r.finish()
			client.Close()

			r = newDatagramRig(t, &recall)
			time.Sleep(recallTime)
			client = r.open(42000)
			send(t, client, shortPacket)
			r.expect("", false, recallTime)
			r.replayed(shortPacket)
			r.finish()
			client.Close()
			if len(recall.flows) != 0 {
				t.Errorf("%d names kept for good", len(recall.flows))
			}
		})
	}
}

// A new connection from a remembered port speaks for itself, and a failed dial does not lose the name.
func TestQUICRecallFollowsTheLatestConnection(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		r := newDatagramRig(t, &Recall{})
		defer r.finish()
		step := func(name string, dialed bool, at time.Duration, datagrams ...[]byte) {
			t.Helper()
			r.fail.Store(!dialed)
			client := r.open(42000)
			defer client.Close()
			send(t, client, datagrams...)
			if at > time.Since(r.start) {
				time.Sleep(at - time.Since(r.start))
			}
			r.expect(name, false, at)
			if dialed {
				r.replayed(datagrams...).Close()
			}
			synctest.Wait()
		}
		first := snifftest.Flight(snifftest.V1, quicID, snifftest.Hello("a.test", false, 1800))
		step("a.test", false, 0, first...)
		// The client repeats only a part of it.
		step("a.test", true, prefixLimit, first[1])
		step("b.test", true, prefixLimit, snifftest.Flight(snifftest.V2, quicID, snifftest.Hello("b.test", false, 0))...)
		step("b.test", true, prefixLimit, shortPacket)
		step("", true, prefixLimit, snifftest.Flight(snifftest.V1, quicID, snifftest.Hello("", false, 0))...)
		step("", true, prefixLimit, shortPacket)
	})
}

func TestRecallIsBounded(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		var r Recall
		id := func(i int) flowID {
			return flowID{netip.AddrPortFrom(netip.MustParseAddr("192.0.2.1"), uint16(1000+i)), netip.MustParseAddrPort("192.0.2.2:443")}
		}
		for i := range recallLimit + 40 {
			r.keep(id(i), sniff.Result{Name: "a.test", Protocol: "quic"})
			time.Sleep(time.Millisecond)
		}
		if len(r.flows) != recallLimit || r.find(id(39)).Name != "" || r.find(id(40)).Name != "a.test" {
			t.Fatalf("%d names, oldest %+v, next %+v", len(r.flows), r.find(id(39)), r.find(id(40)))
		}
	})
}

// Without a dialer for them, names that may stand for others are not used at all.
func TestOuterNameNeedsItsDialer(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		r := newDatagramRig(t, nil)
		defer r.finish()
		r.stack.outer = nil
		client := r.open(42000)
		defer client.Close()
		flight := snifftest.Flight(snifftest.V1, quicID, snifftest.Hello("media.service.test", true, 0))
		send(t, client, flight...)
		r.expect("", false, 0)
		r.replayed(flight...).Close()
	})
}
