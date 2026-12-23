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

// Several exits in one engine: the primary node (A), another node (B, tag proxy-x1) and direct, each a
// local recorder of what was really dialed. A service assigned to B leaves through B and its names resolve
// through B; the primary's services through A; domestic names direct; a nameless flow to an address follows
// the exit of the name this engine last resolved there. B failing never moves its traffic to A or direct;
// a rule naming an exit the engine was not given refuses the configuration; a network change retires and
// cancels the flows of every exit. Synthetic names and addresses; in-memory pipes only.

const exitsResolver = "192.0.2.53:53"

type exitsRecorder struct {
	mu      sync.Mutex
	dials   map[string][]string // exit → "network address" in dial order
	down    map[string]bool
	stall   map[string]bool
	answers map[string]netip.Addr // name → the address every resolver answers with
	open    []net.Conn
}

func newExitsRecorder() *exitsRecorder {
	return &exitsRecorder{dials: map[string][]string{}, down: map[string]bool{}, stall: map[string]bool{}, answers: map[string]netip.Addr{}}
}

func (r *exitsRecorder) dial(exit string) minibox.DialFunc {
	return func(ctx context.Context, network, address string) (net.Conn, error) {
		r.mu.Lock()
		r.dials[exit] = append(r.dials[exit], network+" "+address)
		down, stall := r.down[exit], r.stall[exit]
		r.mu.Unlock()
		if down {
			return nil, errors.New("exit unreachable")
		}
		if stall {
			<-ctx.Done()
			return nil, ctx.Err()
		}
		client, server := net.Pipe()
		r.mu.Lock()
		r.open = append(r.open, server)
		r.mu.Unlock()
		if address == exitsResolver {
			go r.serveDNS(server)
		} else {
			go func() { _, _ = io.Copy(io.Discard, server); _ = server.Close() }()
		}
		return client, nil
	}
}

func (r *exitsRecorder) seen(exit string) []string {
	r.mu.Lock()
	defer r.mu.Unlock()
	return append([]string(nil), r.dials[exit]...)
}

// serveDNS answers one DNS-over-TCP query with the configured address (TTL 300).
func (r *exitsRecorder) serveDNS(c net.Conn) {
	defer c.Close()
	var size [2]byte
	if _, err := io.ReadFull(c, size[:]); err != nil {
		return
	}
	q := make([]byte, binary.BigEndian.Uint16(size[:]))
	if _, err := io.ReadFull(c, q); err != nil {
		return
	}
	r.mu.Lock()
	ip := r.answers[exitsQuestion(q)]
	r.mu.Unlock()
	a := append([]byte(nil), q...)
	a[2], a[3], a[6], a[7] = a[2]|0x80, 0x80, 0, 1
	a = append(a, 0xc0, 12, 0, 1, 0, 1, 0, 0, 1, 0x2c, 0, 4)
	v4 := ip.As4()
	a = append(a, v4[:]...)
	_, _ = c.Write(append(binary.BigEndian.AppendUint16(nil, uint16(len(a))), a...))
}

func exitsQuery(id uint16, name string) []byte {
	m := []byte{byte(id >> 8), byte(id), 1, 0, 0, 1, 0, 0, 0, 0, 0, 0}
	for _, label := range strings.Split(name, ".") {
		m = append(m, byte(len(label)))
		m = append(m, label...)
	}
	return append(m, 0, 0, 1, 0, 1)
}

func exitsQuestion(q []byte) string {
	var labels []string
	for off := 12; off < len(q) && q[off] != 0; off += 1 + int(q[off]) {
		labels = append(labels, string(q[off+1:off+1+int(q[off])]))
	}
	return strings.Join(labels, ".")
}

func exitsRules() []policy.Rule {
	return []policy.Rule{
		{Action: policy.Direct, Domains: []string{"bank.example.test"}},
		{Action: policy.Proxy, Suffixes: []string{"google.com"}},
		{Action: policy.Proxy, Outbound: "proxy-x1", Suffixes: []string{"youtube.com", "googlevideo.com"}},
		{Action: policy.Proxy, Outbound: "proxy-x1", Domains: []string{"bank.example.test"}},
		{Action: policy.Direct, Suffixes: []string{"bilibili.com"}},
	}
}

func exitsEngine(t *testing.T, r *exitsRecorder, observe func(minibox.Decision)) *minibox.Engine {
	t.Helper()
	return exitsEngineAfter(t, r, observe, nil)
}

// exitsEngineAfter takes the place of the engine that had addresses.
func exitsEngineAfter(t *testing.T, r *exitsRecorder, observe func(minibox.Decision), addresses *minibox.Addresses) *minibox.Engine {
	t.Helper()
	e, err := minibox.Open(minibox.Config{
		Default: policy.Direct, Rules: exitsRules(), Observe: observe, Addresses: addresses,
		ProxyDNS: netip.MustParseAddrPort(exitsResolver), DirectDNS: netip.MustParseAddrPort("192.0.2.54:53"),
	}, minibox.Outbounds{
		Proxy: r.dial("A"), Direct: r.dial("direct"), Extra: map[string]minibox.DialFunc{"proxy-x1": r.dial("B")},
	})
	if err != nil {
		t.Fatal(err)
	}
	t.Cleanup(func() { _ = e.Close() })
	if err := e.UpdateNetwork("1/WIFI/wlan0", true); err != nil {
		t.Fatal(err)
	}
	return e
}

func exitsDial(t *testing.T, e *minibox.Engine, addr, name string) {
	t.Helper()
	c, err := e.DialFlow(context.Background(), "tcp", netip.MustParseAddrPort(addr), name)
	if err != nil {
		t.Fatalf("%s %s: %v", addr, name, err)
	}
	_ = c.Close()
}

func exitsLast(t *testing.T, r *exitsRecorder, exit, want string) {
	t.Helper()
	got := r.seen(exit)
	if len(got) == 0 || got[len(got)-1] != want {
		t.Fatalf("%s dialed %v, want last %q", exit, got, want)
	}
}

func TestEngineRoutesEachServiceThroughItsOwnExit(t *testing.T) {
	r := newExitsRecorder()
	var mu sync.Mutex
	var decisions []minibox.Decision
	e := exitsEngine(t, r, func(d minibox.Decision) {
		mu.Lock()
		decisions = append(decisions, d)
		mu.Unlock()
	})

	// One shared address, four names: each leaves through its own exit.
	exitsDial(t, e, "203.0.113.80:443", "www.google.com")
	exitsLast(t, r, "A", "tcp 203.0.113.80:443")
	exitsDial(t, e, "203.0.113.80:443", "www.youtube.com")
	exitsLast(t, r, "B", "tcp 203.0.113.80:443")
	exitsDial(t, e, "203.0.113.80:443", "www.bilibili.com")
	exitsLast(t, r, "direct", "tcp 203.0.113.80:443")
	// A direct exception listed before B's rule for the same name wins, as in sing-box's rule order.
	exitsDial(t, e, "203.0.113.81:443", "bank.example.test")
	exitsLast(t, r, "direct", "tcp 203.0.113.81:443")

	// B's names resolve through B; a nameless flow to that answer follows B. A later answer for a primary
	// name moves the address to A: the newest answer decides.
	r.mu.Lock()
	r.answers["rr1.googlevideo.com"] = netip.MustParseAddr("203.0.113.90")
	r.answers["www.google.com"] = netip.MustParseAddr("203.0.113.90")
	r.mu.Unlock()
	if _, err := e.ExchangeDNS(context.Background(), exitsQuery(7, "rr1.googlevideo.com")); err != nil {
		t.Fatal(err)
	}
	exitsLast(t, r, "B", "tcp "+exitsResolver)
	before := len(r.seen("A"))
	exitsDial(t, e, "203.0.113.90:443", "")
	exitsLast(t, r, "B", "tcp 203.0.113.90:443")
	if _, err := e.ExchangeDNS(context.Background(), exitsQuery(8, "www.google.com")); err != nil {
		t.Fatal(err)
	}
	exitsLast(t, r, "A", "tcp "+exitsResolver)
	exitsDial(t, e, "203.0.113.90:443", "")
	exitsLast(t, r, "A", "tcp 203.0.113.90:443")
	if len(r.seen("A")) != before+2 {
		t.Fatalf("A dialed %v", r.seen("A")[before:])
	}

	mu.Lock()
	var kept []minibox.Decision
	for _, d := range decisions {
		if d.Kept {
			kept = append(kept, d)
		}
	}
	mu.Unlock()
	if len(kept) != 2 || kept[0].Outbound != "proxy-x1" || kept[1].Outbound != "" || kept[0].Origin != minibox.OriginDNS {
		t.Fatalf("kept decisions %+v", kept)
	}
}

func TestEngineNeverMovesAnExitsTraffic(t *testing.T) {
	r := newExitsRecorder()
	e := exitsEngine(t, r, nil)
	r.mu.Lock()
	r.down["B"] = true
	r.mu.Unlock()
	if c, err := e.DialFlow(context.Background(), "tcp", netip.MustParseAddrPort("203.0.113.80:443"), "www.youtube.com"); err == nil {
		_ = c.Close()
		t.Fatal("a flow for B connected while B was down")
	}
	if _, err := e.ExchangeDNS(context.Background(), exitsQuery(9, "www.youtube.com")); err == nil {
		t.Fatal("B's name resolved while B was down")
	}
	if len(r.seen("A")) != 0 || len(r.seen("direct")) != 0 {
		t.Fatalf("B's traffic moved: A %v, direct %v", r.seen("A"), r.seen("direct"))
	}

	// A rule naming an exit the engine was not given, or an exit on a direct rule, refuses the engine.
	for _, rules := range [][]policy.Rule{
		{{Action: policy.Proxy, Outbound: "proxy-x2", Suffixes: []string{"openai.com"}}},
		{{Action: policy.Direct, Outbound: "proxy-x1", Suffixes: []string{"openai.com"}}},
	} {
		if _, err := minibox.Open(minibox.Config{Default: policy.Proxy, Rules: rules}, minibox.Outbounds{
			Proxy: r.dial("A"), Direct: r.dial("direct"), Extra: map[string]minibox.DialFunc{"proxy-x1": r.dial("B")},
		}); !errors.Is(err, minibox.ErrConfig) {
			t.Fatalf("%+v: %v", rules, err)
		}
	}
}

func TestEngineRetiresEveryExitOnANetworkChange(t *testing.T) {
	r := newExitsRecorder()
	e := exitsEngine(t, r, nil)
	ctx := context.Background()
	var flows []net.Conn
	for _, name := range []string{"www.google.com", "www.youtube.com"} {
		c, err := e.DialFlow(ctx, "tcp", netip.MustParseAddrPort("203.0.113.80:443"), name)
		if err != nil {
			t.Fatal(err)
		}
		flows = append(flows, c)
	}
	r.mu.Lock()
	r.stall["B"] = true
	r.mu.Unlock()
	pending := make(chan error, 1)
	go func() {
		c, err := e.DialFlow(ctx, "tcp", netip.MustParseAddrPort("203.0.113.82:443"), "m.youtube.com")
		if c != nil {
			_ = c.Close()
		}
		pending <- err
	}()
	deadline := time.Now().Add(3 * time.Second)
	for len(r.seen("B")) < 2 {
		if time.Now().After(deadline) {
			t.Fatal("the pending dial on B never started")
		}
		time.Sleep(5 * time.Millisecond)
	}
	if err := e.UpdateNetwork("2/CELLULAR/rmnet0", true); err != nil {
		t.Fatal(err)
	}
	select {
	case err := <-pending:
		if err == nil {
			t.Fatal("a dial begun on the old network was admitted on the new one")
		}
	case <-time.After(3 * time.Second):
		t.Fatal("the pending dial on B was not cancelled")
	}
	for i, c := range flows {
		_ = c.SetReadDeadline(time.Now().Add(time.Second))
		if _, err := c.Read(make([]byte, 1)); err == nil {
			t.Fatalf("flow %d survived the network change", i)
		}
	}
	if s := e.Stats(); s.Active != 0 || s.Pending != 0 {
		t.Fatalf("after the change: %+v", s)
	}
	r.mu.Lock()
	r.stall["B"] = false
	r.mu.Unlock()
	exitsDial(t, e, "203.0.113.80:443", "www.youtube.com")
	exitsLast(t, r, "B", "tcp 203.0.113.80:443")
}
