//go:build singbox

package engine

import (
	"context"
	"errors"
	"fmt"
	"io"
	"net"
	"net/netip"
	"os"
	"runtime"
	"sync"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	"github.com/sagernet/gvisor/pkg/tcpip/header"

	minibox "linkflow.local/mini-box"
)

// lookupTun is mini-box between an application's packets and a resolver that can be silent, or out of reach.
type lookupTun struct {
	*miniInstance
	peer           *os.File
	asked, dropped atomic.Int32
	silent, broken atomic.Bool
}

func openLookupTun(t *testing.T) *lookupTun {
	t.Helper()
	miniTestProtector(t, func(int) int32 { return 0 })
	pair, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { syscall.Close(pair[0]) })
	if err = syscall.SetNonblock(pair[1], true); err != nil {
		t.Fatal(err)
	}
	c := &lookupTun{peer: os.NewFile(uintptr(pair[1]), "synthetic-tun")}
	t.Cleanup(func() { c.peer.Close() })
	// Darwin's default 4 KiB datagram queue can fill before the test reader
	// runs. Size only the synthetic receiver for a burst of 64 replies.
	if runtime.GOOS == "darwin" {
		raw, err := c.peer.SyscallConn()
		if err != nil {
			t.Fatal(err)
		}
		var setErr error
		if err := raw.Control(func(fd uintptr) {
			setErr = syscall.SetsockoptInt(int(fd), syscall.SOL_SOCKET, syscall.SO_RCVBUF, 256<<10)
		}); err != nil {
			t.Fatal(err)
		}
		if setErr != nil {
			t.Fatal(setErr)
		}
	}
	direct := func(context.Context, string, string) (net.Conn, error) {
		c.asked.Add(1)
		if c.broken.Load() {
			return nil, errors.New("network is unreachable")
		}
		client, server := net.Pipe()
		if c.silent.Load() {
			go func() { _, _ = io.Copy(io.Discard, server); c.dropped.Add(1) }()
		} else {
			go serveRoutedUDPDNS(server, netip.MustParseAddr("114.114.114.115"))
		}
		return client, nil
	}
	proxy := func(_ context.Context, _, address string) (net.Conn, error) {
		if address == "192.0.2.20:8443" { // where miniClientSegment goes: a site that never says anything
			client, _ := net.Pipe()
			return client, nil
		}
		t.Error("a listed domestic name went to the node")
		return nil, minibox.ErrOutbound
	}
	inst, err := startMiniInstance(StartParams{TunFd: pair[0]}, routedMiniSpec(t, testPlan()), minibox.Outbounds{Proxy: proxy, Direct: direct}, nil)
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { inst.Stop() })
	c.miniInstance = inst.(*miniInstance)
	return c
}

func (c *lookupTun) ask(t *testing.T, port int) {
	t.Helper()
	if _, err := c.peer.Write(miniDNSPacket(uint16(port), routedQuery(fmt.Sprintf("n%d.bilibili.com", port)))); err != nil {
		t.Fatal(err)
	}
}

// answered is the ports that get an answer until none has come for a while.
func (c *lookupTun) answered(t *testing.T, while time.Duration) map[int]bool {
	t.Helper()
	ports, packet := map[int]bool{}, make([]byte, 2048)
	for {
		_ = c.peer.SetReadDeadline(time.Now().Add(while))
		n, err := c.peer.Read(packet)
		if err != nil {
			return ports
		}
		if n < 40 || packet[9] != 17 || int(packet[20])<<8|int(packet[21]) != 53 {
			t.Fatalf("no answer to a lookup: %x", packet[:n])
		}
		ports[int(packet[22])<<8|int(packet[23])] = true
	}
}

func (c *lookupTun) network(t *testing.T, u NetworkUpdate) {
	t.Helper()
	if _, _, err := c.ApplyNetworkUpdate(u); err != nil {
		t.Fatal(err)
	}
}

// What an application asked shortly before the network changed, or while there was none, is answered on the next network. It
// does not have to ask again.
func TestMiniLookupsOutliveTheNetwork(t *testing.T) {
	cellular := NetworkUpdate{Bearer: "CELLULAR", IfaceName: "r0", NetID: 9, Available: true}
	for _, tc := range []struct {
		name string
		run  func(t *testing.T, c *lookupTun)
	}{
		{"under way, and the next network is there", func(t *testing.T, c *lookupTun) {
			c.silent.Store(true)
			c.ask(t, 41001)
			waitMini(t, "the lookup", func() bool { return c.asked.Load() == 1 })
			c.silent.Store(false)
			c.network(t, cellular)
		}},
		{"under way, and the next network takes a while", func(t *testing.T, c *lookupTun) {
			c.silent.Store(true)
			c.ask(t, 41001)
			waitMini(t, "the lookup", func() bool { return c.asked.Load() == 1 })
			c.network(t, NetworkUpdate{Bearer: "LOST"})
			c.silent.Store(false)
			c.network(t, cellular)
		}},
		{"asked without a network", func(t *testing.T, c *lookupTun) {
			c.network(t, NetworkUpdate{Bearer: "LOST"})
			c.ask(t, 41001)
			waitMini(t, "the packet", func() bool { return c.txDrops.Load() == 1 })
			if n := c.asked.Load(); n != 0 {
				t.Errorf("%d questions without a network", n)
			}
			c.network(t, cellular)
		}},
		{"failed before anybody said that the network is gone", func(t *testing.T, c *lookupTun) {
			c.broken.Store(true)
			c.ask(t, 41001)
			waitMini(t, "the failure", func() bool { c.failed.mu.Lock(); defer c.failed.mu.Unlock(); return len(c.failed.held) == 1 })
			c.broken.Store(false)
			c.network(t, cellular)
		}},
		{"failed, and the network gets another resolver", func(t *testing.T, c *lookupTun) {
			c.broken.Store(true)
			c.ask(t, 41001)
			waitMini(t, "the failure", func() bool { c.failed.mu.Lock(); defer c.failed.mu.Unlock(); return len(c.failed.held) == 1 })
			c.broken.Store(false)
			c.network(t, NetworkUpdate{SoftResetOnly: true, Available: true})
		}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			c := openLookupTun(t)
			tc.run(t, c)
			if got := c.answered(t, time.Second); len(got) != 1 || !got[41001] {
				t.Errorf("answers for %v", got)
			}
			if n := len(c.failed.take()); n != 0 {
				t.Errorf("%d lookups are still held", n)
			}
		})
	}
}

// A phone may be without a network for hours, and its applications go on asking.
func TestMiniHoldsFewLookups(t *testing.T) {
	c := openLookupTun(t)
	c.network(t, NetworkUpdate{Bearer: "LOST"})
	const more = 20
	for i := range maxHeldLookups + more {
		c.ask(t, 41000+i)
		waitMini(t, "the packet", func() bool { return c.txDrops.Load() == uint64(i+1) })
	}
	c.network(t, NetworkUpdate{Bearer: "CELLULAR", IfaceName: "r0", NetID: 9, Available: true})
	got := c.answered(t, time.Second)
	if len(got) != maxHeldLookups || got[41000+more-1] || !got[41000+more] {
		t.Errorf("%d answers, want those to the last %d (asked=%d, rxDrops=%d): %v", len(got), maxHeldLookups, c.asked.Load(), c.rxDrops.Load(), got)
	}
}

// The same goes for the connections that applications open without a network. The kernel repeats the first packet of each.
func TestMiniHoldsFewOpenings(t *testing.T) {
	c := openLookupTun(t)
	c.network(t, NetworkUpdate{Bearer: "LOST"})
	const more, each = 20, 3
	for i := range maxHeldLookups + more {
		for k := range each {
			if _, err := c.peer.Write(miniSegment(uint16(43000+i), 100, 0, header.TCPFlagSyn)); err != nil {
				t.Fatal(err)
			}
			waitMini(t, "the packet", func() bool { return c.txDrops.Load() == uint64(i*each+k+1) })
		}
	}
	c.network(t, NetworkUpdate{Bearer: "CELLULAR", IfaceName: "r0", NetID: 9, Available: true})
	taken := map[uint16]int{}
	for b := make([]byte, 2048); ; {
		_ = c.peer.SetReadDeadline(time.Now().Add(300 * time.Millisecond)) // before the stack repeats its answer
		n, err := c.peer.Read(b)
		if err != nil {
			break
		}
		if h := header.TCP(b[20:n]); h.Flags().Contains(header.TCPFlagSyn | header.TCPFlagAck) {
			taken[h.DestinationPort()]++
		}
	}
	if len(taken) != maxHeldLookups || taken[43000+more-1] != 0 || taken[43000+more] != 1 {
		t.Errorf("%d connections are open, want the last %d: %v", len(taken), maxHeldLookups, taken)
	}
}

// On one network a lookup is repeated once, however often that network's resolvers change.
func TestMiniAsksTwiceAtMostOnOneNetwork(t *testing.T) {
	c := openLookupTun(t)
	c.silent.Store(true)
	c.ask(t, 41001)
	for i := range int32(4) {
		waitMini(t, "a question", func() bool { return c.asked.Load() >= min(i+1, 2) })
		c.network(t, NetworkUpdate{SoftResetOnly: true, Available: true})
		waitMini(t, "its end", func() bool { return c.dropped.Load() >= min(i+1, 2) })
		time.Sleep(20 * time.Millisecond) // for the stack to hear of it
	}
	if n := c.asked.Load(); n != 2 {
		t.Errorf("%d questions", n)
	}
}

// The end of the core is no change of the network.
func TestMiniAsksNothingAtTheEnd(t *testing.T) {
	c := openLookupTun(t)
	c.silent.Store(true)
	c.ask(t, 41001)
	waitMini(t, "the lookup", func() bool { return c.asked.Load() == 1 })
	c.silent.Store(false)
	if err := c.Stop(); err != nil {
		t.Fatal(err)
	}
	if got := c.answered(t, 100*time.Millisecond); len(got) != 0 || c.asked.Load() != 1 {
		t.Errorf("answers for %v, %d questions", got, c.asked.Load())
	}
}

// A packet can be on its way to a stack that ends in this moment. It belongs to the next one, and if there is none, its
// question is asked when there is. It is no fault of the TUN, and must not end the VPN.
func TestMiniPacketForAStackThatHasEnded(t *testing.T) {
	question := func(port int) []byte { // each for another name, which no earlier answer is good for
		return miniDNSPacket(uint16(port), routedQuery(fmt.Sprintf("n%d.bilibili.com", port)))
	}
	wifi := NetworkUpdate{Bearer: "WIFI", IfaceName: "w0", NetID: 3, Available: true}
	c := openLookupTun(t)
	change := func(u NetworkUpdate) {
		t.Helper()
		if _, _, err := c.ApplyNetworkUpdate(u); err != nil {
			t.Fatal(err)
		}
	}
	answered := func(port int, when string) {
		t.Helper()
		_ = c.peer.SetReadDeadline(time.Now().Add(5 * time.Second))
		for b := make([]byte, 2048); ; {
			n, err := c.peer.Read(b)
			if err != nil {
				t.Fatalf("no answer to the question that %s: %v", when, err)
			}
			if n > 28 && header.UDP(b[20:n]).DestinationPort() == uint16(port) {
				return
			}
		}
	}
	change(wifi)

	ended := c.stack.Load()
	change(NetworkUpdate{Bearer: "WIFI", IfaceName: "w0", NetID: 3})
	if err := c.inject(ended, question(41001), 1); err != nil {
		t.Errorf("the network is away, and the packet is taken for a fault: %v", err)
	}
	if n := c.asked.Load(); n != 0 {
		t.Errorf("%d lookups without a network", n)
	}
	change(wifi)
	answered(41001, "was asked while the network was away")

	ended = c.stack.Load()
	change(NetworkUpdate{Bearer: "CELLULAR", IfaceName: "r0", NetID: 9, Available: true})
	if err := c.inject(ended, question(41002), 1); err != nil {
		t.Errorf("another network is there, and the packet is taken for a fault: %v", err)
	}
	answered(41002, "was asked during the change")

	c.keep(question(41003), nil) // there was no stack when it came, and the next one is there before it is held
	answered(41003, "was held too late")
	if !c.alive.Load() {
		t.Error("the VPN has ended")
	}

	// A stack that is gone although no other has taken its place would swallow every packet. The VPN must not look alive then.
	_ = c.stack.Load().Stack.Close()
	c.ask(t, 41004)
	waitMini(t, "the end of the VPN", func() bool { return !c.alive.Load() })
}

// The network goes and comes back while the applications keep sending.
func TestMiniPacketsWhileTheNetworkComesAndGoes(t *testing.T) {
	c := openLookupTun(t)
	online := NetworkUpdate{Bearer: "WIFI", IfaceName: "w0", NetID: 3, Available: true}
	offline := NetworkUpdate{Bearer: "WIFI", IfaceName: "w0", NetID: 3}
	done := make(chan struct{})
	var senders sync.WaitGroup
	for i := range 2 {
		senders.Go(func() {
			packet := miniDNSPacket(uint16(42000+i), routedQuery("n1.bilibili.com"))
			for {
				select {
				case <-done:
					return
				default:
					_ = c.peer.SetWriteDeadline(time.Now().Add(100 * time.Millisecond))
					_, _ = c.peer.Write(packet)
				}
			}
		})
	}
	senders.Go(func() { // nobody may wait for the applications
		for b := make([]byte, 2048); ; {
			_ = c.peer.SetReadDeadline(time.Now().Add(100 * time.Millisecond))
			if _, err := c.peer.Read(b); err != nil {
				select {
				case <-done:
					return
				default:
				}
			}
		}
	})
	defer senders.Wait()
	defer close(done)
	for i := range 150 {
		for _, u := range []NetworkUpdate{offline, online} {
			if _, _, err := c.ApplyNetworkUpdate(u); err != nil || !c.alive.Load() {
				t.Fatalf("change %d ended the VPN: %v", i, err)
			}
			time.Sleep(200 * time.Microsecond)
		}
	}
}

// The pace of the collector is one for the whole process, so a session that ends gives it back.
func TestMiniPaceEndsWithTheSession(t *testing.T) {
	restorePowerAfter(t)
	const mode = 10 // percent, as in TestPaceFollowsTheHeap
	c := openLookupTun(t)
	c.setPace(mode, true)
	if percent, live, _ := goPlan(); percent <= mode {
		t.Fatalf("%d%% with %d KB live", percent, live>>10)
	}
	if err := c.Stop(); err != nil && !errors.Is(err, net.ErrClosed) {
		t.Fatal(err)
	}
	for range 3 {
		if percent, _, _ := goPlan(); percent != mode {
			t.Fatalf("%d%% after the end, want %d", percent, mode)
		}
		runtime.GC()
		time.Sleep(2 * time.Millisecond)
	}
}
