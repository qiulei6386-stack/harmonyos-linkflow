//go:build singbox

package minitun

import (
	"bytes"
	"context"
	"encoding/binary"
	"errors"
	"fmt"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/header"
)

func lookupFor(name byte) []byte {
	return []byte{0xab, name, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0, 1, name, 0, 0, 1, 0, 1}
}

func replyTo(query []byte) []byte {
	reply := bytes.Clone(query)
	reply[2], reply[3] = 0x81, 0x80
	return reply
}

// expectReply also checks that it comes from the address that was asked and goes to the socket that did.
func expectReply(t *testing.T, out chan []byte, v6 bool, query []byte) {
	t.Helper()
	p, asked := receive(t, out), datagram(v6, 53, query)
	offset, source, target, size := 20, 12, 16, 4
	if v6 {
		offset, source, target, size = 40, 8, 24, 16
	}
	u := header.UDP(p[offset:])
	if u.SourcePort() != 53 || u.DestinationPort() != 42000 || !bytes.Equal(u.Payload(), replyTo(query)) ||
		!bytes.Equal(p[source:source+size], asked[target:target+size]) || !bytes.Equal(p[target:target+size], asked[source:source+size]) {
		t.Fatalf("wrong reply %x to %x", p, asked)
	}
}

type failures struct {
	mu   sync.Mutex
	seen []Lookup
}

func (f *failures) note(l Lookup, _ error) {
	f.mu.Lock()
	defer f.mu.Unlock()
	f.seen = append(f.seen, l)
}

func (f *failures) wait(t *testing.T, n int) []Lookup {
	t.Helper()
	for begin := time.Now(); ; time.Sleep(time.Millisecond) {
		f.mu.Lock()
		seen := append([]Lookup(nil), f.seen...)
		f.mu.Unlock()
		if len(seen) == n {
			return seen
		}
		if time.Since(begin) > 2*time.Second || len(seen) > n {
			t.Fatalf("%d failures, want %d", len(seen), n)
		}
	}
}

// One socket asks for the IPv4 and the IPv6 addresses of a name. The second question used to wait for the first answer.
func TestLookupsOfOneSocketDoNotWait(t *testing.T) {
	hold := make(chan struct{})
	s, out := fixture(t, nil, func(ctx context.Context, q []byte) ([]byte, error) {
		if q[1] == 'a' {
			select {
			case <-hold:
			case <-ctx.Done():
				return nil, ctx.Err()
			}
		}
		return replyTo(q), nil
	})
	inject(t, s, datagram(false, 53, lookupFor('a')))
	inject(t, s, datagram(false, 53, lookupFor('b')))
	expectReply(t, out, false, lookupFor('b'))
	close(hold)
	expectReply(t, out, false, lookupFor('a'))
}

// However many questions there are, only so many are under way at once. One that finds no place is asked again by its
// application, and there is room again as soon as others are answered.
func TestLookupsAreBounded(t *testing.T) {
	hold := make(chan struct{})
	var asked atomic.Int32
	s, out := fixture(t, nil, func(ctx context.Context, q []byte) ([]byte, error) {
		asked.Add(1)
		select {
		case <-hold:
			return replyTo(q), nil
		case <-ctx.Done():
			return nil, ctx.Err()
		}
	})
	for i := range flowLimit + 5 {
		inject(t, s, datagram(false, 53, lookupFor(byte(i))))
	}
	for begin := time.Now(); asked.Load() < flowLimit && time.Since(begin) < 2*time.Second; time.Sleep(time.Millisecond) {
	}
	if n := asked.Load(); n != flowLimit {
		t.Fatalf("%d at once, want %d", n, flowLimit)
	}
	for range flowLimit { // one by one: the test's queue is short
		hold <- struct{}{}
		receive(t, out)
	}
	close(hold)
	inject(t, s, datagram(false, 53, lookupFor('z')))
	expectReply(t, out, false, lookupFor('z'))
}

// A stack ends with its network. What it had not answered is answered by the next one, to the same socket.
func TestNextStackAnswersWhatTheLastDidNot(t *testing.T) {
	for _, v6 := range []bool{false, true} {
		for _, end := range []string{"closed", "failed", "empty"} {
			t.Run(fmt.Sprintf("v6=%t %s", v6, end), func(t *testing.T) {
				asked := make(chan struct{}, 4)
				old, none := fixture(t, nil, func(ctx context.Context, q []byte) ([]byte, error) {
					asked <- struct{}{}
					switch end {
					case "closed":
						<-ctx.Done()
						return nil, ctx.Err()
					case "empty":
						return nil, nil
					}
					return nil, errors.New("the network is gone")
				})
				var failed failures
				old.OnFailure(failed.note)
				// Two sockets' worth of questions on one: both have to come back.
				inject(t, old, datagram(v6, 53, lookupFor('a')))
				inject(t, old, datagram(v6, 53, lookupFor('b')))
				<-asked
				<-asked
				if end == "closed" {
					failed.wait(t, 0)
					if err := old.Close(); err != nil {
						t.Fatal(err)
					}
				}
				lost := failed.wait(t, 2)
				if len(none) != 0 {
					t.Fatal("an answer to a lookup that failed")
				}

				next, out := fixture(t, nil, func(_ context.Context, q []byte) ([]byte, error) { return replyTo(q), nil })
				next.OnFailure(func(_ Lookup, err error) { t.Error(err) })
				got := map[byte]bool{}
				for _, l := range lost {
					next.Resume(l)
				}
				for range lost {
					p := receive(t, out)
					got[p[len(p)-6]] = true // the name
				}
				if !got['a'] || !got['b'] {
					t.Errorf("answers for %v", got)
				}
				// The socket goes on asking as if nothing had happened.
				inject(t, next, datagram(v6, 53, lookupFor('c')))
				expectReply(t, out, v6, lookupFor('c'))
			})
		}
	}
}

// The time an application waits runs from its question, over however many networks: a lookup is not passed on for ever. That
// holds for each question of a socket.
func TestLookupIsNotPassedOnForEver(t *testing.T) {
	s, _ := fixture(t, nil, func(context.Context, []byte) ([]byte, error) { return nil, errors.New("no network yet") })
	var failed failures
	s.OnFailure(failed.note)
	asked := map[string]time.Time{}
	for i, name := range []byte{'a', 'b', 'c'} {
		l, ok := ReadLookup(datagram(false, 53, lookupFor(name)))
		if !ok {
			t.Fatal("not read")
		}
		l.asked = time.Now().Add(-lookupTime + time.Duration(i+3)*100*time.Millisecond)
		asked[string(l.query)] = l.asked
		s.Resume(l)
	}
	again := failed.wait(t, len(asked))
	for _, l := range again {
		if !asked[string(l.query)].Equal(l.asked) {
			t.Errorf("%q was asked %v ago, want %v", l.query, time.Since(l.asked), time.Since(asked[string(l.query)]))
		}
	}
	time.Sleep(510 * time.Millisecond)
	for _, l := range again {
		s.Resume(l)
	}
	time.Sleep(20 * time.Millisecond)
	failed.wait(t, len(asked))
	s.admission.Lock()
	pending := s.lookups
	s.admission.Unlock()
	if pending != 0 {
		t.Errorf("%d are still under way", pending)
	}
}

// The time that a lookup may take runs from the question on, also on the next network.
func TestLookupEndsInTime(t *testing.T) {
	until := make(chan time.Time, 1)
	s, _ := fixture(t, nil, func(ctx context.Context, _ []byte) ([]byte, error) {
		end, _ := ctx.Deadline()
		until <- end
		return nil, errors.New("no network yet")
	})
	l, _ := ReadLookup(datagram(false, 53, lookupFor('a')))
	l.asked = l.asked.Add(-6 * time.Second)
	s.Resume(l)
	if after := (<-until).Sub(l.asked); after != 10*time.Second {
		t.Errorf("it would go on until %v after the question", after)
	}
}

// An answer that comes at the last moment still reaches the application, and nobody has to ask again.
func TestAnswerAtTheLastMomentArrives(t *testing.T) {
	asked := make(chan struct{})
	s, out := fixture(t, nil, func(ctx context.Context, q []byte) ([]byte, error) {
		close(asked)
		<-ctx.Done()
		return replyTo(q), nil
	})
	s.OnFailure(func(_ Lookup, err error) { t.Error(err) })
	inject(t, s, datagram(false, 53, lookupFor('a')))
	<-asked
	if err := s.Close(); err != nil {
		t.Fatal(err)
	}
	expectReply(t, out, false, lookupFor('a'))
}

// Nobody is told of a lookup that was answered, or that took so long that the application has given up.
func TestAnsweredLookupIsNoFailure(t *testing.T) {
	s, out := fixture(t, nil, func(_ context.Context, q []byte) ([]byte, error) { return replyTo(q), nil })
	s.OnFailure(func(_ Lookup, err error) { t.Error(err) })
	inject(t, s, datagram(false, 53, lookupFor('a')))
	expectReply(t, out, false, lookupFor('a'))
}

func TestReadLookup(t *testing.T) {
	for _, v6 := range []bool{false, true} {
		question := datagram(v6, 53, lookupFor('a'))
		l, ok := ReadLookup(question)
		if again := udpPacket(nil, l.id.RemoteAddress, l.id.LocalAddress, l.id.RemotePort, l.id.LocalPort, l.query); !ok || !bytes.Equal(again, question) || l.over() {
			t.Errorf("v6=%t: %v %t", v6, l, ok)
		}
		clear(question) // the caller's buffer is used again
		if !bytes.Equal(l.query, lookupFor('a')) {
			t.Error("the lookup shares the buffer")
		}
	}
	broken := datagram(false, 53, lookupFor('a'))
	broken[len(broken)-1]++
	for name, p := range map[string][]byte{
		"nothing":            nil,
		"another port":       datagram(false, 443, lookupFor('a')),
		"a stream":           segment(53, 1, 0, header.TCPFlagSyn, ""),
		"a broken datagram":  broken,
		"half of one":        datagram(false, 53, lookupFor('a'))[:30],
		"half of a v6 one":   datagram(true, 53, lookupFor('a'))[:44],
		"not even a version": {0, 1, 2},
	} {
		if _, ok := ReadLookup(p); ok {
			t.Errorf("%s was read as a lookup", name)
		}
	}
}

// The sum of a datagram can come to 0, which would say that it has none. IPv6 takes no such datagram.
func TestSumOfZero(t *testing.T) {
	for _, from := range []tcpip.Address{siteAddr, siteAddr6} {
		to := phoneAddr
		if from == siteAddr6 {
			to = tcpip.AddrFrom16([16]byte{0x20, 1, 0xd, 0xb8, 15: 1})
		}
		b := udpPacket(nil, from, to, 443, 40000, []byte{0, 0})
		payload := binary.BigEndian.AppendUint16(nil, header.UDP(b[ipHeader(from):]).Checksum()) // brings the sum to 0
		b = udpPacket(nil, from, to, 443, 40000, payload)
		if sum := header.UDP(b[ipHeader(from):]).Checksum(); sum != 0xffff || validate(b) == 0 {
			t.Errorf("the sum is %#x, and the packet is valid: %v", sum, validate(b) != 0)
		}
	}
}

func opening(from, to uint16, flags header.TCPFlags) []byte {
	b, body := ipPacket(nil, phoneAddr, siteAddr, header.TCPProtocolNumber, header.TCPMinimumSize)
	h := header.TCP(body)
	h.Encode(&header.TCPFields{SrcPort: from, DstPort: to, SeqNum: 1000, DataOffset: header.TCPMinimumSize, Flags: flags, WindowSize: 65535})
	h.SetChecksum(^h.CalculateChecksum(header.PseudoHeaderChecksum(header.TCPProtocolNumber, phoneAddr, siteAddr, uint16(len(h)))))
	return b
}

// What found no network is told apart, and the next stack takes it in as if it came only now. Not if it is too old: its
// application has given up.
func TestOpenings(t *testing.T) {
	const syn = header.TCPFlagSyn
	for flags, want := range map[header.TCPFlags]bool{
		syn: true, syn | header.TCPFlagEce | header.TCPFlagCwr: true, header.TCPFlagAck: false, syn | header.TCPFlagAck: false,
		header.TCPFlagRst: false, header.TCPFlagFin | header.TCPFlagAck: false,
	} {
		if _, ok := ReadOpening(opening(40000, 443, flags)); ok != want {
			t.Errorf("a packet with the flags %v opens a connection: %v", flags, ok)
		}
	}
	if _, ok := ReadOpening(udpPacket(nil, phoneAddr, siteAddr, 40000, 443, nil)); ok {
		t.Error("a datagram opens a connection")
	}
	b := opening(40000, 443, syn)
	o, ok := ReadOpening(b)
	for i, tc := range []struct {
		packet []byte
		same   bool
	}{{opening(40000, 443, syn), true}, {opening(40001, 443, syn), false}, {opening(40000, 80, syn), false}} {
		if as, _ := ReadOpening(tc.packet); !ok || o.Same(as) != tc.same {
			t.Errorf("%d: the same connection: %v", i, !tc.same)
		}
	}
	clear(b) // the reader uses it again

	p := newPhone(t, echoes(t), nil, 0)
	var answers atomic.Int32
	watch := func(b []byte) {
		if h := header.TCP(header.IPv4(b).Payload()); h.Flags().Contains(syn|header.TCPFlagAck) && h.AckNumber() == 1001 {
			answers.Add(1)
		}
	}
	p.watch.Store(&watch)
	old := o
	old.came = old.came.Add(-openingTime)
	p.under.Open(old)
	time.Sleep(50 * time.Millisecond)
	if n := answers.Load(); n != 0 {
		t.Errorf("%d answers for one that is too old", n)
	}
	p.under.Open(o)
	for end := time.Now().Add(2 * time.Second); answers.Load() == 0 && time.Now().Before(end); time.Sleep(time.Millisecond) {
	}
	if answers.Load() == 0 {
		t.Error("the next stack does not answer it")
	}
}
