//go:build singbox

package engine

import (
	"context"
	"fmt"
	"net"
	"sync"
	"testing"
	"time"

	minibox "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
)

// VLESS UDP flows inside the mini-box engine, through the backend's connection tracking: each flow is a
// packet entry of its own; a network switch retires every flow of the old network once (Abort, no close
// alert on the dead path, a datagram already waiting is not delivered), closes every socket and returns
// the lifecycle count to zero; the new network opens new flows on new connections, which a late answer on
// an old connection never reaches. Stand-ins for REALITY and XUDP (mini_vless_udp_test.go); loopback only.
func TestMiniVLESSUDPFlowsRetireWithTheirNetwork(t *testing.T) {
	node := newVLESSNode(t)
	var mu sync.Mutex
	var layers []*vlessLayer
	d := vlessUDPDialer(t, node, func(_ context.Context, raw net.Conn) (net.Conn, error) {
		l := &vlessLayer{Conn: raw}
		mu.Lock()
		layers = append(layers, l)
		mu.Unlock()
		return l, nil
	})
	m := &miniInstance{registry: NewConnectionRegistry(DefaultHalfCloseLinger)}
	engine, err := minibox.Open(minibox.Config{Default: policy.Proxy}, minibox.Outbounds{Proxy: m.track(d.connect)})
	if err != nil {
		t.Fatal(err)
	}
	defer engine.Close()
	if err := engine.UpdateNetwork("1/WIFI/wlan0", true); err != nil {
		t.Fatal(err)
	}

	ctx := context.Background()
	targets := []string{"198.51.100.40:443", "198.51.100.41:3478", "[2001:db8::40]:53"}
	var flows, peers []net.Conn
	for i, target := range targets {
		c, err := engine.DialContext(ctx, "udp", target)
		if err != nil {
			t.Fatalf("%s: %v", target, err)
		}
		peer := node.nextPeer(t)
		if _, err := c.Write([]byte(fmt.Sprintf("q%d", i))); err != nil {
			t.Fatal(err)
		}
		if addr, payload := vlessNodeFrame(t, peer); addr != target || string(payload) != fmt.Sprintf("q%d", i) {
			t.Fatalf("%s: the node got %q for %s", target, payload, addr)
		}
		vlessNodeSend(t, peer, target, []byte(fmt.Sprintf("a%d", i)))
		if got := vlessUDPRead(t, c); string(got) != fmt.Sprintf("a%d", i) {
			t.Fatalf("%s: answer %q", target, got)
		}
		flows, peers = append(flows, c), append(peers, peer)
	}
	if active := m.registry.Snapshot().ActiveTotal; active != int64(len(targets)) {
		t.Fatalf("active before the switch: %d", active)
	}

	vlessNodeSend(t, peers[0], targets[0], []byte("waiting when the network changes"))
	time.Sleep(20 * time.Millisecond)
	if err := engine.UpdateNetwork("2/CELLULAR/rmnet0", true); err != nil {
		t.Fatal(err)
	}
	for _, p := range peers {
		vlessPeerSeesClose(t, p)
	}
	for i, c := range flows {
		if n, err := c.Read(make([]byte, 64)); err == nil {
			t.Fatalf("flow %d delivered %d bytes after its network was retired", i, n)
		}
	}
	mu.Lock()
	for i, l := range layers {
		if l.graceful.Load() != 0 {
			t.Fatalf("flow %d was closed gracefully on a retired path", i)
		}
	}
	mu.Unlock()
	if open := node.open(); open != 0 {
		t.Fatalf("%d sockets left open after the switch", open)
	}
	if active := m.registry.Snapshot().ActiveTotal; active != 0 {
		t.Fatalf("active after the switch: %d", active)
	}
	for _, c := range flows {
		_ = c.Close() // the relay's own close afterwards is a no-op, not a second count
	}

	fresh, err := engine.DialContext(ctx, "udp", targets[0])
	if err != nil {
		t.Fatal(err)
	}
	fpeer := node.nextPeer(t)
	_, _ = peers[0].Write(appendVLESSTestFrame(nil, targets[0], []byte("late, on the old connection")))
	vlessNodeSend(t, fpeer, targets[0], []byte("fresh"))
	if got := vlessUDPRead(t, fresh); string(got) != "fresh" {
		t.Fatalf("the new flow got %q", got)
	}
	if active := m.registry.Snapshot().ActiveTotal; active != 1 {
		t.Fatalf("active on the new network: %d", active)
	}
	_ = fresh.Close()
	vlessPeerSeesClose(t, fpeer)
	if node.open() != 0 || m.registry.Snapshot().ActiveTotal != 0 {
		t.Fatal("a normal close on the live network")
	}
}
