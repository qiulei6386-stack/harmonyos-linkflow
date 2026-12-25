//go:build singbox

package minitun

import (
	"context"
	"encoding/binary"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"runtime"
	"runtime/metrics"
	"sync"
	"sync/atomic"
	"testing"
	"time"
)

// An upload the node does not take, and a download the application does not read: what one of them may keep in memory.
func TestStuckUploadIsBounded(t *testing.T) {
	p := newPhone(t, func(context.Context, string, string) (net.Conn, error) {
		a, _ := net.Pipe() // nobody reads
		return newSite(a), nil
	}, nil, 0)
	c := p.open()
	go func() {
		for b := make([]byte, 64<<10); ; {
			if _, err := c.Write(b); err != nil {
				return
			}
		}
	}()
	if taken := settled(&p.sent); taken < 16<<10 || taken > 192<<10 {
		t.Errorf("%d KB were taken in for a node that takes nothing", taken>>10)
	}
}

func TestHeldDownloadIsBounded(t *testing.T) {
	const kernel = 64 << 10 // what the phone itself takes in for the application
	var taken atomic.Int64
	p := newPhone(t, func(context.Context, string, string) (net.Conn, error) {
		a, _ := net.Pipe()
		s := newSite(a)
		s.read = func(b []byte) (int, error) {
			n := min(len(b), 16<<10)
			taken.Add(int64(n))
			return n, nil
		}
		return s, nil
	}, nil, kernel)
	p.open()
	if n := settled(&taken); n < 16<<10 || n > kernel+192<<10 {
		t.Errorf("%d KB were fetched for an application that reads nothing", n>>10)
	}
}

// A fast transfer gets more room than a slow one, but not without end: it may stop at any moment.
func TestTransferThatStopsIsBounded(t *testing.T) {
	measures(t)
	const fast, kernel = 4 << 20, 64 << 10
	t.Run("upload", func(t *testing.T) {
		stopped := make(chan struct{})
		p := newPhone(t, func(context.Context, string, string) (net.Conn, error) {
			a, _ := net.Pipe()
			s := newSite(a)
			left := fast
			s.write = func(b []byte) (int, error) {
				n := min(left, len(b))
				left -= n
				if n < len(b) {
					close(stopped)
					<-s.closed
					return n, net.ErrClosed
				}
				return n, nil
			}
			return s, nil
		}, nil, 0)
		c := p.open()
		go func() {
			for b := make([]byte, 64<<10); ; {
				if _, err := c.Write(b); err != nil {
					return
				}
			}
		}()
		// A gap between packets during the transfer is not a blocked write.
		select {
		case <-stopped:
		case <-time.After(20 * time.Second):
			t.Fatalf("upload did not reach the blocked write after %d bytes, %d bytes sent", fast, p.sent.Load())
		}
		if held := settled(&p.sent) - fast; held < 16<<10 || held > 256<<10 {
			t.Errorf("%d KB were taken in for a node that takes nothing any more", held>>10)
		} else {
			t.Logf("%d KB", held>>10)
		}
	})
	t.Run("download", func(t *testing.T) {
		var given atomic.Int64
		p := newPhone(t, func(context.Context, string, string) (net.Conn, error) {
			a, _ := net.Pipe()
			s := newSite(a)
			s.read = func(b []byte) (int, error) {
				n := min(len(b), 16<<10)
				given.Add(int64(n))
				return n, nil
			}
			return s, nil
		}, nil, kernel)
		c := p.open()
		_ = c.SetReadDeadline(time.Now().Add(20 * time.Second))
		if _, err := io.CopyN(io.Discard, c, fast); err != nil {
			t.Fatal(err)
		}
		if held := settled(&given) - fast; held < 16<<10 || held > kernel+256<<10 {
			t.Errorf("%d KB were fetched for an application that reads nothing any more", held>>10)
		} else {
			t.Logf("%d KB", held>>10)
		}
	})
}

// Above the limit an application hears at once that there is no room, and does not wait. When there is some again, it is let in.
func TestNoRoomForMore(t *testing.T) {
	p := newPhone(t, echoes(t), func(_ context.Context, q []byte) ([]byte, error) { return replyTo(q), nil }, 0)
	set := func(count *int, n int) {
		p.under.admission.Lock()
		defer p.under.admission.Unlock()
		*count = n
	}
	set(&p.under.active, flowLimit)
	began := time.Now()
	if c, err := p.dial(443, 0); err == nil {
		c.Close()
		t.Error("one connection more than there is room for")
	} else if took := time.Since(began); took > 500*time.Millisecond {
		t.Errorf("it heard after %v", took)
	}
	set(&p.under.active, 0)
	ask(t, p.open(), 100)

	answered := func(port uint16, question []byte) bool {
		c := p.datagrams(port)
		_ = c.SetDeadline(time.Now().Add(100 * time.Millisecond))
		_, _ = c.Write(question)
		_, err := c.Read(make([]byte, 1000))
		return err == nil
	}
	for _, tc := range []struct {
		name  string
		count *int
		limit int
		port  uint16
	}{{"flow", &p.under.flows, datagramLimit, 443}, {"lookup", &p.under.lookups, flowLimit, 53}} {
		set(tc.count, tc.limit)
		if answered(tc.port, lookupFor(1)) {
			t.Errorf("one %s more than there is room for", tc.name)
		}
		set(tc.count, 0)
		if !answered(tc.port, lookupFor(1)) {
			t.Errorf("no %s although there is room", tc.name)
		}
	}
}

// measures leaves out a test that measures sizes or times when the tests are told to be short, as they are with the race
// detector: gVisor's idle goroutines run in circles under it.
func measures(t *testing.T) {
	t.Helper()
	if testing.Short() {
		t.Skip("a measurement")
	}
}

// settled waits until a counter has begun to move, and then has not moved for a while.
func settled(n *atomic.Int64) int64 {
	last, since, patience := int64(0), time.Now(), 5*time.Second
	for time.Since(since) < patience {
		if now := n.Load(); now != last {
			last, since, patience = now, time.Now(), 300*time.Millisecond
		}
		time.Sleep(5 * time.Millisecond)
	}
	return last
}

// Most connections of a phone are quiet: they wait for a message.
func TestQuietConnectionsHoldLittle(t *testing.T) {
	measures(t)
	const quiet, size = 200, 20_000
	p := newPhone(t, func(context.Context, string, string) (net.Conn, error) {
		a, _ := net.Pipe()
		s, got := newSite(a), make(chan int, 1)
		s.write = func(b []byte) (int, error) {
			got <- len(b)
			return len(b), nil
		}
		left := 0
		s.read = func(b []byte) (int, error) {
			for left == 0 {
				select {
				case left = <-got:
				case <-s.closed:
					return 0, net.ErrClosed
				}
			}
			n := min(left, len(b))
			left -= n
			return n, nil
		}
		return s, nil
	}, nil, 0)
	b := make([]byte, size)
	use := func() {
		c := p.open()
		_ = c.SetDeadline(time.Now().Add(5 * time.Second))
		if _, err := c.Write(b); err != nil {
			t.Fatal(err)
		}
		if _, err := io.ReadFull(c, b); err != nil {
			t.Fatal(err)
		}
		_ = c.SetDeadline(time.Time{})
	}
	each := holds(use, quiet)
	t.Logf("%d KB for each connection, both ends of it", each>>10)
	if each > 40<<10 {
		t.Error("that is more than a connection needs that only waits")
	}
}

// holds is what one use leaves behind in memory.
func holds(use func(), times int64) int64 {
	held := func() int64 {
		var m runtime.MemStats
		runtime.GC()
		runtime.GC()
		runtime.ReadMemStats(&m)
		return int64(m.HeapAlloc + m.StackInuse)
	}
	for range 20 {
		use()
	}
	before := held()
	for range times {
		use()
	}
	return (held() - before) / times
}

// Datagram flows have no end that anyone would tell. An application with many peers leaves hundreds of them behind, which
// wait for a minute.
func TestQuietDatagramFlowsHoldLittle(t *testing.T) {
	measures(t)
	const quiet = 200
	p := newPhone(t, func(context.Context, string, string) (net.Conn, error) {
		a, _ := net.Pipe()
		s, got := newSite(a), make(chan int, 1)
		s.write = func(b []byte) (int, error) { got <- len(b); return len(b), nil }
		s.read = func([]byte) (int, error) {
			select {
			case n := <-got:
				return n, nil
			case <-s.closed:
				return 0, net.ErrClosed
			}
		}
		return s, nil
	}, nil, 0)
	each := holds(func() {
		c := p.datagrams(443)
		_ = c.SetDeadline(time.Now().Add(5 * time.Second))
		if _, err := c.Write(make([]byte, 1200)); err != nil {
			t.Fatal(err)
		}
		if _, err := c.Read(make([]byte, 1500)); err != nil {
			t.Fatal(err)
		}
		_ = c.SetDeadline(time.Time{})
	}, quiet)
	t.Logf("%d KB for each flow, both ends of it", each>>10)
	if each > 50<<10 {
		t.Error("that is more than a flow needs that only waits")
	}
}

// A video comes in bursts, and the application acknowledges each one at once. An alarm for each of them would wake the phone
// once more every time, for nothing.
func TestDownloadSetsNoAlarmForEachBurst(t *testing.T) {
	measures(t)
	if os.Getenv("LINKFLOW_ALONE") == "" { // the connections of other tests set off alarms a minute after their end
		child := exec.CommandContext(t.Context(), os.Args[0], "-test.run=^TestDownloadSetsNoAlarmForEachBurst$", "-test.v")
		child.Env = append(os.Environ(), "LINKFLOW_ALONE=1")
		out, err := child.CombinedOutput()
		if t.Logf("%s", out); err != nil {
			t.Error(err)
		}
		return
	}
	const bursts = 200
	next := make(chan struct{})
	var given atomic.Int64
	p := newPhone(t, func(context.Context, string, string) (net.Conn, error) {
		a, _ := net.Pipe()
		s := newSite(a)
		s.read = func(b []byte) (int, error) {
			select {
			case <-next:
				n := min(len(b), 16<<10)
				given.Add(int64(n))
				return n, nil
			case <-s.closed:
				return 0, net.ErrClosed
			}
		}
		return s, nil
	}, nil, 0)
	c := p.open()
	var taken atomic.Int64
	go func() {
		for b := make([]byte, 64<<10); ; {
			n, err := c.Read(b)
			if err != nil {
				return
			}
			taken.Add(int64(n))
		}
	}()
	arrived := func() {
		t.Helper()
		for end := time.Now().Add(5 * time.Second); taken.Load() != given.Load(); time.Sleep(time.Millisecond) {
			if time.Now().After(end) {
				t.Fatalf("%d of %d bytes arrived", taken.Load(), given.Load())
			}
		}
	}
	started := func() uint64 { // each alarm that goes off starts a goroutine
		s := []metrics.Sample{{Name: "/sched/goroutines-created:goroutines"}}
		metrics.Read(s)
		return s[0].Value.Uint64()
	}
	next <- struct{}{}
	arrived()
	before := started()
	for range bursts {
		next <- struct{}{}
		time.Sleep(3 * time.Millisecond)
	}
	arrived()
	n := started() - before
	t.Logf("%d alarms for %d bursts", n, bursts)
	if n > bursts/10 {
		t.Error("the phone is woken after the bursts")
	}
}

// The last packet of a burst is lost, and nothing follows it that would show it.
func TestLostLastPacketIsSentAgain(t *testing.T) {
	p := newPhone(t, func(context.Context, string, string) (net.Conn, error) {
		a, _ := net.Pipe()
		s, given := newSite(a), false
		s.read = func(b []byte) (int, error) {
			if given {
				<-s.closed
				return 0, net.ErrClosed
			}
			given = true
			return copy(b, make([]byte, 4000)), nil
		}
		return s, nil
	}, nil, 0)
	var lost atomic.Bool
	p.lose = func(b []byte) bool {
		return len(b) > 100 && len(b) < phoneMTU && !lost.Swap(true)
	}
	c := p.open()
	began := time.Now()
	_ = c.SetDeadline(began.Add(5 * time.Second))
	if _, err := io.ReadFull(c, make([]byte, 4000)); err != nil {
		t.Fatal(err)
	}
	took := time.Since(began)
	t.Logf("everything had arrived after %v", took.Round(time.Millisecond))
	if !lost.Load() || took > time.Second {
		t.Errorf("lost: %v, and it took %v", lost.Load(), took)
	}
}

// A page asks for many names, each from a socket of its own. Answered lookups must not take the room of connections.
func TestLookupsLeaveRoomForConnections(t *testing.T) {
	p := newPhone(t, echoes(t), func(_ context.Context, q []byte) ([]byte, error) { return replyTo(q), nil }, 0)
	const lookups = 1500
	for i := range lookups {
		c := p.datagrams(53)
		_ = c.SetDeadline(time.Now().Add(2 * time.Second))
		q := lookupFor(byte(i))
		binary.BigEndian.PutUint16(q, uint16(i))
		if _, err := c.Write(q); err != nil {
			t.Fatal(err)
		}
		b := make([]byte, 100)
		if n, err := c.Read(b); err != nil || string(b[:n]) != string(replyTo(q)) {
			t.Fatalf("lookup %d of %d: %v", i+1, lookups, err)
		}
		c.Close()
	}
	ask(t, p.open(), 1000)
}

func TestManyConnectionsAtOnce(t *testing.T) {
	const many = 700
	p := newPhone(t, echoes(t), nil, 0)
	var failed atomic.Int32
	var all sync.WaitGroup
	hold := make(chan struct{})
	for range many {
		all.Go(func() {
			c, err := p.dial(443, 0)
			if err != nil {
				failed.Add(1)
				return
			}
			defer c.Close()
			_ = c.SetDeadline(time.Now().Add(10 * time.Second))
			if _, err = c.Write([]byte("hello")); err == nil {
				_, err = c.Read(make([]byte, 5))
			}
			if err != nil {
				failed.Add(1)
			}
			<-hold
		})
	}
	time.AfterFunc(3*time.Second, func() { close(hold) })
	all.Wait()
	if n := failed.Load(); n != 0 {
		t.Errorf("%d of %d connections do not work", n, many)
	}
}

// However many datagram flows there are, a connection finds room.
func TestDatagramsLeaveRoomForConnections(t *testing.T) {
	p := newPhone(t, echoes(t), nil, 0)
	for i := range 2 * flowLimit {
		if _, err := p.datagrams(uint16(10000 + i)).Write([]byte("hello")); err != nil {
			t.Fatal(err)
		}
	}
	ask(t, p.open(), 1000)
}

// The kernel may take a packet late. That makes the others wait, and costs none of them.
func TestSlowKernelLosesNoPacket(t *testing.T) {
	const datagrams = 2000
	p := newPhone(t, func(context.Context, string, string) (net.Conn, error) {
		a, _ := net.Pipe()
		s, i := newSite(a), 0
		s.read = func(b []byte) (int, error) {
			if i == datagrams {
				<-s.closed
				return 0, net.ErrClosed
			}
			i++
			return copy(b, fmt.Sprintf("%05d", i)), nil
		}
		return s, nil
	}, nil, 0)
	var arrived atomic.Int64
	watch := func([]byte) {
		if arrived.Add(1)%500 == 1 {
			time.Sleep(20 * time.Millisecond)
		}
	}
	p.watch.Store(&watch)
	if _, err := p.datagrams(443).Write([]byte("go")); err != nil {
		t.Fatal(err)
	}
	if n := settled(&arrived); n != datagrams {
		t.Errorf("%d of %d datagrams arrived", n, datagrams)
	}
}
