//go:build singbox

package engine

import (
	"context"
	"errors"
	"io"
	"net"
	"net/netip"
	"strings"
	"sync"
	"testing"

	minibox "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
)

// The plan of a document with another exit, through miniConfig, the engine and the backend's connection
// tracking: the primary node (A), the other node (B) and direct are local recorders of what was really
// dialed. Each named flow leaves through its own exit; the engine refuses a plan whose exit it was not
// given; B's connections count in the same registry and retire with the network. Synthetic values only.

type exitHostRecorder struct {
	mu    sync.Mutex
	dials map[string][]string
}

func (r *exitHostRecorder) dial(exit string) minibox.DialFunc {
	return func(_ context.Context, network, address string) (net.Conn, error) {
		r.mu.Lock()
		r.dials[exit] = append(r.dials[exit], network+" "+address)
		r.mu.Unlock()
		client, server := net.Pipe()
		go func() { _, _ = io.Copy(io.Discard, server); _ = server.Close() }()
		return client, nil
	}
}

func (r *exitHostRecorder) count(exit string) int {
	r.mu.Lock()
	defer r.mu.Unlock()
	return len(r.dials[exit])
}

func TestMiniExitTagMatchesThePolicy(t *testing.T) {
	for _, tag := range []string{"", "proxy", "direct", "block", "proxy-x1", "x", "1x", "x_1", "X1", "dns-x1",
		strings.Repeat("x", 32), strings.Repeat("x", 33), "a-", "a--b"} {
		if miniExitTag(tag) != policy.ValidOutbound(tag) {
			t.Errorf("%q: host %v, policy %v", tag, miniExitTag(tag), policy.ValidOutbound(tag))
		}
	}
}

func TestMiniPlanExitsRouteThroughTheirOwnNode(t *testing.T) {
	spec, ok := parseMini(exitsDocument("overseas_proxy", exitsPlan, "["+exitsTrojanX1+"]"))
	if !ok {
		t.Fatal("document refused")
	}
	cfg := miniConfig(spec)
	r := &exitHostRecorder{dials: map[string][]string{}}
	m := &miniInstance{registry: NewConnectionRegistry(DefaultHalfCloseLinger)}

	// Without B the plan cannot run: refused, never sent through A or direct instead.
	if _, err := minibox.Open(cfg, minibox.Outbounds{Proxy: m.track(r.dial("A")), Direct: m.track(r.dial("direct"))}); !errors.Is(err, minibox.ErrConfig) {
		t.Fatalf("a plan without its exit: %v", err)
	}

	engine, err := minibox.Open(cfg, minibox.Outbounds{
		Proxy: m.track(r.dial("A")), Direct: m.track(r.dial("direct")),
		Extra: map[string]minibox.DialFunc{spec.Exits[0].Tag: m.track(r.dial("B"))},
	})
	if err != nil {
		t.Fatal(err)
	}
	defer engine.Close()
	if err := engine.UpdateNetwork("1/WIFI/wlan0", true); err != nil {
		t.Fatal(err)
	}
	addr := netip.MustParseAddrPort("203.0.113.80:443")
	var flows []net.Conn
	for _, c := range []struct{ name, exit string }{
		{"www.google.com", "A"}, {"www.youtube.com", "B"}, {"rr1.googlevideo.com", "B"}, {"www.bilibili.com", "direct"},
		{"unlisted.example.test", "A"},
	} {
		before := r.count(c.exit)
		conn, err := engine.DialFlow(context.Background(), "tcp", addr, c.name)
		if err != nil {
			t.Fatalf("%s: %v", c.name, err)
		}
		if r.count(c.exit) != before+1 {
			t.Fatalf("%s did not leave through %s", c.name, c.exit)
		}
		flows = append(flows, conn)
	}
	if active := m.registry.Snapshot().ActiveTotal; active != int64(len(flows)) {
		t.Fatalf("active: %d", active)
	}
	if err := engine.UpdateNetwork("2/CELLULAR/rmnet0", true); err != nil {
		t.Fatal(err)
	}
	if active := m.registry.Snapshot().ActiveTotal; active != 0 {
		t.Fatalf("active after the switch: %d", active)
	}
	for _, c := range flows {
		_ = c.Close()
	}
}
