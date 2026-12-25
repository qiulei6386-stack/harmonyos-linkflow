//go:build singbox && linux

package engine

import (
	"encoding/binary"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"slices"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	mdns "github.com/miekg/dns"
)

// The same work for each core, alone in a process of its own on a real TUN, with the applications and the node in this one.
// It measures, and asserts nothing but that the traffic works:
//
//	LINKFLOW_DUEL=3 unshare -Urn ./engine.test -test.run CoreDuel -test.v -test.timeout 30m
//
// LINKFLOW_DUEL is the number of rounds. The cores take turns, and the table has the median of each. LINKFLOW_DUEL_ONLY is
// a part of the name of the only scenarios to run, LINKFLOW_DUEL_PROFILE a directory for what go tool pprof reads.
// LINKFLOW_DUEL_CORES are the cores, with commas between them; those of other projects are in core_rivals_linux_test.go.
// With LINKFLOW_NODE_TICKETS the node lets a client go on with an earlier session, as those that sing-box serves do.
// Linux on loopback: only the difference between them says something.
func TestCoreDuel(t *testing.T) {
	rounds, _ := strconv.Atoi(os.Getenv("LINKFLOW_DUEL"))
	if rounds == 0 {
		t.Skip("a measurement: set LINKFLOW_DUEL=3")
	}
	if _, _, e := syscall.Syscall6(syscall.SYS_PRCTL, 41 /* PR_SET_THP_DISABLE */, 1, 0, 0, 0, 0); e != 0 {
		t.Log("huge pages stay on:", e)
	}
	only := os.Getenv("LINKFLOW_DUEL_ONLY")
	cores := []string{"sing-box", "mini-box"}
	if other := os.Getenv("LINKFLOW_DUEL_CORES"); other != "" {
		cores = strings.Split(other, ",")
	}
	for _, s := range duelScenarios {
		if !strings.Contains(s.name, only) {
			continue
		}
		var order []string // of the measures
		got := map[string]map[string][]float64{}
		for round := range rounds {
			for i := range cores {
				core := cores[(i+round)%len(cores)]
				if rivals[core].program != "" && notForRivals[s.name] {
					continue
				}
				t.Run(fmt.Sprintf("%s/%s", s.name, core), func(t *testing.T) {
					d := &duel{memoryCore: openMemoryCore(t, core, duelSites)}
					d.tell("start")
					profile := os.Getenv("LINKFLOW_DUEL_PROFILE")
					if profile != "" {
						d.profile = fmt.Sprintf("%s/%s-%s", profile, strings.NewReplacer(" ", "-", "/", "-").Replace(s.name), core)
						d.tell("profile " + d.profile + ".cpu")
					}
					s.run(d)
					if profile != "" {
						d.tell("profile")
					}
					if d.broken.Load() {
						t.Error("the traffic does not work")
					}
					for _, m := range d.measures {
						if got[m.name] == nil {
							got[m.name] = map[string][]float64{}
							order = append(order, m.name)
						}
						got[m.name][core] = append(got[m.name][core], m.value)
					}
				})
			}
		}
		for _, name := range order {
			line := fmt.Sprintf("%-22s %-44s", s.name, name)
			for _, core := range cores {
				v := got[name][core]
				slices.Sort(v)
				if len(v) == 0 {
					line += fmt.Sprintf(" %s -", core)
					continue
				}
				line += fmt.Sprintf(" %s %9.2f (%.2f to %.2f)", core, v[len(v)/2], v[0], v[len(v)-1])
			}
			fmt.Println("=" + line)
		}
	}
}

type measure struct {
	name  string
	value float64
}

type duel struct {
	*memoryCore
	measures []measure
	profile  string
}

func (d *duel) note(name string, value float64) {
	d.measures = append(d.measures, measure{name, value})
}

func (d *duel) cpu() time.Duration {
	us, _ := strconv.ParseInt(d.tell("cpu"), 10, 64)
	return time.Duration(us) * time.Microsecond
}

// threads is how long the threads of the core have run so far, in nanoseconds, and how often one was woken. To ask for it
// does not wake the core.
func (d *duel) threads() (ran, woken int64) {
	names, _ := filepath.Glob(d.proc + "task/*")
	for _, name := range names {
		times, _ := os.ReadFile(name + "/schedstat")
		n, _, _ := strings.Cut(string(times), " ")
		v, _ := strconv.ParseInt(n, 10, 64)
		ran += v
		status, _ := os.ReadFile(name + "/status")
		if _, rest, ok := strings.Cut(string(status), "\nvoluntary_ctxt_switches:"); ok {
			n, _, _ := strings.Cut(rest, "\n")
			v, _ := strconv.ParseInt(strings.TrimSpace(n), 10, 64)
			woken += v
		}
	}
	return ran, woken
}

// ownCPU is what this process has used, which is the application and the node at once.
func ownCPU() time.Duration {
	var used syscall.Rusage
	_ = syscall.Getrusage(syscall.RUSAGE_SELF, &used)
	return time.Duration(used.Utime.Nano() + used.Stime.Nano())
}

// memory notes what the process holds: anonymous memory, and what Go has from the system.
func (d *duel) memory(when string) {
	time.Sleep(300 * time.Millisecond)
	d.note(when+": anonymous MiB", d.field("RssAnon"))
	if rivals[d.name].program == "" {
		var has float64
		_, _ = fmt.Sscanf(d.tell("go"), "Go %f", &has)
		d.note(when+": Go's MiB", has)
	}
	if d.profile != "" {
		d.tell("collect")
		d.tell("heap " + d.profile + "-" + strings.ReplaceAll(when, " ", "-") + ".heap")
	}
}

func middle(times []time.Duration, part float64) float64 {
	slices.Sort(times)
	return float64(times[min(len(times)-1, int(float64(len(times))*part))]) / float64(time.Millisecond)
}

const (
	duelSends  = "203.0.113.20:80" // sends as many bytes as it is asked for
	duelTakes  = "203.0.113.21:80" // takes the number of bytes that it is told, then says how much it was
	duelStalls = "203.0.113.22:80" // takes the connection and nothing else
	duelGreets = "203.0.113.23:25" // speaks first
	duelPaces  = "203.0.113.24:80" // sends for four seconds, as fast as a good mobile network
)

var duelSites = map[string]func(net.Conn){
	duelSends: func(c net.Conn) {
		var ask [duelHead]byte
		if _, err := io.ReadFull(c, ask[:]); err != nil {
			return
		}
		b := make([]byte, 64<<10)
		for left := int(binary.BigEndian.Uint64(ask[duelHead-8:])); left > 0; {
			n, err := c.Write(b[:min(left, len(b))])
			if err != nil {
				return
			}
			left -= n
		}
	},
	duelTakes: func(c net.Conn) {
		var head [duelHead]byte
		if _, err := io.ReadFull(c, head[:]); err != nil {
			return
		}
		n, _ := io.CopyN(io.Discard, c, int64(binary.BigEndian.Uint64(head[duelHead-8:])))
		_ = binary.Write(c, binary.BigEndian, n)
	},
	duelStalls: func(net.Conn) { time.Sleep(time.Minute) },
	duelPaces: func(c net.Conn) {
		const each, rate = 16 << 10, 40e6 / 8
		b := make([]byte, each)
		began, sent := time.Now(), 0
		for time.Since(began) < 4*time.Second {
			if _, err := c.Write(b); err != nil {
				return
			}
			sent += each
			time.Sleep(time.Until(began.Add(time.Duration(float64(sent) / rate * float64(time.Second)))))
		}
	},
	duelGreets: func(c net.Conn) {
		_, _ = c.Write([]byte("220 ready"))
		_, _ = io.Copy(io.Discard, struct{ io.Reader }{c})
	},
}

// A request looks like one of HTTP: a core reads the name in it.
const (
	duelHello = "GET / HTTP/1.1\r\nHost: www.example.com\r\n\r\n"
	duelHead  = len(duelHello) + 8
)

func (d *duel) dial(address string) net.Conn {
	d.Helper()
	c, err := net.DialTimeout("tcp", address, 5*time.Second)
	if err != nil {
		d.Fatal(d.name, err)
	}
	return c
}

func (d *duel) ask(size int) net.Conn {
	d.Helper()
	c := d.dial(duelSends)
	if _, err := c.Write(binary.BigEndian.AppendUint64([]byte(duelHello), uint64(size))); err != nil {
		d.Fatal(d.name, err)
	}
	return c
}

// fetch is a request and its answer until the last byte. How long a core takes to say that there is no more is another matter:
// the length is in the answer's head.
func (d *duel) fetch(size int) time.Duration {
	d.Helper()
	began := time.Now()
	c := d.ask(size)
	defer c.Close()
	_ = c.SetDeadline(time.Now().Add(time.Minute))
	if n, err := io.CopyN(io.Discard, c, int64(size)); err != nil {
		d.broken.Store(true)
		d.Errorf("%s: %d of %d bytes: %v", d.name, n, size, err)
	}
	return time.Since(began)
}

func (d *duel) lookup(name string) (time.Duration, error) {
	client := &mdns.Client{Timeout: 5 * time.Second}
	began := time.Now()
	reply, _, err := client.Exchange(new(mdns.Msg).SetQuestion(mdns.Fqdn(name), mdns.TypeA), "198.51.100.53:53")
	if err == nil && len(reply.Answer) != 1 {
		err = fmt.Errorf("%d answers", len(reply.Answer))
	}
	return time.Since(began), err
}

// use has the core work for a while, so that everything it needs is there.
func (d *duel) use() {
	for range 20 {
		d.fetch(12 << 10)
	}
	d.fetch(4 << 20)
	_, _ = d.lookup("warm.example.com")
}

var duelScenarios = []struct {
	name string
	run  func(d *duel)
}{
	{"start", func(d *duel) {
		d.memory("just started")
		first := d.fetch(12 << 10)
		d.note("first request, ms", float64(first)/1e6)
		took, err := d.lookup("first.example.com")
		if err != nil {
			d.Error(err)
		}
		d.note("first lookup, ms", float64(took)/1e6)
		began := time.Now()
		d.tell("stop")
		d.note("stop, ms", float64(time.Since(began))/1e6)
		began = time.Now()
		d.tell("start")
		d.note("start again, ms", float64(time.Since(began))/1e6)
	}},
	{"requests in a row", func(d *duel) {
		d.use()
		before := d.cpu()
		_, woken := d.threads()
		var times []time.Duration
		for range 400 {
			times = append(times, d.fetch(12<<10))
		}
		used := d.cpu() - before
		_, now := d.threads()
		d.note("each, ms", middle(times, 0.5))
		d.note("the slowest of twenty, ms", middle(times, 0.95))
		d.note("CPU ms for each", float64(used)/1e6/400)
		d.note("threads woken for each", float64(now-woken)/400)
		d.memory("after 400 of them")
	}},
	{"messages", func(d *duel) {
		d.use()
		c := d.open()
		defer c.Close()
		b := make([]byte, 200)
		_ = c.SetDeadline(time.Now().Add(time.Minute))
		var times []time.Duration
		before, woken := d.threads()
		for range 600 { // on one connection, each answered before the next
			began := time.Now()
			if _, err := c.Write(b); err != nil {
				d.Fatal(err)
			}
			if _, err := io.ReadFull(c, b); err != nil {
				d.Fatal(err)
			}
			times = append(times, time.Since(began))
			time.Sleep(time.Millisecond)
		}
		d.note("there and back, ms", middle(times, 0.5))
		used, n := d.threads()
		d.note("CPU ms for each", float64(used-before)/1e6/600)
		d.note("threads woken for each", float64(n-woken)/600)
	}},
	{"locked", func(d *duel) {
		d.use()
		for range 50 {
			c := d.open()
			defer c.Close()
			d.echo(c, 2000)
		}
		d.tell("mode screen_off")
		time.Sleep(20 * time.Second) // what follows the last traffic once is over
		if d.profile != "" {
			d.tell("profile") // the profiler itself wakes the core 100 times a second
			d.tell("trace " + d.profile + ".trace")
			defer d.tell("trace")
		}
		time.Sleep(300 * time.Millisecond) // until the thread that took the last command sleeps too
		ran, woken := d.threads()
		time.Sleep(8 * time.Second)
		ranNow, wokenNow := d.threads()
		d.note("50 open: CPU ms in 8 seconds", float64(ranNow-ran)/1e6)
		d.note("50 open: threads woken in 8 seconds", float64(wokenNow-woken))
	}},
	{"page of 40 requests", func(d *duel) {
		d.use()
		before := d.cpu()
		var times []time.Duration
		for range 15 {
			began := time.Now()
			var all sync.WaitGroup
			for range 40 {
				all.Go(func() { d.fetch(64 << 10) })
			}
			all.Wait()
			times = append(times, time.Since(began))
		}
		d.note("the page, ms", middle(times, 0.5))
		d.note("CPU ms for the page", float64(d.cpu()-before)/1e6/15)
	}},
	{"download", func(d *duel) {
		d.use()
		for _, flows := range []int{1, 6} {
			const each = 192 << 20
			before, here, began := d.cpu(), ownCPU(), time.Now()
			var all sync.WaitGroup
			for range flows {
				all.Go(func() { d.fetch(each / flows) })
			}
			all.Wait()
			mib := float64(each >> 20)
			d.note(fmt.Sprintf("%d at a time, MiB/s", flows), mib/time.Since(began).Seconds())
			used := d.cpu() - before
			d.note(fmt.Sprintf("%d at a time, CPU ms per MiB", flows), float64(used)/1e6/mib)
			d.note(fmt.Sprintf("%d at a time, with application and node", flows), float64(used+ownCPU()-here)/1e6/mib)
		}
	}},
	{"download at 40 Mbit per s", func(d *duel) {
		d.use()
		if d.profile != "" {
			d.tell("profile")
			d.tell("trace " + d.profile + ".trace")
			defer d.tell("trace")
		}
		c := d.dial(duelPaces)
		defer c.Close()
		before, woken := d.threads()
		here := ownCPU()
		if _, err := c.Write([]byte(duelHello)); err != nil {
			d.Fatal(err)
		}
		n, err := io.Copy(io.Discard, c)
		if err != nil || n < 15<<20 {
			d.Fatal(d.name, n, err)
		}
		used, wokenNow := d.threads()
		mib := float64(n) / (1 << 20)
		d.note("CPU ms per MiB", float64(used-before)/1e6/mib)
		d.note("with application and node", float64(used-before+int64(ownCPU()-here))/1e6/mib)
		d.note("threads woken per MiB", float64(wokenNow-woken)/mib)
	}},
	{"upload", func(d *duel) {
		d.use()
		for _, flows := range []int{1, 6} {
			const each = 128 << 20
			before, began := d.cpu(), time.Now()
			var all sync.WaitGroup
			for range flows {
				all.Go(func() {
					c := d.dial(duelTakes)
					defer c.Close()
					// It does not end its half: xray passes that on to nobody, and closes the connection a second later.
					const block = 64 << 10
					size := each / flows / block * block
					_, _ = c.Write(binary.BigEndian.AppendUint64([]byte(duelHello), uint64(size)))
					b := make([]byte, block)
					for sent := 0; sent < size; sent += len(b) {
						if _, err := c.Write(b); err != nil {
							d.broken.Store(true)
							return
						}
					}
					var n int64
					if err := binary.Read(c, binary.BigEndian, &n); err != nil || n != int64(size) {
						d.broken.Store(true)
						d.Errorf("%s took %d: %v", d.name, n, err)
					}
				})
			}
			all.Wait()
			mib := float64(each >> 20)
			d.note(fmt.Sprintf("%d at a time, MiB/s", flows), mib/time.Since(began).Seconds())
			d.note(fmt.Sprintf("%d at a time, CPU ms per MiB", flows), float64(d.cpu()-before)/1e6/mib)
		}
	}},
	{"video at 8 Mbit per s", func(d *duel) {
		d.use()
		c := d.ask(64 << 20)
		defer c.Close()
		before, woken := d.threads()
		here := ownCPU()
		tick := time.NewTicker(50 * time.Millisecond)
		defer tick.Stop()
		b := make([]byte, 50<<10)
		for range 160 { // eight seconds
			<-tick.C
			if _, err := io.ReadFull(c, b); err != nil {
				d.Fatal(err)
			}
		}
		used, wokenNow := d.threads()
		const mib = 160 * 50. / 1024
		d.note("CPU ms per MiB", float64(used-before)/1e6/mib)
		d.note("with application and node", float64(used-before+int64(ownCPU()-here))/1e6/mib)
		d.note("threads woken per MiB", float64(wokenNow-woken)/mib)
	}},
	{"datagrams", func(d *duel) {
		d.use()
		for _, kind := range []struct {
			name        string
			flows, wait int
		}{{"1 flow", 1, 32}, {"8 flows", 8, 8}} {
			before, began := d.cpu(), time.Now()
			var sent, back atomic.Int64
			var all sync.WaitGroup
			for range kind.flows {
				all.Go(func() {
					c, err := net.Dial("udp", "203.0.113.30:4433")
					if err != nil {
						d.Error(err)
						return
					}
					defer c.Close()
					places := make(chan struct{}, kind.wait)
					done := make(chan struct{})
					go func() {
						defer close(done)
						b := make([]byte, 2000)
						for {
							_ = c.SetReadDeadline(time.Now().Add(time.Second))
							if _, err := c.Read(b); err != nil {
								return
							}
							back.Add(1)
							select {
							case <-places:
							default:
							}
						}
					}()
					packet := make([]byte, 1200)
					for time.Since(began) < 3*time.Second {
						select {
						case places <- struct{}{}:
						case <-time.After(50 * time.Millisecond): // some were lost
						}
						if _, err := c.Write(packet); err == nil {
							sent.Add(1)
						}
					}
					<-done
				})
			}
			all.Wait()
			d.note(kind.name+": there and back in a second", float64(back.Load())/3)
			d.note(kind.name+": lost, percent", 100*float64(sent.Load()-back.Load())/float64(max(1, sent.Load())))
			d.note(kind.name+": CPU ms for 1000", float64(d.cpu()-before)/1e6/(float64(max(1, back.Load()))/1000))
		}
	}},
	{"lookups", func(d *duel) {
		d.use()
		times := make([]time.Duration, 0, 200)
		before := d.cpu()
		for i := range 200 {
			took, err := d.lookup(fmt.Sprintf("n%d.example.com", i))
			if err != nil {
				d.Error(err)
			}
			times = append(times, took)
		}
		d.note("a new name, ms", middle(times, 0.5))
		d.note("CPU ms for each", float64(d.cpu()-before)/1e6/200)
		times = times[:0]
		for range 200 {
			took, err := d.lookup("n1.example.com")
			if err != nil {
				d.Error(err)
			}
			times = append(times, took)
		}
		d.note("a known name, ms", middle(times, 0.5))
	}},
	{"open and quiet", func(d *duel) {
		d.use()
		d.memory("none open")
		var conns []net.Conn
		for _, upTo := range []int{50, 200} {
			for len(conns) < upTo {
				c := d.open()
				d.echo(c, 2000)
				conns = append(conns, c)
			}
			d.memory(fmt.Sprintf("%d open", upTo))
		}
		d.tell("mode screen_off")
		d.tell("later 61s")
		d.tell("warning")
		d.memory("200 open, locked")
		for _, c := range conns {
			c.Close()
		}
	}},
	{"nobody reads", func(d *duel) {
		d.use()
		d.memory("before")
		var conns []net.Conn
		for range 12 { // a player that has enough for now, or a download that is paused
			conns = append(conns, d.ask(64<<20))
		}
		time.Sleep(3 * time.Second)
		d.memory("12 downloads held")
		d.tell("mode screen_off")
		d.tell("later 61s")
		d.tell("warning")
		d.memory("12 downloads held, locked")
		for _, c := range conns {
			c.Close()
		}
	}},
	{"the node is slow", func(d *duel) {
		d.use()
		d.memory("before")
		var conns []net.Conn
		for range 12 { // photos on their way up when the uplink is gone
			c := d.dial(duelStalls)
			conns = append(conns, c)
			go func() {
				_, _ = c.Write([]byte(duelHello))
				_ = c.SetWriteDeadline(time.Now().Add(20 * time.Second))
				_, _ = c.Write(make([]byte, 32<<20))
			}()
		}
		time.Sleep(3 * time.Second)
		d.memory("12 uploads stuck")
		for _, c := range conns {
			c.Close()
		}
	}},
	{"small among large", func(d *duel) {
		d.use()
		stop := make(chan struct{})
		var all sync.WaitGroup
		for range 2 {
			all.Go(func() {
				for {
					select {
					case <-stop:
						return
					default:
						d.fetch(32 << 20)
					}
				}
			})
		}
		time.Sleep(200 * time.Millisecond)
		var times []time.Duration
		for range 100 {
			times = append(times, d.fetch(2<<10))
			time.Sleep(5 * time.Millisecond)
		}
		close(stop)
		all.Wait()
		d.note("a small request, ms", middle(times, 0.5))
		d.note("the slowest of twenty, ms", middle(times, 0.95))
	}},
	{"many at a time", func(d *duel) {
		d.use()
		for _, upTo := range []int{250, 500} {
			var work atomic.Int64
			var all sync.WaitGroup
			hold := make(chan struct{})
			places := make(chan struct{}, 32)
			var opened sync.WaitGroup
			opened.Add(upTo)
			for range upTo {
				all.Go(func() {
					places <- struct{}{}
					c, err := net.DialTimeout("tcp", echoTarget, 5*time.Second)
					if err == nil {
						defer c.Close()
						_ = c.SetDeadline(time.Now().Add(5 * time.Second))
						_, _ = c.Write([]byte(duelHello))
						if _, err = io.ReadFull(c, make([]byte, len(duelHello))); err == nil {
							work.Add(1)
						}
					}
					<-places
					opened.Done()
					<-hold
				})
			}
			opened.Wait()
			d.note(fmt.Sprintf("of %d connections work", upTo), float64(work.Load()))
			close(hold)
			all.Wait()
			time.Sleep(300 * time.Millisecond)
		}
	}},
	{"other network", func(d *duel) {
		d.use()
		var switches, firsts []time.Duration
		for i := range 10 {
			began := time.Now()
			if a := d.tell("network " + strconv.Itoa(i)); a != "ok" {
				d.Fatal(a)
			}
			switches = append(switches, time.Since(began))
			firsts = append(firsts, d.fetch(12<<10))
		}
		d.note("the change, ms", middle(switches, 0.5))
		d.note("the first request after it, ms", middle(firsts, 0.5))
	}},
	{"open at the change", func(d *duel) {
		d.use()
		// An application that waits for a message: how soon does it hear that its connection is gone?
		var heard []time.Duration
		for i := range 5 {
			c := d.open()
			d.echo(c, 2000)
			began := time.Now()
			if a := d.tell("network " + strconv.Itoa(i)); a != "ok" {
				d.Fatal(a)
			}
			_ = c.SetReadDeadline(began.Add(5 * time.Second))
			_, _ = c.Read(make([]byte, 1))
			heard = append(heard, time.Since(began))
			c.Close()
		}
		d.note("it hears of it after, ms", middle(heard, 0.5))
	}},
	{"datagram flows", func(d *duel) {
		d.use()
		d.memory("none")
		var conns []net.Conn
		for i := range 100 {
			c, err := net.Dial("udp", fmt.Sprintf("203.0.113.30:%d", 5000+i))
			if err != nil {
				d.Fatal(err)
			}
			conns = append(conns, c)
			_ = c.SetDeadline(time.Now().Add(5 * time.Second))
			_, _ = c.Write(make([]byte, 1200))
			if _, err := c.Read(make([]byte, 2000)); err != nil {
				d.Error(d.name, i, err)
			}
		}
		d.memory("100 open")
		for _, c := range conns {
			c.Close()
		}
	}},
	{"odd packets", func(d *duel) {
		d.use()
		yes := func(name string, ok bool) {
			d.note(name, map[bool]float64{true: 1}[ok])
		}
		udp := func(size int) bool {
			c, err := net.Dial("udp", "203.0.113.30:7000")
			if err != nil {
				return false
			}
			defer c.Close()
			_ = c.SetDeadline(time.Now().Add(2 * time.Second))
			_, _ = c.Write(make([]byte, size))
			n, err := c.Read(make([]byte, 65535))
			return err == nil && n == size
		}
		yes("a datagram of 1372", udp(1372))
		yes("a datagram of 3000, in fragments", udp(3000))
		client := &mdns.Client{Net: "tcp", Timeout: 2 * time.Second}
		reply, _, err := client.Exchange(new(mdns.Msg).SetQuestion("tcp.example.com.", mdns.TypeA), "198.51.100.53:53")
		yes("a lookup over TCP", err == nil && len(reply.Answer) == 1)
		out, _ := exec.Command("ping", "-c", "1", "-W", "1", "203.0.113.44").CombinedOutput()
		yes("a ping", strings.Contains(string(out), "1 received"))
	}},
	{"speaks first", func(d *duel) {
		d.use()
		var times []time.Duration
		for range 5 {
			began := time.Now()
			c := d.dial(duelGreets)
			_ = c.SetDeadline(time.Now().Add(5 * time.Second))
			if _, err := io.ReadFull(c, make([]byte, 9)); err != nil {
				d.Error(err)
			}
			times = append(times, time.Since(began))
			c.Close()
		}
		d.note("the greeting, ms", middle(times, 0.5))
	}},
}

// notForRivals needs what only the App does with its cores.
var notForRivals = map[string]bool{"start": true, "other network": true, "open at the change": true}
