//go:build singbox && linux

package engine

import (
	"bufio"
	"cmp"
	"context"
	"encoding/json"
	"encoding/pem"
	"errors"
	"fmt"
	"io"
	"net"
	"os"
	"os/exec"
	"path/filepath"
	"runtime"
	"runtime/debug"
	"runtime/metrics"
	"runtime/pprof"
	"runtime/trace"
	"strconv"
	"strings"
	"sync"
	"sync/atomic"
	"syscall"
	"testing"
	"time"

	"github.com/sagernet/sing-box/common/certificate"
	"github.com/sagernet/sing-box/option"
	M "github.com/sagernet/sing/common/metadata"

	minibox "linkflow.local/mini-box"
)

// What a VPN process holds through a day of use, for both cores: the core runs alone in a process of its own on a real
// TUN, while the applications and the node are in this one. It measures and asserts nothing but that the traffic works:
//
//	LINKFLOW_MEMORY=1 unshare -Urn ./engine.test -test.run MemoryScenarios -test.v
//
// Linux on loopback. A phone maps other libraries and has a kernel of its own, so only compare two runs of this.
func TestMemoryScenarios(t *testing.T) {
	if os.Getenv("LINKFLOW_MEMORY") == "" {
		t.Skip("a measurement: set LINKFLOW_MEMORY=1")
	}
	// For the processes started from here: with huge pages the layout of the program alone makes 2 MiB of difference.
	if _, _, e := syscall.Syscall6(syscall.SYS_PRCTL, 41 /* PR_SET_THP_DISABLE */, 1, 0, 0, 0, 0); e != 0 {
		t.Log("huge pages stay on:", e)
	}
	for _, core := range []string{"sing-box", "mini-box"} {
		t.Run(core, func(t *testing.T) {
			t.Run("day", func(t *testing.T) { openMemoryCore(t, core, nil).day() })
			t.Run("lock", func(t *testing.T) { openMemoryCore(t, core, nil).lock() })
			for _, then := range []string{"dark", "lit", "browser", "opened"} {
				t.Run("night-"+then, func(t *testing.T) { openMemoryCore(t, core, nil).night(then) })
			}
		})
	}
}

// memoryCore is the core's process, seen from this one.
type memoryCore struct {
	*testing.T
	name   string
	proc   string
	node   int // its port
	tell   func(command string) string
	broken atomic.Bool
}

// openMemoryCore starts the process of a core. sites has what the node reaches besides the resolver and the echo.
func openMemoryCore(t *testing.T, core string, sites map[string]func(net.Conn)) *memoryCore {
	kind := tcpKinds()[0] // trojan
	transportTickets = os.Getenv("LINKFLOW_NODE_TICKETS") != ""
	n := &tcpNode{sleepNode: newSleepNode(t)}
	n.unused = time.Minute // as 8.8.8.8 does, 61 seconds on 2026-12-25
	resolver := n.service.other
	overHTTPS := serveDNSOverHTTPS(t, n.resolver)
	n.service.other = func(c net.Conn, to M.Socksaddr) {
		if elsewhere != nil {
			elsewhere(c, to)
			return
		}
		if to.String() == "8.8.8.8:443" {
			overHTTPS(c)
			return
		}
		if strings.HasSuffix(to.Fqdn, "example.com") { // some cores ask the node for the name that they have seen
			to = M.ParseSocksaddrHostPort("198.51.100.8", to.Port)
			n.service.serve(c, to)
			return
		}
		if site := sites[to.String()]; site != nil {
			site(c)
			return
		}
		resolver(c, to)
	}
	over := os.Getenv("LINKFLOW_RADIO_NODE")
	name, protocol := kind.document, kind.kind
	if over != "" {
		quic, ok := any(n).(interface {
			serveQUIC(t *testing.T, kind string) int
		})
		if !ok {
			t.Skip("built without QUIC")
		}
		n.quiet = true
		n.port = quic.serveQUIC(t, over)
		name, protocol = over, over
	} else {
		n.listen(t, kind.serve(t, n))
	}
	dir := t.TempDir()
	document := n.documentOf(t, name, protocol, n.port, func(o map[string]any) { o["server"] = "198.18.0.1" })
	if core == "mini-box" && over != "" {
		document = fmt.Sprintf(`{"linkflow_core":"mini-box","protocol":%q,"policy":"global_proxy","server":"198.18.0.1","server_port":%d,"server_name":"tls.example.test","password":"synthetic password","dns_ip":"8.8.8.8","local_dns_ip":"192.0.2.3","bypass_private":true,"inbounds":[{"type":"tun","mtu":1400,"address":["10.88.0.2/24"]}]}`, over, n.port)
	} else if core == "mini-box" {
		document = fmt.Sprintf(`{"linkflow_core":"mini-box","protocol":"trojan","policy":"global_proxy","server":"198.18.0.1","server_port":%d,"server_name":"tls.example.test","password":"synthetic password","dns_ip":"8.8.8.8","local_dns_ip":"192.0.2.3","bypass_private":true,"inbounds":[{"type":"tun","mtu":1400,"address":["10.88.0.2/24"]}]}`, n.port)
	}
	if ownDocument != nil {
		document = ownDocument(core, n)
	}
	var roots []byte
	for _, c := range [][]byte{n.certificate.Certificate[0], n.resolver.Certificate[0]} {
		roots = append(roots, pem.EncodeToMemory(&pem.Block{Type: "CERTIFICATE", Bytes: c})...)
	}
	for name, data := range map[string][]byte{"document.json": []byte(document), "roots.pem": roots} {
		if err := os.WriteFile(filepath.Join(dir, name), data, 0o600); err != nil {
			t.Fatal(err)
		}
	}
	if rivals[core].program != "" {
		return openRival(t, core, protocol, dir, n)
	}
	child := exec.Command(os.Args[0], "-test.run=^TestMemoryCoreProcess$", "-test.v", "-test.memprofilerate="+cmp.Or(os.Getenv("LINKFLOW_MEMORY_RATE"), "524288"))
	child.Env = append(os.Environ(), "LINKFLOW_MEMORY_DIR="+dir)
	child.Stderr = os.Stderr
	in, _ := child.StdinPipe()
	out, _ := child.StdoutPipe()
	if err := child.Start(); err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { in.Close(); _ = child.Wait() })
	lines := bufio.NewScanner(out)
	tell := func(command string) string {
		t.Helper()
		_, _ = io.WriteString(in, command+"\n")
		for lines.Scan() {
			if answer, ok := strings.CutPrefix(lines.Text(), "@ "); ok {
				return answer
			}
		}
		t.Fatalf("the core process ended at %q", command)
		return ""
	}
	tell("ready")
	n.openDoor(t, over)
	return &memoryCore{T: t, name: core, proc: fmt.Sprintf("/proc/%d/", child.Process.Pid), node: n.port, tell: tell}
}

// openDoor has the node on 198.18.0.1 as well.
func (n *tcpNode) openDoor(t *testing.T, over string) {
	t.Helper()
	// mini-box takes no loopback address for a node, and both are to have the same way there.
	if over != "" {
		front, err := net.ListenUDP("udp4", &net.UDPAddr{IP: net.IPv4(198, 18, 0, 1), Port: n.port})
		if err != nil {
			t.Fatal(err)
		}
		t.Cleanup(func() { front.Close() })
		go func() {
			back, b := map[string]*net.UDPConn{}, make([]byte, 65535)
			for {
				k, from, err := front.ReadFromUDP(b)
				if err != nil {
					return
				}
				to := back[from.String()]
				if to == nil {
					if to, err = net.DialUDP("udp4", nil, &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1), Port: n.port}); err != nil {
						return
					}
					back[from.String()] = to
					go func() {
						b := make([]byte, 65535)
						for {
							k, err := to.Read(b)
							if err != nil {
								return
							}
							_, _ = front.WriteToUDP(b[:k], from)
						}
					}()
				}
				_, _ = to.Write(b[:k])
			}
		}()
		return
	}
	quiet := net.ListenConfig{KeepAlive: -1} // what is sent on an idle connection is the core's (TestLockedRadio)
	door, err := quiet.Listen(t.Context(), "tcp4", fmt.Sprintf("198.18.0.1:%d", n.port))
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { door.Close() })
	go func() {
		for {
			c, err := door.Accept()
			if err != nil {
				return
			}
			go func() {
				defer c.Close()
				if to, err := net.Dial("tcp4", fmt.Sprintf("127.0.0.1:%d", n.port)); err == nil {
					go func() { _, _ = io.Copy(to, c); to.(*net.TCPConn).CloseWrite() }()
					_, _ = io.Copy(c, to)
					to.Close()
				}
			}()
		}
	}()
}

func (m *memoryCore) field(name string) float64 {
	text, _ := os.ReadFile(m.proc + "status")
	for _, l := range strings.Split(string(text), "\n") {
		if v, ok := strings.CutPrefix(l, name+":"); ok {
			kb, _ := strconv.Atoi(strings.Fields(v)[0])
			return float64(kb) / 1024
		}
	}
	return 0
}

func (m *memoryCore) show(when string) {
	m.Helper()
	if m.broken.Load() {
		m.Fatal("the traffic does not work: nothing to measure")
	}
	fds, _ := os.ReadDir(m.proc + "fd")
	m.Logf("%-9s %-32s rss %5.1f anon %5.1f file %5.1f peak %5.1f MiB  fd %3d  %s", m.name, when, m.field("VmRSS"), m.field("RssAnon"), m.field("RssFile"), m.field("VmHWM"), len(fds), m.tell("go"))
}

func (m *memoryCore) open() net.Conn {
	m.Helper()
	c, err := net.DialTimeout("tcp", echoTarget, 5*time.Second)
	if err != nil {
		m.Fatal(err)
	}
	return c
}

func (m *memoryCore) echo(c net.Conn, size int) {
	_ = c.SetDeadline(time.Now().Add(30 * time.Second))
	go func() { _, _ = c.Write(make([]byte, size)) }()
	if _, err := io.CopyN(io.Discard, c, int64(size)); err != nil {
		m.broken.Store(true)
		m.Error(m.name, err)
	}
}

func (m *memoryCore) short() {
	c := m.open()
	m.echo(c, 12<<10)
	c.Close()
}

func (m *memoryCore) six(size int) []net.Conn {
	conns := make([]net.Conn, 6)
	for i := range conns {
		conns[i] = m.open()
	}
	m.all(conns, size)
	return conns
}

func (m *memoryCore) all(conns []net.Conn, size int) {
	var wg sync.WaitGroup
	for _, c := range conns {
		wg.Go(func() { m.echo(c, size) })
	}
	wg.Wait()
}

// day: use, a locked phone that gets pushes, warnings, changes of network and rebuilds.
func (m *memoryCore) day() {
	m.tell("start")
	m.show("started")
	conns := m.six(8 << 20)
	m.show("48 MiB each way over 6")
	m.tell("mode screen_off")
	m.show("locked, 6 open")
	for range 25 { // short requests and keepalives, below what counts as a transfer
		m.short()
		m.all(conns, 60)
		time.Sleep(100 * time.Millisecond)
	}
	m.show("locked, after pushes")
	time.Sleep(11 * time.Second)
	m.tell("later 61s")
	m.tell("warning")
	m.show("quiet, then a memory warning")
	for i := range 10 {
		if a := m.tell("network " + strconv.Itoa(i)); a != "ok" {
			m.Fatal(a)
		}
		m.short()
	}
	m.show("10 network changes")
	for _, c := range conns {
		c.Close()
	}
	m.tell("later 61s")
	for range 10 {
		m.tell("stop")
		m.tell("start")
		m.tell("mode screen_off")
		m.short()
	}
	conns = m.six(12 << 10)
	m.show("10 rebuilds, 6 open")
	m.tell("stop")
	m.show("stopped")
}

// lock: the phone is locked in the middle of its traffic, which then ends. LINKFLOW_MEMORY says for how many seconds
// to look on after that, LINKFLOW_MEMORY_WARNING=no leaves out the warning of the system.
func (m *memoryCore) lock() {
	m.tell("start")
	conns := m.six(8 << 20)
	m.show("used")
	m.tell("mode screen_off_active")
	m.all(conns, 2<<20)
	m.show("locked during a transfer")
	if file := os.Getenv("LINKFLOW_MEMORY_HEAP"); file != "" {
		m.tell("collect")
		m.tell("heap " + file + "-1")
		m.show("one collection")
		m.tell("collect")
		m.tell("heap " + file + "-2")
		m.show("two collections")
		return
	}
	time.Sleep(23 * time.Second)
	m.show("quiet for 23 s")
	if os.Getenv("LINKFLOW_MEMORY_WARNING") != "no" {
		m.tell("warning")
		m.show("and a memory warning")
	}
	more, _ := strconv.Atoi(os.Getenv("LINKFLOW_MEMORY"))
	for past := 30; past <= more; past += 30 {
		time.Sleep(30 * time.Second)
		m.show(fmt.Sprintf("%d s later", past))
	}
}

// night: a phone that was used, locked and left alone, with six connections that say little. Then it stays dark, or its
// screen lights up twice for some seconds as on the evening of 2026-12-23, or somebody browses, or opens LinkFlow. The
// commands are those of the extension. LINKFLOW_MEMORY_OLD=1: as they were before it could let the core sleep on.
func (m *memoryCore) night(then string) {
	const saving = "edge power_save 2"
	lit := "edge power_save:wait 1"
	if os.Getenv("LINKFLOW_MEMORY_OLD") != "" {
		lit = saving
	}
	m.tell("start")
	m.tell("mode power_save")
	conns := m.six(8 << 20)
	m.tell("later 171s")
	m.tell("edge screen_off 2")
	quiet := func(d time.Duration) {
		for ; d > 0; d -= 10 * time.Second {
			m.all(conns, 60)
			time.Sleep(min(d, 10*time.Second))
		}
	}
	settle, _ := strconv.Atoi(os.Getenv("LINKFLOW_MEMORY"))
	quiet(time.Duration(settle) * time.Second)
	m.show("locked for long")
	m.Logf("%-9s Go's memory in KiB: %s", m.name, m.tell("classes"))
	if err := os.WriteFile(m.proc+"clear_refs", []byte("5"), 0); err != nil { // forget the peak
		m.Fatal(err)
	}
	m.tell("later 61s")
	switch then {
	case "dark":
		quiet(50 * time.Second)
	case "lit":
		m.tell("warning")
		quiet(637 * time.Millisecond)
		m.tell(lit)
		quiet(28 * time.Second)
		m.show("lit, nobody there")
		m.tell("edge screen_off 1")
		quiet(20 * time.Second)
		m.tell(lit)
		quiet(3 * time.Second)
	case "browser":
		m.tell(lit)
		began := time.Now()
		m.short()
		first := time.Since(began)
		began = time.Now()
		m.short()
		m.Logf("%-9s first request after the wake %v, the next %v", m.name, first.Round(100*time.Microsecond), time.Since(began).Round(100*time.Microsecond))
		for range 3 {
			page := m.six(1 << 20)
			for range 10 {
				m.short()
			}
			for _, c := range page {
				c.Close()
			}
			quiet(8 * time.Second)
		}
		m.show("lit, three pages")
		m.tell("edge screen_off_active 2")
		quiet(25 * time.Second)
	case "opened":
		m.tell(saving)
		for range 5 {
			quiet(6 * time.Second)
			m.tell("edge - 1")
		}
		m.show("LinkFlow on the screen")
		m.tell("edge screen_off 2")
		quiet(20 * time.Second)
	}
	m.show("then: " + then)
}

// TestMemoryCoreProcess is the other process of TestMemoryScenarios.
func TestMemoryCoreProcess(t *testing.T) {
	dir := os.Getenv("LINKFLOW_MEMORY_DIR")
	if dir == "" {
		t.Skip("run by TestMemoryScenarios")
	}
	miniTestProtector(t, func(int) int32 { return 0 })
	fd, ip := realTun(t)
	ip("link", "set", "lo", "up")
	// Else Linux looks for IPv6 routers for a while, and each of its packets wakes the core once more.
	if err := os.WriteFile("/proc/sys/net/ipv6/conf/lf-test0/disable_ipv6", []byte("1"), 0); err != nil && !os.IsNotExist(err) {
		t.Fatal(err)
	}
	ip("link", "set", "lf-test0", "mtu", "1400")
	ip("addr", "replace", "198.18.0.1/32", "dev", "lo")
	ip("route", "replace", "198.51.100.0/24", "dev", "lf-test0")
	ip("route", "replace", "203.0.113.0/24", "dev", "lf-test0")
	document, err := os.ReadFile(filepath.Join(dir, "document.json"))
	if err != nil {
		t.Fatal(err)
	}
	config, backend := string(document), Backend(&singBoxBackend{})
	if spec, ok := parseMini(config); ok {
		// startMiniBackend with one more root, that of the test's own node: mini-box takes its roots from nowhere else.
		config, backend = validTestConfig, startFunc(func(p StartParams) (Instance, error) {
			trust, err := certificate.NewStore(context.Background(), nil, option.CertificateOptions{Store: "mozilla"})
			if err != nil {
				return nil, err
			}
			roots, err := os.ReadFile(filepath.Join(dir, "roots.pem"))
			if err != nil || !trust.Pool().AppendCertsFromPEM(roots) {
				return nil, errors.Join(err, errors.New("no test root"))
			}
			links := &miniNodeLinks{dial: miniProtectedDial}
			proxy, err := links.outbound(spec.primary(), trust.Pool())
			if err != nil {
				return nil, err
			}
			return startMiniLinked(p, spec, minibox.Outbounds{Proxy: proxy, Direct: miniProtectedDial}, trust.Pool(), links)
		})
	}
	c := NewController(backend)
	defer c.Stop()
	fail := func(what string, r ActionResult) string {
		if r.OK {
			return "ok"
		}
		t.Error(what, r.ErrorCode, r.ErrorMessage)
		return r.ErrorCode
	}
	debug.SetMemoryLimit(DefaultMemLimitMB << 20)
	commands := bufio.NewScanner(os.Stdin)
	for commands.Scan() {
		verb, rest, _ := strings.Cut(commands.Text(), " ")
		answer := "ok"
		switch verb {
		case "start":
			answer = fail(verb, c.Start(StartParams{TunFd: fd, ConfigJSON: config, WorkDir: dir, CacheDir: dir,
				InitialBearer: "WIFI", InitialIface: "lo", MemLimitMB: DefaultMemLimitMB}))
		case "stop":
			answer = fail(verb, c.Stop())
		case "mode":
			answer = fail(verb, c.UpdatePowerMode(rest))
		case "edge": // a mode, and so many samples of the extension with it
			mode, samples, _ := strings.Cut(rest, " ")
			n, _ := strconv.Atoi(samples)
			c.Metrics()
			if mode != "-" {
				answer = fail(verb, c.UpdatePowerMode(mode))
			}
			for ; n > 1; n-- {
				c.Metrics()
			}
		case "network":
			i, _ := strconv.Atoi(rest)
			answer = fail(verb, c.NotifyNetworkChange([]string{"CELLULAR", "WIFI"}[i%2], 100+i, true))
		case "later":
			d, _ := time.ParseDuration(rest)
			c.mu.Lock() // not the clock: the packet meter has its own, and a release must not look newer than the traffic after it
			c.lastFreeOsTime = c.lastFreeOsTime.Add(-d)
			c.mu.Unlock()
		case "warning":
			c.RequestMemoryRelief(c.sessionID)
			for busy := true; busy; time.Sleep(time.Millisecond) {
				c.mu.Lock()
				busy = c.pressureWorker
				c.mu.Unlock()
			}
		case "cpu": // that this process has used, in microseconds
			var used syscall.Rusage
			if err := syscall.Getrusage(syscall.RUSAGE_SELF, &used); err != nil {
				t.Fatal(err)
			}
			answer = strconv.FormatInt((used.Utime.Nano()+used.Stime.Nano())/1000, 10)
		case "profile": // its CPU from here on, until it is told without a name
			if pprof.StopCPUProfile(); rest != "" {
				f, err := os.Create(rest)
				if err != nil || pprof.StartCPUProfile(f) != nil {
					t.Fatal(err)
				}
			}
		case "trace": // what it does from here on, until it is told without a name; for go tool trace
			if trace.Stop(); rest != "" {
				f, err := os.Create(rest)
				if err != nil || trace.Start(f) != nil {
					t.Fatal(err)
				}
			}
		case "collections": // so far, and the heap may grow by so many percent before the next one
			s := []metrics.Sample{{Name: "/gc/cycles/total:gc-cycles"}, {Name: "/gc/gogc:percent"}}
			metrics.Read(s)
			answer = fmt.Sprint(s[0].Value.Uint64(), s[1].Value.Uint64())
		case "collect":
			runtime.GC()
		case "heap": // what the last collection left, for go tool pprof
			f, err := os.Create(rest)
			if err != nil {
				t.Fatal(err)
			}
			_ = pprof.Lookup("heap").WriteTo(f, 0)
			_ = f.Close()
		case "classes": // all that Go has from the system, by use
			var out []string
			for _, d := range metrics.All() {
				if name, ok := strings.CutPrefix(d.Name, "/memory/classes/"); ok {
					s := []metrics.Sample{{Name: d.Name}}
					metrics.Read(s)
					out = append(out, fmt.Sprintf("%s %d", strings.TrimSuffix(name, ":bytes"), s[0].Value.Uint64()>>10))
				}
			}
			answer = strings.Join(out, ", ")
		case "go":
			s := []metrics.Sample{{Name: "/memory/classes/heap/free:bytes"}, {Name: "/memory/classes/heap/objects:bytes"},
				{Name: "/memory/classes/heap/unused:bytes"}, {Name: "/memory/classes/heap/stacks:bytes"}, {Name: "/gc/cycles/total:gc-cycles"}, {Name: "/gc/heap/live:bytes"},
				{Name: "/memory/classes/total:bytes"}, {Name: "/memory/classes/heap/released:bytes"}}
			metrics.Read(s)
			mib := func(i int) float64 { return float64(s[i].Value.Uint64()) / (1 << 20) }
			var said struct {
				MemoryRelief json.RawMessage `json:"memoryRelief"`
			}
			raw, _ := json.Marshal(c.Status())
			_ = json.Unmarshal(raw, &said)
			answer = fmt.Sprintf("Go %4.1f free %4.1f objects %4.1f (live %4.1f) gaps %4.1f stacks %3.1f MiB  gc %3d released %d put off %d  goroutines %3d  %s %s",
				mib(6)-mib(7), mib(0), mib(1), mib(5), mib(2), mib(3), s[4].Value.Uint64(), c.forcedFreeOsCount, c.freeOsDebouncedCount, runtime.NumGoroutine(), c.powerMode, said.MemoryRelief)
		}
		fmt.Println("@ " + answer)
	}
}

// For TestRivalRouting: the way of everything behind the node, and the documents for our own cores.
var (
	elsewhere   func(net.Conn, M.Socksaddr)
	ownDocument func(core string, n *tcpNode) string
)
