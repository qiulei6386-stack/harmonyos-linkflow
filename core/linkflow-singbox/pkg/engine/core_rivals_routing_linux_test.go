//go:build singbox && linux

package engine

import (
	"cmp"
	"crypto/tls"
	"encoding/json"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"os"
	"path/filepath"
	"strings"
	"sync"
	"syscall"
	"testing"
	"time"

	mdns "github.com/miekg/dns"
	M "github.com/sagernet/sing/common/metadata"
)

// Where each core sends real sites, in the whole way of an application: it asks for the name, connects to what it is told
// and says the name in its TLS greeting, all through the TUN. The resolvers say what public ones have said about the site:
// the one behind the node what it tells a visitor from abroad, or one from China if the question says that the visitor is
// there, and the domestic one what it tells a visitor from China.
//
// LINKFLOW_SITES is the sample, LINKFLOW_SITES_OUT the file for what has happened to each name.
func TestRivalRouting(t *testing.T) {
	file, out := os.Getenv("LINKFLOW_SITES"), os.Getenv("LINKFLOW_SITES_OUT")
	if file == "" {
		t.Skip("a measurement: set LINKFLOW_SITES")
	}
	core := os.Getenv("LINKFLOW_RIVALS_ONLY")
	var sample struct {
		Names map[string]struct {
			Kind              string
			Abroad, Home, Ali []string
		}
		Zones map[string][2]string
	}
	raw, err := os.ReadFile(file)
	if err == nil {
		err = json.Unmarshal(raw, &sample)
	}
	if err != nil {
		t.Fatal(err)
	}
	type outcome struct {
		Kind       string
		Exit       string // direct, or node
		To         string // the address or name that was asked for there
		Told       string // what the application was told
		AskedHome  int    // by the domestic resolver
		AskedNode  int    // by the one behind the node
		Took       int    // milliseconds to the answer
		Impossible string `json:",omitempty"`
	}
	const probe = "ready.invalid"
	var mu sync.Mutex
	carries := false // a connection for the probe has arrived
	seen := map[string]*outcome{}
	for name, s := range sample.Names {
		seen[name] = &outcome{Kind: s.Kind}
	}
	answer := func(q *mdns.Msg, atHome bool) *mdns.Msg {
		reply := new(mdns.Msg).SetReply(q)
		name := strings.ToLower(strings.TrimSuffix(q.Question[0].Name, "."))
		view := atHome
		if e := q.IsEdns0(); e != nil {
			for _, o := range e.Option {
				if net, ok := o.(*mdns.EDNS0_SUBNET); ok && net.Address.String() == "202.96.209.0" {
					view = true
				}
			}
		}
		if o := seen[name]; o != nil && q.Question[0].Qtype != mdns.TypeSOA {
			mu.Lock()
			if atHome {
				o.AskedHome++
			} else {
				o.AskedNode++
			}
			mu.Unlock()
		}
		if q.Question[0].Qtype == mdns.TypeSOA {
			if z, ok := sample.Zones[name]; ok {
				rr, _ := mdns.NewRR(fmt.Sprintf("%s. 300 IN SOA %s. host.%s. 1 2 3 4 5", z[0], z[1], z[0]))
				reply.Ns = append(reply.Ns, rr)
			}
			return reply
		}
		s, ok := sample.Names[name]
		if !ok {
			reply.Rcode = mdns.RcodeNameError
			return reply
		}
		if q.Question[0].Qtype != mdns.TypeA {
			return reply
		}
		leads := s.Abroad
		if view {
			leads = s.Home
		}
		if atHome && len(s.Ali) > 0 {
			leads = s.Ali
		}
		for _, to := range leads {
			kind := "CNAME"
			if _, err := netip.ParseAddr(to); err == nil {
				kind = "A"
			} else {
				to += "."
			}
			rr, err := mdns.NewRR(fmt.Sprintf("%s. 300 IN %s %s", name, kind, to))
			if err != nil {
				t.Error(err)
				continue
			}
			reply.Answer = append(reply.Answer, rr)
			if kind == "CNAME" {
				name = strings.TrimSuffix(to, ".")
			}
		}
		return reply
	}
	handler := func(atHome bool) mdns.HandlerFunc {
		return func(w mdns.ResponseWriter, q *mdns.Msg) { _ = w.WriteMsg(answer(q, atHome)) }
	}
	arrived := func(c net.Conn, exit, to string) {
		defer c.Close()
		_ = c.SetDeadline(time.Now().Add(5 * time.Second))
		_ = tls.Server(c, &tls.Config{GetConfigForClient: func(h *tls.ClientHelloInfo) (*tls.Config, error) {
			// Record the exit before sending the alert that wakes up visit.
			// Otherwise a fast client can report "nowhere" for a real arrival.
			mu.Lock()
			defer mu.Unlock()
			if o := seen[h.ServerName]; o != nil {
				o.Exit, o.To = exit, to
			}
			carries = carries || h.ServerName == probe
			return nil, errors.New("that is all")
		}}).Handshake()
	}
	var overHTTPS func(net.Conn)
	var resolver tls.Certificate
	elsewhere = func(c net.Conn, to M.Socksaddr) {
		switch to.String() {
		case "8.8.8.8:853":
			_ = (&mdns.Server{Handler: handler(false), Listener: &oneConn{Conn: tls.Server(c, &tls.Config{Certificates: []tls.Certificate{resolver}})}}).ActivateAndServe()
		case "8.8.8.8:443":
			overHTTPS(c)
		default:
			arrived(c, "node", to.String())
		}
	}
	rules, err := filepath.Abs(bundledRuleDir)
	if err != nil {
		t.Fatal(err)
	}
	ownDocument = func(core string, n *tcpNode) string {
		resolver = n.resolver
		overHTTPS = serveHTTPSResolver(t, n.resolver, func(q *mdns.Msg) *mdns.Msg { return answer(q, false) })
		if core == "mini-box" {
			raw, err := os.ReadFile(filepath.Join("testdata", "mini_routing", "overseas_files.json"))
			if err != nil {
				t.Fatal(err)
			}
			var plan tree
			if err := json.Unmarshal(raw, &plan); err != nil {
				t.Fatal(err)
			}
			plan["rules"] = plan["rules"].([]any)[4:] // without those that the user of the example has made
			plan["cn_domains_file"], plan["cn_ip_file"] = filepath.Join(rules, "cn_domains.json"), filepath.Join(rules, "cn_ip.json")
			return string(mustJSON(t, tree{"linkflow_core": "mini-box", "protocol": "trojan", "policy": "overseas_proxy", "server": "198.18.0.1", "server_port": n.port,
				"server_name": "tls.example.test", "password": "synthetic password", "dns_ip": "8.8.8.8", "local_dns_ip": "223.5.5.5", "bypass_private": true, "routing": plan,
				"inbounds": []any{tree{"type": "tun", "mtu": 1400, "address": []string{"10.88.0.2/24"}}}}))
		}
		if core != "sing-box" {
			return "{}"
		}
		text := n.documentOf(t, smartDocument, "trojan", n.port, func(o map[string]any) { o["server"] = "198.18.0.1" })
		text = strings.NewReplacer(`"proxy_node_1"`, `"proxy"`, `"dns_node_1"`, `"dns-remote"`).Replace(text)
		var d tree
		if err := json.Unmarshal([]byte(text), &d); err != nil {
			t.Fatal(err)
		}
		once := func(list []any, key string) (out []any) { // the second exit is the first one now
			have := map[any]bool{}
			for _, o := range list {
				if tag := o.(tree)[key]; !have[tag] {
					have[tag] = true
					out = append(out, o)
				}
			}
			return out
		}
		d["outbounds"] = once(d["outbounds"].([]any), "tag")
		names := d["dns"].(tree)
		names["servers"] = once(names["servers"].([]any), "tag")
		for _, s := range d["route"].(tree)["rule_set"].([]any) {
			s := s.(tree)
			if file := map[any]string{"lf-cn-domains": "cn_domains.json", "lf-cn-ip": "cn_ip.json"}[s["tag"]]; file != "" {
				s["type"], s["format"], s["path"] = "local", "source", filepath.Join(rules, file)
				delete(s, "rules")
			}
		}
		return string(mustJSON(t, d))
	}
	m := openMemoryCore(t, core, nil)
	runIP(t, "addr", "replace", "223.5.5.5/32", "dev", "lo")
	home, err := net.ListenPacket("udp4", "223.5.5.5:53")
	if err != nil {
		t.Fatal(err)
	}
	homeTCP, err := net.Listen("tcp4", "223.5.5.5:53")
	if err != nil {
		t.Fatal(err)
	}
	for _, s := range []*mdns.Server{{PacketConn: home, Handler: handler(true)}, {Listener: homeTCP, Handler: handler(true)}} {
		go s.ActivateAndServe()
		defer s.Shutdown()
	}
	direct, err := net.Listen("tcp4", "0.0.0.0:443")
	if err != nil {
		t.Fatal(err)
	}
	defer direct.Close()
	go func() {
		for {
			c, err := direct.Accept()
			if err != nil {
				return
			}
			go arrived(c, "direct", c.LocalAddr().String())
		}
	}()
	// Every address in the world is on this computer, but not for the applications: they are bound to the TUN.
	runIP(t, "route", "replace", "local", "0.0.0.0/0", "dev", "lo", "table", "main", "metric", "10")
	world := func() {
		for name, value := range map[string]string{"all/rp_filter": "0", "lf-test0/rp_filter": "0", "lf-test0/accept_local": "1"} {
			if err := os.WriteFile("/proc/sys/net/ipv4/conf/"+name, []byte(value), 0); err != nil {
				t.Fatal(err)
			}
		}
		runIP(t, "route", "replace", "default", "dev", "lf-test0", "metric", "100")
	}
	if rivals[core].program == "" {
		world()
		m.tell("start")
	} else {
		m.tell("start only")
		world()
	}
	bound := &net.Dialer{Timeout: 5 * time.Second, Control: func(_, _ string, c syscall.RawConn) error {
		var failed error
		err := c.Control(func(fd uintptr) { failed = syscall.BindToDevice(int(fd), "lf-test0") })
		return errors.Join(err, failed)
	}}
	visit := func(name string) (impossible string) {
		o := seen[name]
		client := &mdns.Client{Timeout: 6 * time.Second, Dialer: bound}
		began := time.Now()
		reply, _, err := client.Exchange(new(mdns.Msg).SetQuestion(mdns.Fqdn(name), mdns.TypeA), "8.8.4.4:53")
		if err != nil {
			return "no answer: " + err.Error()
		}
		took := int(time.Since(began).Milliseconds())
		address := ""
		for _, rr := range reply.Answer {
			if a, ok := rr.(*mdns.A); ok && address == "" {
				address = a.A.String()
			}
		}
		mu.Lock()
		o.Told, o.Took = address, took
		mu.Unlock()
		if address == "" {
			return "no address: " + mdns.RcodeToString[reply.Rcode]
		}
		c, err := bound.Dial("tcp4", address+":443")
		if err != nil {
			return "no connection: " + err.Error()
		}
		defer c.Close()
		_ = c.SetDeadline(time.Now().Add(6 * time.Second))
		_ = tls.Client(c, &tls.Config{ServerName: name, InsecureSkipVerify: true}).Handshake()
		mu.Lock()
		defer mu.Unlock()
		if o.Exit == "" {
			return "it arrived nowhere"
		}
		return ""
	}
	for began := time.Now(); ; time.Sleep(100 * time.Millisecond) { // until the core is there
		c := &mdns.Client{Timeout: time.Second, Dialer: bound}
		_, _, err := c.Exchange(new(mdns.Msg).SetQuestion(probe+".", mdns.TypeA), "8.8.4.4:53")
		if err == nil { // mihomo answers questions, and takes connections, a while before it carries any
			var c net.Conn
			if c, err = bound.Dial("tcp4", "203.0.113.200:443"); err == nil {
				_ = c.SetDeadline(time.Now().Add(time.Second))
				_ = tls.Client(c, &tls.Config{ServerName: probe, InsecureSkipVerify: true}).Handshake()
				c.Close()
			}
		}
		mu.Lock()
		ready := carries
		mu.Unlock()
		if ready {
			break
		}
		if time.Since(began) > 15*time.Second {
			t.Fatal("it carries nothing: ", err)
		}
	}
	places := make(chan struct{}, 8)
	var all sync.WaitGroup
	for name := range sample.Names {
		places <- struct{}{}
		all.Go(func() {
			defer func() { <-places }()
			why := visit(name)
			mu.Lock()
			seen[name].Impossible = why
			mu.Unlock()
		})
	}
	all.Wait()
	// A timed out visit can still have a late resolver or TLS callback.
	mu.Lock()
	snapshot := make(map[string]outcome, len(seen))
	for name, o := range seen {
		snapshot[name] = *o
	}
	mu.Unlock()
	sum := map[string]int{}
	for _, o := range snapshot {
		sum[o.Kind+" "+cmp.Or(o.Exit, "nowhere")]++
		if o.AskedHome > 0 {
			sum[o.Kind+" told home"]++
		}
	}
	fmt.Printf("=%-18s %v\n", core, sum)
	text, err := json.MarshalIndent(snapshot, "", " ")
	if err != nil {
		t.Fatal(err)
	}
	if err := os.WriteFile(out, text, 0o600); err != nil {
		t.Fatal(err)
	}
}

// The usual rules of both projects: the lists of domestic and of foreign names, then the addresses, and the node for what is
// left. The lists are those that Xray ships.
func mihomoRouting(port int, names tree) tree {
	c := mihomoConfig("trojan", port, tree{"geodata-mode": true})
	c["dns"] = tree{"enable": true, "ipv6": false, "enhanced-mode": "fake-ip", "fake-ip-range": "10.99.0.1/16", "use-system-hosts": false,
		"default-nameserver": []string{"223.5.5.5"}, "proxy-server-nameserver": []string{"223.5.5.5"}}
	for k, v := range names {
		c["dns"].(tree)[k] = v
	}
	c["rules"] = []string{"GEOIP,lan,DIRECT,no-resolve", "GEOSITE,github,node", "GEOSITE,twitter,node", "GEOSITE,youtube,node", "GEOSITE,google,node", "GEOSITE,telegram,node",
		"GEOSITE,netflix,node", "GEOSITE,CN,DIRECT", "GEOSITE,geolocation-!cn,node", "GEOIP,CN,DIRECT", "MATCH,node"}
	return c
}

func xrayRouting(port int, servers []any) tree {
	c := xrayConfig("trojan", port, tree{}, 0)
	c["dns"].(tree)["servers"] = servers
	tun := c["inbounds"].([]any)[0].(tree)
	tun["sniffing"] = tree{"enabled": true, "destOverride": []string{"http", "tls", "quic"}}
	c["routing"] = tree{"domainStrategy": "IPIfNonMatch", "rules": []any{
		tree{"type": "field", "inboundTag": []string{"tun"}, "port": "53", "outboundTag": "dns-out"},
		tree{"type": "field", "inboundTag": []string{"dns-in"}, "ip": []string{"223.5.5.5"}, "outboundTag": "direct"},
		tree{"type": "field", "inboundTag": []string{"dns-in"}, "outboundTag": "resolver"},
		tree{"type": "field", "domain": []string{"geosite:cn"}, "outboundTag": "direct"},
		tree{"type": "field", "domain": []string{"geosite:geolocation-!cn"}, "outboundTag": "node"},
		tree{"type": "field", "ip": []string{"geoip:cn", "geoip:private"}, "outboundTag": "direct"}}} // the first outbound, the node, is for what is left: a rule for it would end the search before the addresses
	return c
}

func init() {
	const abroad, home = "h2c://8.8.8.8:443/dns-query", "223.5.5.5"
	mihomo := func(names tree) rival {
		return rival{"mihomo/mihomo", []string{"-d", ".", "-f", "config.json"}, func(_ string, port int) tree { return mihomoRouting(port, names) }}
	}
	xray := func(servers ...any) rival {
		return rival{"xray/xray", []string{"run", "-c", "config.json"}, func(_ string, port int) tree { return xrayRouting(port, servers) }}
	}
	// As in the example of each project's documents.
	rivals["mihomo-usual"] = mihomo(tree{"nameserver": []string{home}})
	rivals["xray-usual"] = xray(tree{"address": abroad, "domains": []string{"geosite:geolocation-!cn"}}, tree{"address": home, "domains": []string{"geosite:cn"}, "expectIPs": []string{"geoip:cn"}})
	// The domestic resolver hears nothing but the names on the domestic list, as with our cores.
	atHome := tree{"geosite:cn": []string{home}}
	rivals["mihomo-private"] = mihomo(tree{"nameserver": []string{"tls://8.8.8.8:853#node"}, "nameserver-policy": atHome})
	// The same, and the resolver behind the node takes everybody for a visitor from China.
	rivals["mihomo-private-home-view"] = mihomo(tree{"nameserver": []string{"tls://8.8.8.8:853#node&ecs=202.96.209.0/24"}, "nameserver-policy": atHome})
	rivals["xray-private-home-view"] = xray(tree{"address": abroad, "clientIP": "202.96.209.0"}, tree{"address": home, "domains": []string{"geosite:cn"}, "expectIPs": []string{"geoip:cn"}, "skipFallback": true})
	// Everything on no list is asked for at home first, as mihomo does it.
	rivals["xray-home-first"] = xray(tree{"address": home}, tree{"address": abroad, "domains": []string{"geosite:geolocation-!cn"}})
}
