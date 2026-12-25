//go:build singbox && linux

package engine

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"os/exec"
	"slices"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	"github.com/sagernet/gvisor/pkg/tcpip/header"

	minibox "linkflow.local/mini-box"
)

// What the applications of the phone notice of mini-box: they are the kernel of this host, behind a real TUN.
// Run as in real_tun_linux_test.go.

type miniApplications struct {
	*miniInstance
	*testing.T
	dials atomic.Int32
}

const applicationSite = "203.0.113.9:443"

func openMiniApplications(t *testing.T) *miniApplications {
	t.Helper()
	miniTestProtector(t, func(int) int32 { return 0 })
	fd, ip := realTun(t)
	ip("route", "add", "203.0.113.0/24", "dev", "lf-test0")
	a := &miniApplications{T: t}
	echo := func(context.Context, string, string) (net.Conn, error) {
		a.dials.Add(1)
		c, r := net.Pipe()
		go func() { _, _ = io.Copy(r, r); r.Close() }()
		return c, nil
	}
	inst, err := startMiniInstance(StartParams{TunFd: fd}, routedMiniSpec(t, testPlan()), minibox.Outbounds{Proxy: echo, Direct: echo}, nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { inst.Stop() })
	a.miniInstance = inst.(*miniInstance)
	return a
}

// use opens a connection, or takes c, and has one request answered on it.
func (a *miniApplications) use(c net.Conn, patience time.Duration) (net.Conn, error) {
	end := time.Now().Add(patience)
	if c == nil {
		var err error
		if c, err = net.DialTimeout("tcp", applicationSite, patience); err != nil {
			return nil, err
		}
	}
	hello := []byte("GET / HTTP/1.1\r\nHost: www.example.com\r\n\r\n")
	_ = c.SetDeadline(end)
	_, err := c.Write(hello)
	if err == nil {
		_, err = io.ReadFull(c, make([]byte, len(hello)))
	}
	if err != nil {
		c.Close()
		return nil, err
	}
	return c, c.SetDeadline(time.Time{})
}

func (a *miniApplications) change(u NetworkUpdate) {
	a.Helper()
	if _, _, err := a.ApplyNetworkUpdate(u); err != nil {
		a.Fatal(err)
	}
}

var (
	applicationsCellular = NetworkUpdate{Bearer: "CELLULAR", IfaceName: "r0", NetID: 9, Available: true}
	applicationsLost     = NetworkUpdate{Bearer: "LOST"}
)

// A messenger waits for messages on a connection that is quiet for minutes. When mini-box gives it up it has to say so: the
// messenger would else wait on until its next heartbeat, and get nothing meanwhile.
func TestRealTunWaitingApplicationsHearAtOnce(t *testing.T) {
	requireRealTun(t)
	for name, end := range map[string]func(*miniApplications){
		"another network": func(a *miniApplications) { a.change(applicationsCellular) },
		"no network":      func(a *miniApplications) { a.change(applicationsLost) },
		"the VPN ends": func(a *miniApplications) {
			if err := a.Stop(); err != nil {
				a.Error(err)
			}
		},
	} {
		t.Run(name, func(t *testing.T) {
			a := openMiniApplications(t)
			heard := make(chan error, 20)
			for range cap(heard) {
				c, err := a.use(nil, 3*time.Second)
				if err != nil {
					t.Fatal(err)
				}
				t.Cleanup(func() { c.Close() })
				go func() {
					_, err := c.Read(make([]byte, 1))
					heard <- err
				}()
			}
			time.Sleep(50 * time.Millisecond) // until all of them wait
			began := time.Now()
			end(a)
			for range cap(heard) {
				select {
				case err := <-heard:
					if err == nil || err == io.EOF {
						t.Errorf("an application takes it for the end of a whole message: %v", err)
					}
				case <-time.After(2 * time.Second):
					t.Fatal("an application still waits")
				}
			}
			t.Logf("all have heard after %v", time.Since(began).Round(10*time.Microsecond))
		})
	}
}

// Whoever hears that a connection is gone makes a new one at once. If its first packet were lost while the stacks change, the
// kernel would send the next one only after a second.
func TestRealTunNewConnectionRightAfterTheChange(t *testing.T) {
	requireRealTun(t)
	a := openMiniApplications(t)
	var slowest time.Duration
	for round := range 10 {
		c, err := a.use(nil, 3*time.Second)
		if err != nil {
			t.Fatal(err)
		}
		took := make(chan time.Duration, 1)
		go func() {
			_ = c.SetReadDeadline(time.Now().Add(2 * time.Second))
			var timeout net.Error
			if _, err := c.Read(make([]byte, 1)); errors.As(err, &timeout) && timeout.Timeout() {
				t.Error("the application still waits")
			}
			c.Close()
			began := time.Now()
			next, err := a.use(nil, 5*time.Second)
			if err != nil {
				t.Error(err)
			} else {
				next.Close()
			}
			took <- time.Since(began)
		}()
		time.Sleep(10 * time.Millisecond)
		next := applicationsCellular
		next.NetID = 10 + round
		a.change(next)
		slowest = max(slowest, <-took)
	}
	t.Logf("the slowest of ten works after %v", slowest.Round(10*time.Microsecond))
	if slowest >= 900*time.Millisecond {
		t.Error("a first packet was lost")
	}
}

// Between two networks there may be none for some seconds. An application opens its connection then, and the kernel sends its
// first packet again after a second, and later ever more rarely. The connection has to work when the network is there, not at
// the next of these.
func TestRealTunConnectionOpenedWithoutANetwork(t *testing.T) {
	requireRealTun(t)
	a := openMiniApplications(t)
	a.change(applicationsLost)
	const count = 5
	began, took := time.Now(), make(chan time.Duration, count)
	for range count {
		go func() {
			c, err := a.use(nil, 20*time.Second)
			if err != nil {
				t.Error(err)
			} else {
				c.Close()
			}
			took <- time.Since(began)
		}()
	}
	// One that does not wait so long.
	if _, err := a.use(nil, 100*time.Millisecond); err == nil {
		t.Error("a connection without a network")
	}
	time.Sleep(1300 * time.Millisecond)
	if n := a.dials.Load(); n != 0 {
		t.Errorf("%d dials without a network", n)
	}
	back := time.Since(began)
	a.change(applicationsCellular)
	for range count {
		if later := <-took - back; later > 300*time.Millisecond {
			t.Errorf("a connection works %v after the network is back", later.Round(time.Millisecond))
		}
	}
	time.Sleep(100 * time.Millisecond)
	if n := a.dials.Load(); n != count {
		t.Errorf("%d dials for %d connections: the one that had been given up was dialed", n, count)
	}
	a.failed.mu.Lock()
	defer a.failed.mu.Unlock()
	if n := len(a.failed.openings); n != 0 {
		t.Errorf("%d are still held", n)
	}
}

// An application may hold hundreds of connections, or open them all together.
func TestRealTunManyConnections(t *testing.T) {
	requireRealTun(t)
	a := openMiniApplications(t)
	const count = 600
	errs := make([]error, count)
	open := make([]net.Conn, count)
	var all sync.WaitGroup
	for i := range count {
		all.Go(func() { open[i], errs[i] = a.use(nil, 10*time.Second) })
	}
	all.Wait()
	for i, c := range open {
		if c != nil {
			_, errs[i] = a.use(c, 5*time.Second) // all of them are open now
			c.Close()
		}
	}
	if failed := slices.DeleteFunc(errs, func(err error) bool { return err == nil }); len(failed) != 0 {
		t.Errorf("%d of %d do not work, the first one: %v", len(failed), count, failed[0])
	}
}

// Nobody takes what mini-box writes. The change of the network, and the end, have to go on nevertheless.
func TestMiniBlockedWriterHoldsNothingUpForLong(t *testing.T) {
	for name, end := range map[string]func(*lookupTun) error{
		"another network": func(c *lookupTun) error { _, _, err := c.ApplyNetworkUpdate(applicationsCellular); return err },
		"the VPN ends":    func(c *lookupTun) error { return c.Stop() },
	} {
		t.Run(name, func(t *testing.T) {
			c := openLookupTun(t)
			// One connection, whose application would have to hear of the end.
			answer := make([]byte, 100)
			_ = c.peer.SetDeadline(time.Now().Add(2 * time.Second))
			_, _ = c.peer.Write(miniClientSegment(100, 0, header.TCPFlagSyn))
			if n, err := c.peer.Read(answer); err != nil || n < 40 {
				t.Fatal("no answer to the first packet", n, err)
			}
			_, _ = c.peer.Write(miniClientSegment(101, header.TCP(answer[20:]).SequenceNumber()+1, header.TCPFlagAck))
			waitMini(t, "the connection", func() bool { return c.txPackets.Load() == 2 })
			time.Sleep(20 * time.Millisecond)
			// Answers fill the socket until a write waits.
			blocked := func() bool {
				before := c.rxPackets.Load()
				time.Sleep(50 * time.Millisecond)
				return c.rxPackets.Load() == before && before != 0
			}
			for port := 41000; port < 41000+4000; port++ {
				_ = c.peer.SetWriteDeadline(time.Now().Add(100 * time.Millisecond))
				if _, err := c.peer.Write(miniDNSPacket(uint16(port), routedQuery("n1.bilibili.com"))); err != nil {
					break
				}
			}
			waitMini(t, "a blocked writer", blocked)
			began := time.Now()
			if err := end(c); err != nil && !errors.Is(err, net.ErrClosed) {
				t.Error(err)
			}
			if took := time.Since(began); took > 5*time.Second { // else it never ends
				t.Errorf("it took %v", took)
			} else {
				t.Logf("it took %v", took.Round(time.Millisecond))
			}
		})
	}
}

// While someone browses, a collection for every other request costs more than the request. With the screen off memory
// counts, and nothing is to spare.
func TestRealTunCollectsSeldomWhileTheScreenIsOn(t *testing.T) {
	requireRealTun(t)
	if out, err := exec.Command("ip", "link", "set", "lo", "up").CombinedOutput(); err != nil {
		t.Fatalf("%v %s", err, out)
	}
	d := &duel{memoryCore: openMemoryCore(t, "mini-box", duelSites)}
	d.tell("start")
	d.use()
	state := func() (collections, percent int) {
		t.Helper()
		if _, err := fmt.Sscan(d.tell("collections"), &collections, &percent); err != nil {
			t.Fatal(err)
		}
		return collections, percent
	}
	for _, mode := range []string{PowerModeNormal, PowerModePowerSave} {
		d.tell("mode " + mode)
		before, _ := state()
		for range 100 {
			d.fetch(12 << 10)
		}
		after, _ := state()
		if t.Logf("%s: %d collections for 100 requests", mode, after-before); after-before > 12 {
			t.Errorf("%s: that is too often", mode)
		}
	}
	d.tell("mode " + PowerModeScreenOff + ":nofree")
	for range 10 {
		d.fetch(12 << 10)
	}
	if _, percent := state(); percent != 25 && percent != 30 { // 30: they lifted the sleep
		t.Errorf("locked: %d%%", percent)
	}
}
