//go:build singbox && with_quic && linux

package engine

import (
	"io"
	"net"
	"testing"
	"time"

	mdns "github.com/miekg/dns"
)

// The whole way of a locked night: the App's document, the kernel's packets, the controller's power profile and a node
// over QUIC. A lookup alone opens the session again, and it closes again without any request to tell of its end.
func TestRealTunSleepingSessionIsSilent(t *testing.T) {
	requireRealTun(t)
	restorePowerAfter(t)
	miniTestProtector(t, func(int) int32 { return 0 })
	fd, ip := realTun(t)
	ip("link", "set", "lo", "up")
	ip("route", "add", "198.51.100.0/24", "dev", "lf-test0")
	ip("route", "add", "8.8.4.4/32", "dev", "lf-test0")
	n := newSleepNode(t)
	c := NewController(&singBoxBackend{})
	if r := c.Start(StartParams{TunFd: fd, ConfigJSON: n.document(t, "hysteria2", n.serveQUIC(t, "hysteria2")),
		WorkDir: t.TempDir(), CacheDir: t.TempDir(), InitialBearer: "WIFI", InitialIface: "lo"}); !r.OK {
		t.Fatal(r.ErrorMessage)
	}
	defer c.Stop()
	sleep := c.instance.(*singBoxInstance).tracker.sleep
	sleep.mu.Lock()
	sleep.linger = time.Second
	sleep.mu.Unlock()
	ask := func(name string) {
		t.Helper()
		client := &mdns.Client{Timeout: 5 * time.Second}
		reply, _, err := client.Exchange(new(mdns.Msg).SetQuestion(name, mdns.TypeA), "8.8.4.4:53")
		if err != nil || len(reply.Answer) != 1 {
			t.Fatal(reply, err)
		}
	}
	ask("www.example.com.")
	flow, err := net.DialTimeout("tcp", echoTarget, 5*time.Second)
	if err != nil {
		t.Fatal(err)
	}
	_ = flow.SetDeadline(time.Now().Add(10 * time.Second))
	_, _ = io.WriteString(flow, sleepHello)
	if _, err := io.ReadFull(flow, make([]byte, len(sleepHello))); err != nil {
		t.Fatal(err)
	}
	_ = flow.Close()
	c.UpdatePowerMode(PowerModeScreenOff + ":nofree")
	quiet := func(what string) {
		t.Helper()
		time.Sleep(3 * time.Second)
		before := n.datagrams.Load()
		time.Sleep(miniQUICKeepAlive + time.Second)
		if sent := n.datagrams.Load() - before; sent != 0 {
			t.Errorf("%s: %d datagrams in the time of a keepalive", what, sent)
		}
	}
	quiet("locked")
	before := n.datagrams.Load()
	ask("push.example.com.")
	if n.datagrams.Load() == before {
		t.Fatal("the lookup did not go through the node")
	}
	quiet("after a lookup")
}
