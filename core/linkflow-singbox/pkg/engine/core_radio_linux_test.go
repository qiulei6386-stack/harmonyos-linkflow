//go:build singbox && linux

package engine

import (
	"cmp"
	"encoding/binary"
	"fmt"
	"net"
	"os"
	"slices"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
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
	if minutes == 0 {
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
			// Six applications wait for messages. Each has connected at another time.
			var waiting []*waiter
			for range 6 {
				w := &waiter{d: d, c: d.open()}
				go w.run()
				defer w.done.Store(true)
				w.message()
				waiting = append(waiting, w)
				d.fetch(12 << 10)
				time.Sleep(7 * time.Second)
			}
			d.tell("mode screen_off")
			time.Sleep(15 * time.Second) // what is left of the use before
			r := listenRadio(t, [4]byte{198, 18, 0, 1}, uint16(d.node))
			for _, w := range waiting {
				w.radio.Store(r)
			}
			began := time.Now()
			for minute := range minutes {
				time.Sleep(time.Until(began.Add(time.Duration(minute)*time.Minute + 20*time.Second)))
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
			time.Sleep(time.Until(began.Add(time.Duration(minutes) * time.Minute)))
			r.show(cmp.Or(os.Getenv("LINKFLOW_RADIO_NAME"), core), began)
			lost, late := int64(0), int64(0)
			for _, w := range waiting {
				w.message()
				lost, late = lost+w.lost.Load(), late+w.late.Load()
			}
			fmt.Printf("=%-10s connections of the waiting applications lost: %d, messages not answered in 5 seconds: %d\n", core, lost, late)
			if d.broken.Load() {
				t.Error("the traffic does not work")
			}
		})
	}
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
	fd, err := syscall.Socket(syscall.AF_PACKET, syscall.SOCK_DGRAM, all)
	if err != nil {
		t.Fatal(err)
	}
	_ = syscall.SetsockoptInt(fd, syscall.SOL_SOCKET, syscall.SO_RCVBUF, 8<<20)
	r := &radio{}
	go func() {
		b := make([]byte, 64<<10)
		for {
			n, from, err := syscall.Recvfrom(fd, b, 0)
			if err != nil {
				return
			}
			// Each packet passes twice, the second time as an incoming one. Both ends have the address: the port tells which it is.
			if a, ok := from.(*syscall.SockaddrLinklayer); !ok || a.Pkttype != syscall.PACKET_HOST || n < 40 || b[0]>>4 != 4 || [4]byte(b[16:20]) != node {
				continue
			}
			ports := b[int(b[0]&15)*4:]
			p := radioPacket{at: time.Now(), size: int(binary.BigEndian.Uint16(b[2:]))}
			p.up = binary.BigEndian.Uint16(ports[2:]) == port
			r.mu.Lock()
			r.packets = append(r.packets, p)
			r.mu.Unlock()
		}
	}()
	t.Cleanup(func() { syscall.Close(fd) })
	return r
}

func (r *radio) mark(what string) {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.marks = append(r.marks, radioPacket{at: time.Now(), what: what})
}

// show has a line for each time that the radio is on, and the sum.
func (r *radio) show(name string, began time.Time) {
	const tail = 10 * time.Second
	r.mu.Lock()
	defer r.mu.Unlock()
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
	fmt.Printf("=%-10s in %v the radio is switched on %d times, %d of them for nothing that anybody asked for, and is on for %.0f s; %d packets up, %d down, %.1f KB\n",
		name, time.Since(began).Round(time.Minute), len(periods), own, on.Seconds(), total.up, total.down, float64(total.size)/1000)
}

// waiter is an application that waits for messages, and connects again as soon as it learns that its connection is gone.
type waiter struct {
	d          *duel
	mu         sync.Mutex
	c          net.Conn
	got        atomic.Int64
	lost, late atomic.Int64
	done       atomic.Bool
	radio      atomic.Pointer[radio]
}

func (w *waiter) conn() net.Conn {
	w.mu.Lock()
	defer w.mu.Unlock()
	return w.c
}

func (w *waiter) run() {
	b := make([]byte, 4096)
	for !w.done.Load() {
		n, err := w.conn().Read(b)
		w.got.Add(int64(n))
		if err == nil || w.done.Load() {
			continue
		}
		w.lost.Add(1)
		if r := w.radio.Load(); r != nil {
			r.mark("an application connects again")
		}
		w.conn().Close()
		c, err := net.DialTimeout("tcp", echoTarget, 5*time.Second)
		if err != nil {
			time.Sleep(time.Second)
			continue
		}
		w.mu.Lock()
		w.c = c
		w.mu.Unlock()
		_, _ = c.Write(make([]byte, 200)) // who it is
	}
}

// message is 200 bytes there and back.
func (w *waiter) message() {
	before := w.got.Load()
	_, _ = w.conn().Write(make([]byte, 200))
	for began := time.Now(); w.got.Load() < before+200; time.Sleep(5 * time.Millisecond) {
		if time.Since(began) > 5*time.Second {
			w.late.Add(1)
			w.conn().Close()
			return
		}
	}
}
