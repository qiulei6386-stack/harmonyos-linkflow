//go:build singbox

package engine

import (
	"context"
	"net"
	"sync"
	"sync/atomic"
	"testing"
	"time"

	minibox "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
)

// VLESS streams inside the mini-box engine, through the backend's connection tracking: a network switch
// retires every stream of the old network once (Abort, no close alert on the dead path), cancels a
// handshake still in progress, closes every socket and returns the lifecycle count to zero. The REALITY
// and VLESS layers are stand-ins (mini_vless_test.go); synthetic values, loopback only.
func TestMiniVLESSStreamsRetireWithTheirNetwork(t *testing.T) {
	node := newVLESSNode(t)
	var (
		mu         sync.Mutex
		layers     []*vlessLayer
		handshakes atomic.Int32
	)
	secure := func(_ context.Context, raw net.Conn) (net.Conn, error) {
		if handshakes.Add(1) == 4 {
			// Waits for the server, which never answers: the network goes away meanwhile.
			_, err := raw.Read(make([]byte, 1))
			return nil, err
		}
		l := &vlessLayer{Conn: raw}
		mu.Lock()
		layers = append(layers, l)
		mu.Unlock()
		return l, nil
	}
	d, err := newMiniVLESSDialer(testVLESSOptions(), node.dial, secure, vlessPassThrough)
	if err != nil {
		t.Fatal(err)
	}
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
	var streams []net.Conn
	for i := 0; i < 3; i++ {
		c, err := engine.DialContext(ctx, "tcp", "198.51.100.10:443")
		if err != nil {
			t.Fatal(err)
		}
		streams = append(streams, c)
	}
	pending := make(chan error, 1)
	go func() {
		c, err := engine.DialContext(ctx, "tcp", "198.51.100.11:443")
		if c != nil {
			_ = c.Close()
		}
		pending <- err
	}()
	deadline := time.Now().Add(3 * time.Second)
	for handshakes.Load() < 4 {
		if time.Now().After(deadline) {
			t.Fatal("the fourth handshake never started")
		}
		time.Sleep(5 * time.Millisecond)
	}
	if active := m.registry.Snapshot().ActiveTotal; active != 3 {
		t.Fatalf("active before the switch: %d", active)
	}

	if err := engine.UpdateNetwork("2/CELLULAR/rmnet0", true); err != nil {
		t.Fatal(err)
	}
	select {
	case err := <-pending:
		if err == nil {
			t.Fatal("a handshake begun on the old network was admitted on the new one")
		}
	case <-time.After(3 * time.Second):
		t.Fatal("the handshake in progress was not cancelled")
	}
	for i := 0; i < 4; i++ {
		vlessPeerSeesClose(t, node.nextPeer(t))
	}
	mu.Lock()
	for i, l := range layers {
		if l.graceful.Load() != 0 {
			t.Fatalf("stream %d was closed gracefully on a retired path", i)
		}
	}
	mu.Unlock()
	if open := node.open(); open != 0 {
		t.Fatalf("%d sockets left open after the switch", open)
	}
	if active := m.registry.Snapshot().ActiveTotal; active != 0 {
		t.Fatalf("active after the switch: %d", active)
	}
	for _, c := range streams {
		// The relay's own close afterwards is a no-op, not a second count.
		_ = c.Close()
	}
	if active := m.registry.Snapshot().ActiveTotal; active != 0 {
		t.Fatalf("active after the relays closed: %d", active)
	}

	// The new network carries new streams; a normal close stays graceful.
	c, err := engine.DialContext(ctx, "tcp", "198.51.100.12:443")
	if err != nil {
		t.Fatal(err)
	}
	if active := m.registry.Snapshot().ActiveTotal; active != 1 {
		t.Fatalf("active on the new network: %d", active)
	}
	_ = c.Close()
	vlessPeerSeesClose(t, node.nextPeer(t))
	mu.Lock()
	last := layers[len(layers)-1]
	mu.Unlock()
	if last.graceful.Load() != 1 || node.open() != 0 || m.registry.Snapshot().ActiveTotal != 0 {
		t.Fatal("a normal close on the live network")
	}
}
