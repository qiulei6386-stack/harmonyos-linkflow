//go:build singbox && linux

package engine

import (
	"cmp"
	"context"
	"encoding/binary"
	"fmt"
	"net"
	"os"
	"slices"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"
)

// What goes between a locked phone and its node, for each core. After every packet the radio stays on for some ten
// seconds, whatever its size: what counts is how often it has to be switched on. It measures, and asserts nothing but that
// the traffic works:
//
//	LINKFLOW_RADIO=30 unshare -Urn ./engine.test -test.run LockedRadio -test.v -test.timeout 80m
//
// LINKFLOW_RADIO is the number of minutes for each core, LINKFLOW_RADIO_CORE the only one, which may be one of another
// project (core_rivals_linux_test.go). LINKFLOW_RADIO_NODE=hysteria2 is for that kind of node. The computer stays awake, as a
// phone does whose processor something else keeps busy. On one that is suspended the timers of the cores stand still, and
// what they would send waits until it wakes up for another reason.
func TestLockedRadio(t *testing.T) {
	minutes, _ := strconv.Atoi(os.Getenv("LINKFLOW_RADIO"))
	// QUICK keeps the five second failure threshold, but compresses the
	// preparation and samples one push only. Do not use it to estimate power.
	quick := os.Getenv("LINKFLOW_RADIO_QUICK") == "1"
	window, gap, settle := time.Duration(minutes)*time.Minute, 7*time.Second, 15*time.Second
	if quick {
		minutes, window, gap, settle = 1, 22*time.Second, 500*time.Millisecond, 2*time.Second
	}
	if minutes <= 0 {
		t.Skip("a measurement: set LINKFLOW_RADIO=30")
	}
	cores := []string{"sing-box", "mini-box"}
	if only := os.Getenv("LINKFLOW_RADIO_CORE"); only != "" {
		cores = []string{only}
	}
	for _, core := range cores {
		t.Run(core, func(t *testing.T) {
			d := &duel{memoryCore: openMemoryCore(t, core, duelSites)}
			d.tell("start")
			start := time.Now()
			var phase radioPhase
			phase.set("warmup")
			stage := func(action string, slot int) {
				fmt.Printf("radio-event phase=%s at_ms=%d slot=%d action=%s\n", phase.get(), time.Since(start).Milliseconds(), slot, action)
			}
			// Six applications wait for messages. Each has connected at another time.
			var waiting []*radioWaiter
			defer func() {
				for _, w := range waiting {
					w.stop()
				}
			}()
			for i := range 6 {
				stage("open", i)
				conn := d.open()
				stage("opened", i)
				w := newRadioWaiter(conn, i, start, &phase, radioDial)
				waiting = append(waiting, w)
				w.message()
				stage("fetch", i)
				d.fetch(12 << 10)
				stage("fetched", i)
				time.Sleep(gap)
			}
			phase.set("settle")
			stage("screen_off", -1)
			d.tell("mode screen_off")
			time.Sleep(settle)
			phase.set("window")
			stage("begin", -1)
			r := listenRadio(t, [4]byte{198, 18, 0, 1}, uint16(d.node))
			for _, w := range waiting {
				w.marker.Store(r.mark)
			}
			began := time.Now()
			for minute := range minutes {
				due := began.Add(time.Duration(minute)*time.Minute + 20*time.Second)
				time.Sleep(time.Until(due))
				fmt.Printf("radio-event phase=window at_ms=%d action=wake lag_ms=%d\n", time.Since(start).Milliseconds(), time.Since(due).Milliseconds())
				if quick {
					r.mark("a message")
					waiting[3].message()
					break
				}
				switch minute % 11 {
				case 3, 8:
					r.mark("a message")
					waiting[minute%len(waiting)].message()
				case 5:
					r.mark("a request")
					if _, err := d.lookup(fmt.Sprintf("push%d.example.com", minute)); err != nil {
						t.Error(err)
					}
					d.fetch(2 << 10)
				}
			}
			time.Sleep(time.Until(began.Add(window)))
			elapsed := r.show(cmp.Or(os.Getenv("LINKFLOW_RADIO_NAME"), core), began)
			// Ignore submillisecond timer rounding. Report the measured overrun separately.
			overrun := elapsed.Milliseconds() - window.Milliseconds()
			phase.set("postcheck")
			for _, w := range waiting {
				w.message()
			}
			var counts radioStats
			for _, w := range waiting {
				w.stop()
				counts.add(w.stats)
			}
			fmt.Printf("=%-10s connections of the waiting applications lost: %d, messages not answered in 5 seconds: %d\n", core, counts.read+counts.write, counts.late)
			fmt.Printf("radio-summary quick=%t window_s=%d sent=%d echoed=%d read_loss=%d write_loss=%d timeout_close=%d mismatches=%d offline=%d redials=%d redial_errors=%d attempted=%d unanswered=%d elapsed_ms=%d overrun_ms=%d over_window=%t\n",
				quick, int(window.Seconds()), counts.sent, counts.echoed, counts.read, counts.write, counts.late, counts.mismatch, counts.offline, counts.redials, counts.dialErrors, counts.attempted, counts.attempted-counts.echoed, elapsed.Milliseconds(), overrun, overrun > 0)
			if counts.attempted != counts.echoed || counts.read+counts.write+counts.late+counts.mismatch+counts.offline+counts.dialErrors != 0 {
				t.Error("waiting connection or echo failed, see radio-event")
			}
			if d.broken.Load() {
				t.Error("the traffic does not work")
			}
		})
	}
}

func radioDial(ctx context.Context) (net.Conn, error) {
	return (&net.Dialer{Timeout: radioTimeout}).DialContext(ctx, "tcp", echoTarget)
}

// radio is what has passed between the phone and its node, and for what.
type radio struct {
	mu      sync.Mutex
	packets []radioPacket
	marks   []radioPacket
}

type radioPacket struct {
	at   time.Time
	up   bool
	size int
	what string
}

func listenRadio(t *testing.T, node [4]byte, port uint16) *radio {
	const all = 0x0300 // ETH_P_ALL in the order of the network
	fd, err := syscall.Socket(syscall.AF_PACKET, syscall.SOCK_DGRAM|syscall.SOCK_NONBLOCK|syscall.SOCK_CLOEXEC, all)
	if err != nil {
		t.Fatal(err)
	}
	_ = syscall.SetsockoptInt(fd, syscall.SOL_SOCKET, syscall.SO_RCVBUF, 8<<20)
	// Use runtime netpoll instead of blocking Recvfrom on a raw integer
	// descriptor. Closing the file interrupts Read and joins the reader;
	// no background ticker or extra traffic is needed to wake it.
	f := os.NewFile(uintptr(fd), "radio")
	raw, err := f.SyscallConn()
	if err != nil {
		f.Close()
		t.Fatal(err)
	}
	done := make(chan struct{})
	stopping := make(chan struct{})
	t.Cleanup(func() {
		close(stopping)
		if err := f.Close(); err != nil {
			t.Errorf("radio close: %v", err)
		}
		<-done
	})
	r := &radio{}
	go func() {
		defer close(done)
		b := make([]byte, 64<<10)
		for {
			var n int
			var from syscall.Sockaddr
			var recvErr error
			pollErr := raw.Read(func(socket uintptr) bool {
				for {
					n, from, recvErr = syscall.Recvfrom(int(socket), b, 0)
					if recvErr != syscall.EINTR {
						return recvErr != syscall.EAGAIN
					}
				}
			})
			if pollErr != nil {
				// RawConn.Read can return the poller's internal closing error.
				select {
				case <-stopping:
				default:
					t.Errorf("radio read: %v", pollErr)
				}
				return
			}
			if recvErr != nil {
				t.Errorf("radio receive: %v", recvErr)
				return
			}
			// Each packet passes twice, the second time as an incoming one. Both ends have the address: the port tells which it is.
			if a, ok := from.(*syscall.SockaddrLinklayer); !ok || a.Pkttype != syscall.PACKET_HOST || n < 40 || b[0]>>4 != 4 || [4]byte(b[16:20]) != node {
				continue
			}
			header := int(b[0]&15) * 4
			if header < 20 || n < header+4 {
				continue
			}
			ports := b[header:n]
			p := radioPacket{at: time.Now(), size: int(binary.BigEndian.Uint16(b[2:]))}
			p.up = binary.BigEndian.Uint16(ports[2:]) == port
			r.mu.Lock()
			r.packets = append(r.packets, p)
			r.mu.Unlock()
		}
	}()
	return r
}

func (r *radio) mark(what string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.marks = append(r.marks, radioPacket{at: time.Now(), what: what})
}

// show has a line for each time that the radio is on, and the sum.
func (r *radio) show(name string, began time.Time) time.Duration {
	const tail = 10 * time.Second
	r.mu.Lock()
	defer r.mu.Unlock()
	elapsed := time.Since(began)
	type period struct {
		from, to       time.Time
		up, down, size int
		what           string
	}
	var periods []period
	total := period{}
	for _, p := range r.packets {
		if len(periods) == 0 || p.at.Sub(periods[len(periods)-1].to) > tail {
			what := "nothing that anybody asked for"
			if i := slices.IndexFunc(r.marks, func(m radioPacket) bool { return m.at.Sub(p.at).Abs() < time.Second }); i >= 0 {
				what = r.marks[i].what
			}
			periods = append(periods, period{from: p.at, what: what})
		}
		last := &periods[len(periods)-1]
		last.to = p.at
		for _, sum := range []*period{last, &total} {
			if p.up {
				sum.up++
			} else {
				sum.down++
			}
			sum.size += p.size
		}
	}
	on, own := time.Duration(0), 0
	for _, p := range periods {
		on += p.to.Sub(p.from) + tail
		if strings.HasPrefix(p.what, "nothing") {
			own++
		}
		fmt.Printf("=%-10s %7.1f s  %5.1f s long %4d up %4d down %7d bytes  %s\n", name, p.from.Sub(began).Seconds(), p.to.Sub(p.from).Seconds(), p.up, p.down, p.size, p.what)
	}
	precision := time.Minute
	if elapsed < 30*time.Second {
		precision = time.Second
	}
	fmt.Printf("=%-10s in %v the radio is switched on %d times, %d of them for nothing that anybody asked for, and is on for %.0f s; %d packets up, %d down, %.1f KB\n",
		name, elapsed.Round(precision), len(periods), own, on.Seconds(), total.up, total.down, float64(total.size)/1000)
	return elapsed
}
