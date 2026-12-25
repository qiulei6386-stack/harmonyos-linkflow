//go:build singbox && linux

package engine

import (
	"bytes"
	"cmp"
	"crypto/tls"
	"encoding/base64"
	"encoding/json"
	"fmt"
	"io"
	"log"
	"net"
	"net/http"
	"os"
	"os/exec"
	"path/filepath"
	"strconv"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"

	mdns "github.com/miekg/dns"
)

// Cores of other projects, the programs that their authors publish, in the harness of TestMemoryScenarios: the same
// applications, the same node, the same network. LINKFLOW_RIVALS is the directory with mihomo/mihomo and xray/xray.
type rival struct {
	program string
	args    []string
	config  func(protocol string, port int) map[string]any
}

type tree = map[string]any

// rivalTUN is the descriptor of the TUN that they are given, as a phone's system does it. One that they make themselves takes
// segments of 64 KB on Linux, and a phone's does not.
const rivalTUN = 100

var rivals = map[string]rival{
	"mihomo":         {"mihomo/mihomo", []string{"-d", ".", "-f", "config.json"}, func(p string, port int) tree { return mihomoConfig(p, port, tree{}) }},
	"mihomo-android": {"mihomo/mihomo", []string{"-d", ".", "-f", "config.json"}, func(p string, port int) tree { return mihomoConfig(p, port, tree{"disable-keep-alive": true}) }},
	"xray":           {"xray/xray", []string{"run", "-c", "config.json"}, func(p string, port int) tree { return xrayConfig(p, port, tree{}, 0) }},
	// Nothing on an idle connection, and none is given up after five minutes: the least that its settings allow.
	"xray-quiet": {"xray/xray", []string{"run", "-c", "config.json"}, func(p string, port int) tree {
		return xrayConfig(p, port, tree{"tcpKeepAliveIdle": -1, "tcpKeepAliveInterval": -1}, 86400)
	}},
	// Over Hysteria2 it says nothing by itself, and a server gives the session up after thirty seconds, unless it is told to. Here
	// it does so as often as mini-box.
	"xray-kept": {"xray/xray", []string{"run", "-c", "config.json"}, func(p string, port int) tree {
		c := xrayConfig(p, port, tree{"tcpKeepAliveIdle": -1, "tcpKeepAliveInterval": -1}, 86400)
		c["outbounds"].([]any)[0].(tree)["streamSettings"].(tree)["finalmask"] = tree{"quicParams": tree{"keepAlivePeriod": 25}}
		return c
	}},
}

// mihomoConfig has one node for everything. What it says about keepalives and idle connections is mihomo's default, unless more says otherwise.
func mihomoConfig(protocol string, port int, more tree) tree {
	node := tree{"name": "node", "type": protocol, "server": "198.18.0.1", "port": port, "password": "synthetic password", "sni": "tls.example.test", "udp": true}
	if protocol == "hysteria2" {
		node["alpn"] = []string{"h3"}
	}
	c := tree{
		"mode": "rule", "log-level": cmp.Or(os.Getenv("LINKFLOW_RIVALS_LOG"), "warning"), "ipv6": false, "allow-lan": false, "find-process-mode": "off", "geo-auto-update": false,
		"profile": tree{"store-selected": false, "store-fake-ip": false},
		"tun":     tree{"enable": true, "device": "lf-test0", "file-descriptor": rivalTUN, "auto-route": false, "auto-detect-interface": false, "mtu": 1400, "dns-hijack": []string{"any:53", "tcp://any:53"}},
		"dns": tree{"enable": true, "ipv6": false, "enhanced-mode": "redir-host", "fake-ip-range": "10.88.0.1/16", "use-system-hosts": false,
			"nameserver": []string{"tls://8.8.8.8:853#node"}, "default-nameserver": []string{"223.5.5.5"}, "proxy-server-nameserver": []string{"223.5.5.5"}},
		"proxies": []any{node},
		"rules":   []string{"MATCH,node"},
	}
	if stack := os.Getenv("LINKFLOW_MIHOMO_STACK"); stack != "" {
		c["tun"].(tree)["stack"] = stack
	}
	for k, v := range more {
		c[k] = v
	}
	return c
}

// Xray looks at its own list of authorities, not at that of the system.
var xrayRoots = []any{tree{"usage": "verify", "certificateFile": "roots.pem"}}

// xrayConfig is the same for Xray. It has no lookups over TLS, only over HTTPS. For those there is no such setting, so they
// leave it as HTTP/2 and get their TLS from an outbound of their own, which leads through the node.
func xrayConfig(protocol string, port int, socket tree, idle int) tree {
	stream := tree{"network": "tcp", "security": "tls", "tlsSettings": tree{"serverName": "tls.example.test", "certificates": xrayRoots}, "sockopt": socket}
	node := tree{"tag": "node", "protocol": protocol, "streamSettings": stream, "settings": tree{"address": "198.18.0.1", "port": port, "password": "synthetic password"}}
	if protocol == "hysteria2" {
		node["protocol"] = "hysteria"
		node["settings"] = tree{"version": 2, "address": "198.18.0.1", "port": port}
		stream["network"], stream["hysteriaSettings"] = "hysteria", tree{"version": 2, "auth": "synthetic password"}
		stream["tlsSettings"].(tree)["alpn"] = []string{"h3"}
	}
	c := tree{
		"log": tree{"loglevel": cmp.Or(os.Getenv("LINKFLOW_RIVALS_LOG"), "warning"), "access": "none"},
		"dns": tree{"servers": []any{"h2c://8.8.8.8:443/dns-query"}, "queryStrategy": "UseIPv4", "tag": "dns-in"},
		"inbounds": []any{tree{"tag": "tun", "protocol": "tun", "port": 0,
			"settings": tree{"name": "lf-test0", "mtu": 1400, "gateway": []string{"10.88.0.2/24"}}}},
		"outbounds": []any{node, tree{"tag": "direct", "protocol": "freedom", "settings": tree{"domainStrategy": "UseIPv4"}}, // else it asks the resolver of the system, and there is none here
			tree{"tag": "dns-out", "protocol": "dns"}, tree{"tag": "resolver", "protocol": "freedom", "streamSettings": tree{
				"network": "tcp", "security": "tls", "tlsSettings": tree{"serverName": "8.8.8.8", "alpn": []string{"h2"}, "certificates": xrayRoots}, "sockopt": tree{"dialerProxy": "node"}}}},
		"routing": tree{"domainStrategy": "AsIs", "rules": []any{
			tree{"type": "field", "inboundTag": []string{"tun"}, "port": "53", "outboundTag": "dns-out"},
			tree{"type": "field", "inboundTag": []string{"dns-in"}, "outboundTag": "resolver"},
			tree{"type": "field", "network": "tcp,udp", "outboundTag": "node"}}},
	}
	if idle != 0 {
		c["policy"] = tree{"levels": tree{"0": tree{"connIdle": idle}}}
	}
	return c
}

func runIP(t *testing.T, args ...string) {
	t.Helper()
	if out, err := exec.Command("ip", args...).CombinedOutput(); err != nil {
		t.Fatalf("ip %v: %v %s", args, err, out)
	}
}

func openRival(t *testing.T, core, protocol, dir string, n *tcpNode) *memoryCore {
	t.Helper()
	runIP(t, "link", "set", "lo", "up")
	runIP(t, "addr", "replace", "198.18.0.1/32", "dev", "lo")
	n.openDoor(t, map[string]string{"hysteria2": protocol}[protocol])
	r := rivals[core]
	config, err := json.MarshalIndent(r.config(protocol, n.port), "", " ")
	if err != nil {
		t.Fatal(err)
	}
	config = bytes.ReplaceAll(config, []byte(`"roots.pem"`), strconv.AppendQuote(nil, filepath.Join(dir, "roots.pem")))
	if err := os.WriteFile(filepath.Join(dir, "config.json"), config, 0o600); err != nil {
		t.Fatal(err)
	}
	for _, list := range []string{"geoip.dat", "geosite.dat"} {
		if err := os.Symlink(filepath.Join(os.Getenv("LINKFLOW_RIVALS"), "xray", list), filepath.Join(dir, list)); err != nil {
			t.Fatal(err)
		}
	}
	return startRival(t, core, dir, n.port, func() {
		runIP(t, "route", "replace", "198.51.100.0/24", "dev", "lf-test0")
		runIP(t, "route", "replace", "203.0.113.0/24", "dev", "lf-test0")
	})
}

// startRival runs the program in dir, where its config.json is. routes is done as soon as it runs.
func startRival(t *testing.T, core, dir string, port int, routes func()) *memoryCore {
	t.Helper()
	r := rivals[core]
	m := &memoryCore{T: t, name: core, node: port}
	said, err := os.Create(filepath.Join(dir, "said.txt"))
	if err != nil {
		t.Fatal(err)
	}
	var child *exec.Cmd
	stop := func() {
		if child != nil {
			_ = child.Process.Kill()
			_ = child.Wait()
			child = nil
		}
	}
	fd, _ := realTun(t)
	if err := syscall.Dup3(fd, rivalTUN, 0); err != nil { // the child has it, too
		t.Fatal(err)
	}
	t.Cleanup(func() {
		stop()
		syscall.Close(rivalTUN)
		said.Close()
		if text, _ := os.ReadFile(said.Name()); t.Failed() || os.Getenv("LINKFLOW_RIVALS_SAY") != "" {
			t.Logf("%s said:\n%s", core, text[max(0, len(text)-3000):])
		}
	})
	start := func() {
		child = exec.Command(filepath.Join(os.Getenv("LINKFLOW_RIVALS"), r.program), r.args...)
		child.Dir, child.Stdout, child.Stderr = dir, said, said
		// The limit is what the App sets for its own cores.
		child.Env = []string{"HOME=" + dir, "PATH=/usr/bin:/bin", "SSL_CERT_FILE=" + filepath.Join(dir, "roots.pem"), "SSL_CERT_DIR=" + filepath.Join(dir, "none"),
			"XRAY_LOCATION_ASSET=" + dir, fmt.Sprintf("XRAY_TUN_FD=%d", rivalTUN), fmt.Sprintf("GOMEMLIMIT=%dMiB", DefaultMemLimitMB)}
		if err := child.Start(); err != nil {
			t.Fatal(err)
		}
		m.proc = fmt.Sprintf("/proc/%d/", child.Process.Pid)
		_ = os.WriteFile("/proc/sys/net/ipv6/conf/lf-test0/disable_ipv6", []byte("1"), 0)
		runIP(t, "link", "set", "lf-test0", "mtu", "1400")
		routes()
	}
	m.tell = func(command string) string {
		switch command {
		case "start only":
			start()
		case "start":
			start()
			for began := time.Now(); ; time.Sleep(50 * time.Millisecond) {
				c, err := net.DialTimeout("tcp", echoTarget, time.Second)
				if err == nil {
					_ = c.SetDeadline(time.Now().Add(time.Second))
					_, _ = c.Write([]byte("hello"))
					_, err = io.ReadFull(c, make([]byte, 5))
					c.Close()
				}
				if err == nil {
					break
				}
				if time.Since(began) > 10*time.Second {
					t.Fatal(core, "carries nothing:", err)
				}
			}
		case "stop":
			stop()
		case "cpu":
			ran, _ := (&duel{memoryCore: m}).threads()
			return strconv.FormatInt(ran/1000, 10)
		case "go":
			return "Go 0"
		}
		return "ok" // it knows nothing of a locked phone
	}
	return m
}

// oneByOne is a listener for connections that somebody else accepts.
type oneByOne struct {
	conns  chan net.Conn
	closed chan struct{}
	once   *sync.Once
}

func (l oneByOne) Accept() (net.Conn, error) {
	select {
	case c := <-l.conns:
		return c, nil
	case <-l.closed:
		return nil, net.ErrClosed
	}
}
func (l oneByOne) Close() error   { l.once.Do(func() { close(l.closed) }); return nil }
func (l oneByOne) Addr() net.Addr { return &net.TCPAddr{} }

type closeSaid struct {
	net.Conn
	closed chan struct{}
}

func (c closeSaid) Close() error {
	select {
	case <-c.closed:
	default:
		close(c.closed)
	}
	return c.Conn.Close()
}

// serveDNSOverHTTPS is a resolver that answers like the one over TLS. What it returns serves one connection to its end.
func serveDNSOverHTTPS(t *testing.T, certificate tls.Certificate) func(net.Conn) {
	return serveHTTPSResolver(t, certificate, func(q *mdns.Msg) *mdns.Msg {
		reply := new(mdns.Msg).SetReply(q)
		if q.Question[0].Qtype == mdns.TypeA {
			if rr, err := mdns.NewRR(q.Question[0].Name + " 300 IN A 198.51.100.8"); err == nil {
				reply.Answer = append(reply.Answer, rr)
			}
		}
		return reply
	})
}

func serveHTTPSResolver(t *testing.T, certificate tls.Certificate, answer func(*mdns.Msg) *mdns.Msg) func(net.Conn) {
	conns := oneByOne{make(chan net.Conn), make(chan struct{}), new(sync.Once)}
	server := &http.Server{ErrorLog: log.New(io.Discard, "", 0), TLSConfig: &tls.Config{Certificates: []tls.Certificate{certificate}},
		Handler: http.HandlerFunc(func(w http.ResponseWriter, r *http.Request) {
			raw, _ := io.ReadAll(r.Body)
			if r.Method == http.MethodGet {
				raw, _ = base64.RawURLEncoding.DecodeString(strings.TrimRight(r.URL.Query().Get("dns"), "="))
			}
			q := new(mdns.Msg)
			if q.Unpack(raw) != nil || len(q.Question) == 0 {
				w.WriteHeader(http.StatusBadRequest)
				return
			}
			out, _ := answer(q).Pack()
			w.Header().Set("Content-Type", "application/dns-message")
			_, _ = w.Write(out)
		})}
	go func() { _ = server.ServeTLS(conns, "", "") }()
	t.Cleanup(func() { _ = server.Close() })
	return func(c net.Conn) {
		said := closeSaid{c, make(chan struct{})}
		select {
		case conns.conns <- said:
			<-said.closed
		case <-conns.closed:
		}
	}
}

// Every core in the comparison carries what the measurements need.
func TestRivalsWork(t *testing.T) {
	if os.Getenv("LINKFLOW_RIVALS") == "" {
		t.Skip("needs the programs of other projects: set LINKFLOW_RIVALS")
	}
	for _, core := range strings.Split(cmp.Or(os.Getenv("LINKFLOW_RIVALS_ONLY"), "sing-box,mini-box,mihomo,mihomo-android,xray,xray-quiet,xray-kept"), ",") {
		t.Run(core, func(t *testing.T) {
			d := &duel{memoryCore: openMemoryCore(t, core, duelSites)}
			d.tell("start")
			for range 3 {
				d.fetch(12 << 10)
			}
			took := d.fetch(8 << 20)
			first, err := d.lookup("first.example.com")
			second, again := d.lookup("second.example.com")
			c, udp := net.Dial("udp", "203.0.113.30:4433")
			if udp == nil {
				_ = c.SetDeadline(time.Now().Add(3 * time.Second))
				_, _ = c.Write(make([]byte, 1200))
				_, udp = c.Read(make([]byte, 2000))
				c.Close()
			}
			d.echo(d.open(), 2000)
			fmt.Printf("=%-15s 8 MiB in %v, a lookup in %v (%v) and %v (%v), a datagram: %v, broken: %v, cpu %s us\n", core, took.Round(time.Millisecond), first.Round(100*time.Microsecond), err, second.Round(100*time.Microsecond), again, udp, d.broken.Load(), d.tell("cpu"))
			if err != nil || again != nil || udp != nil || d.broken.Load() {
				t.Error("something does not work")
			}
		})
	}
}
