package minibox_test

import (
	"context"
	"encoding/binary"
	"errors"
	"io"
	"net"
	"net/netip"
	"strings"
	"sync"
	"testing"
	"time"

	minibox "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
)

// Smart-routing accuracy (item 4 of the 12-21 16:25 task list), counted the way the night checks count it:
// for every synthetic request, separately, whether a rule decided it (by its name, or by this engine's DNS
// answer), which exit was really dialed, whether a round trip through that exit succeeded, whether only the
// address was known (unknown), and whether it failed (error, a refused nameless QUIC flow included). Google,
// YouTube, ChatGPT, domestic sites, a shared CDN address, unknown names, IPv6, an app's own encrypted DNS, and
// TCP/UDP consistency for one resolved name, under both smart policies. Fake exits echo; nothing leaves memory.
// These are requests, not apps: which app inside a container sent one is not known and not claimed.

const (
	accProxyResolver  = "192.0.2.53:53"
	accDirectResolver = "192.0.2.54:53"
)

type accExits struct {
	mu      sync.Mutex
	dialed  []string // "proxy|direct network address"
	answers map[string]netip.Addr
}

func (x *accExits) dial(exit string) minibox.DialFunc {
	return func(_ context.Context, network, address string) (net.Conn, error) {
		x.mu.Lock()
		if address != accProxyResolver && address != accDirectResolver {
			x.dialed = append(x.dialed, exit+" "+network+" "+address)
		}
		x.mu.Unlock()
		client, server := net.Pipe()
		if address == accProxyResolver || address == accDirectResolver {
			go x.serveDNS(server)
		} else {
			go func() { _, _ = io.Copy(server, server); _ = server.Close() }()
		}
		return client, nil
	}
}

func (x *accExits) last() string {
	x.mu.Lock()
	defer x.mu.Unlock()
	if len(x.dialed) == 0 {
		return ""
	}
	return x.dialed[len(x.dialed)-1]
}

func (x *accExits) serveDNS(c net.Conn) {
	defer c.Close()
	var size [2]byte
	if _, err := io.ReadFull(c, size[:]); err != nil {
		return
	}
	q := make([]byte, binary.BigEndian.Uint16(size[:]))
	if _, err := io.ReadFull(c, q); err != nil {
		return
	}
	var labels []string
	for off := 12; off < len(q) && q[off] != 0; off += 1 + int(q[off]) {
		labels = append(labels, string(q[off+1:off+1+int(q[off])]))
	}
	x.mu.Lock()
	ip := x.answers[strings.Join(labels, ".")]
	x.mu.Unlock()
	a := append([]byte(nil), q...)
	a[2], a[3], a[6], a[7] = a[2]|0x80, 0x80, 0, 1
	a = append(a, 0xc0, 12, 0, 1, 0, 1, 0, 0, 1, 0x2c, 0, 4)
	v4 := ip.As4()
	a = append(a, v4[:]...)
	_, _ = c.Write(append(binary.BigEndian.AppendUint16(nil, uint16(len(a))), a...))
}

func accQuery(name string) []byte {
	m := []byte{0, 42, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0}
	for _, label := range strings.Split(name, ".") {
		m = append(m, byte(len(label)))
		m = append(m, label...)
	}
	return append(m, 0, 0, 1, 0, 1)
}

// accRules: private and domestic ranges direct, services through the node, domestic names direct. The
// synthetic "domestic" range 203.0.113.0/25 also holds the shared CDN address.
func accRules() []policy.Rule {
	return []policy.Rule{
		{Action: policy.Direct, CIDRs: []string{"10.0.0.0/8", "192.168.0.0/16", "fc00::/7"}},
		{Action: policy.Proxy, Suffixes: []string{"google.com", "googleapis.com", "youtube.com", "googlevideo.com",
			"chatgpt.com", "openai.com", "oaistatic.com"}},
		{Action: policy.Direct, Suffixes: []string{"bilibili.com", "qq.com", "baidu.com"}},
		{Action: policy.Direct, CIDRs: []string{"203.0.113.0/25"}},
	}
}

type accRequest struct {
	label   string
	network string
	addr    string
	name    string
	exit    string // "proxy", "direct" or "" (refused)
	origin  minibox.Origin
	mustUse string // "proxy" when the request must never go direct
}

type accTally struct{ hit, unknown, dialedProxy, dialedDirect, success, failed, wrong int }

func TestSmartRoutingAccuracyCountedApart(t *testing.T) {
	for _, policyName := range []string{"overseas_proxy", "designated_only"} {
		t.Run(policyName, func(t *testing.T) {
			fallback := policy.Proxy
			if policyName == "designated_only" {
				fallback = policy.Direct
			}
			x := &accExits{answers: map[string]netip.Addr{
				"rr1.googlevideo.com": netip.MustParseAddr("198.51.100.40"),
				"cdn.chatgpt.com":     netip.MustParseAddr("203.0.113.10"),
			}}
			var mu sync.Mutex
			var decisions []minibox.Decision
			e, err := minibox.Open(minibox.Config{
				Default: fallback, Rules: accRules(), BlockUnnamedDirectQUIC: fallback == policy.Direct,
				ProxyDNS: netip.MustParseAddrPort(accProxyResolver), DirectDNS: netip.MustParseAddrPort(accDirectResolver),
				Observe: func(d minibox.Decision) {
					mu.Lock()
					decisions = append(decisions, d)
					mu.Unlock()
				},
			}, minibox.Outbounds{Proxy: x.dial("proxy"), Direct: x.dial("direct")})
			if err != nil {
				t.Fatal(err)
			}
			defer e.Close()
			if err := e.UpdateNetwork("1/WIFI/wlan0", true); err != nil {
				t.Fatal(err)
			}
			// The engine's own DNS: proxied names keep their answers on the node.
			for _, name := range []string{"rr1.googlevideo.com", "cdn.chatgpt.com"} {
				if _, err := e.ExchangeDNS(context.Background(), accQuery(name)); err != nil {
					t.Fatalf("resolve %s: %v", name, err)
				}
			}
			fb := "proxy"
			if fallback == policy.Direct {
				fb = "direct"
			}
			quic := "direct"
			if fallback == policy.Direct {
				quic = "" // refused: the client falls back to a stream whose name is visible
			}
			// Where the fallback is the node, a nameless flow to an unlisted address goes there by its address
			// alone; where it is direct, this engine's answer for the proxied name keeps it on the node.
			keptOrAddress := minibox.OriginAddress
			if fallback == policy.Direct {
				keptOrAddress = minibox.OriginDNS
			}
			requests := []accRequest{
				{"Google", "tcp", "142.250.0.10:443", "www.google.com", "proxy", minibox.OriginRequest, "proxy"},
				{"YouTube", "tcp", "142.250.0.11:443", "www.youtube.com", "proxy", minibox.OriginRequest, "proxy"},
				{"ChatGPT", "tcp", "104.18.0.10:443", "chatgpt.com", "proxy", minibox.OriginRequest, "proxy"},
				{"ChatGPT on a domestic-range CDN address", "tcp", "203.0.113.10:443", "cdn.chatgpt.com", "proxy", minibox.OriginRequest, "proxy"},
				{"domestic site", "tcp", "203.0.113.20:443", "www.bilibili.com", "direct", minibox.OriginRequest, ""},
				{"domestic site on the shared CDN address", "tcp", "203.0.113.10:443", "static.qq.com", "direct", minibox.OriginRequest, ""},
				{"nameless flow to the shared CDN address", "tcp", "203.0.113.10:443", "", "proxy", minibox.OriginDNS, "proxy"},
				{"unknown name", "tcp", "198.51.100.77:443", "unknown.example.test", fb, minibox.OriginRequest, ""},
				{"IPv6 named", "tcp", "[2001:db8::11]:443", "www.youtube.com", "proxy", minibox.OriginRequest, "proxy"},
				{"IPv6 nameless", "tcp", "[2001:db8::12]:443", "", fb, minibox.OriginAddress, ""},
				{"app's own DoH, named", "tcp", "1.1.1.1:443", "cloudflare-dns.com", fb, minibox.OriginRequest, ""},
				{"app's own DoT, nameless", "tcp", "8.8.8.8:853", "", fb, minibox.OriginAddress, ""},
				{"resolved name over TCP", "tcp", "198.51.100.40:443", "rr1.googlevideo.com", "proxy", minibox.OriginRequest, "proxy"},
				{"same name over UDP (QUIC, nameless)", "udp", "198.51.100.40:443", "", "proxy", keptOrAddress, "proxy"},
				{"nameless QUIC to a domestic address", "udp", "203.0.113.30:443", "", quic, minibox.OriginAddress, ""},
				{"private address", "tcp", "192.168.1.10:8080", "", "direct", minibox.OriginAddress, ""},
			}
			var got accTally
			for _, r := range requests {
				before := x.last()
				mu.Lock()
				seen := len(decisions)
				mu.Unlock()
				c, err := e.DialFlow(context.Background(), r.network, netip.MustParseAddrPort(r.addr), r.name)
				mu.Lock()
				if len(decisions) != seen+1 {
					mu.Unlock()
					t.Fatalf("%s: %d decisions", r.label, len(decisions)-seen)
				}
				d := decisions[seen]
				mu.Unlock()
				if d.Origin == minibox.OriginAddress {
					got.unknown++
				} else {
					got.hit++
				}
				if d.Origin != r.origin {
					t.Errorf("%s: decided by %s, want %s", r.label, d.Origin, r.origin)
				}
				if err != nil {
					got.failed++
					if r.exit != "" || !errors.Is(err, minibox.ErrBlocked) {
						t.Errorf("%s: %v", r.label, err)
					}
					continue
				}
				dialed := x.last()
				if dialed == before {
					t.Fatalf("%s: nothing dialed", r.label)
				}
				exit := strings.SplitN(dialed, " ", 2)[0]
				if exit == "proxy" {
					got.dialedProxy++
				} else {
					got.dialedDirect++
				}
				if exit != r.exit {
					t.Errorf("%s: left through %s, want %s", r.label, exit, r.exit)
				}
				if r.mustUse == "proxy" && exit != "proxy" {
					got.wrong++
				}
				_ = c.SetDeadline(time.Now().Add(2 * time.Second))
				reply := make([]byte, 4)
				if _, err := c.Write([]byte("ping")); err == nil {
					if _, err := io.ReadFull(c, reply); err == nil && string(reply) == "ping" {
						got.success++
					}
				}
				_ = c.Close()
			}

			unknown, wantProxy, wantDirect := 0, 0, 0
			for _, r := range requests {
				if r.origin == minibox.OriginAddress {
					unknown++
				}
				switch r.exit {
				case "proxy":
					wantProxy++
				case "direct":
					wantDirect++
				}
			}
			failed := len(requests) - wantProxy - wantDirect
			want := accTally{hit: len(requests) - unknown, unknown: unknown, dialedProxy: wantProxy, dialedDirect: wantDirect,
				success: wantProxy + wantDirect, failed: failed}
			if got != want {
				t.Fatalf("counts %+v, want %+v", got, want)
			}
			if got.wrong != 0 {
				t.Fatalf("%d requests that must use the node went direct", got.wrong)
			}
		})
	}
}
