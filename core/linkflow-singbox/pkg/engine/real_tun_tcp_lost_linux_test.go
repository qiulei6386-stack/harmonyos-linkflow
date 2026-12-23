//go:build singbox && linux

package engine

import (
	"io"
	"net"
	"testing"
	"time"
)

// The whole way of a lost connection: an application's own socket, the TUN, the App's document and the controller. The
// application learns that its connection is gone, and what it opens next works.
func TestRealTunLostTCPConnection(t *testing.T) {
	requireRealTun(t)
	restorePowerAfter(t)
	for _, k := range tcpKinds() {
		if k.name != "trojan" && k.name != "vless vision" && k.name != "vless grpc" && k.name != "anytls" {
			continue
		}
		t.Run(k.name, func(t *testing.T) {
			miniTestProtector(t, func(int) int32 { return 0 })
			fd, ip := realTun(t)
			ip("link", "set", "lo", "up")
			ip("route", "replace", "198.51.100.0/24", "dev", "lf-test0")
			n := &tcpNode{sleepNode: newSleepNode(t)}
			n.listen(t, k.serve(t, n))
			c := NewController(&singBoxBackend{})
			if r := c.Start(StartParams{TunFd: fd, ConfigJSON: n.documentOf(t, k.document, k.kind, n.port, k.change),
				WorkDir: t.TempDir(), CacheDir: t.TempDir(), InitialBearer: "WIFI", InitialIface: "lo"}); !r.OK {
				t.Fatal(r.ErrorMessage)
			}
			defer c.Stop()
			open := func() net.Conn {
				t.Helper()
				conn, err := net.DialTimeout("tcp", echoTarget, 5*time.Second)
				if err != nil {
					t.Fatal(err)
				}
				t.Cleanup(func() { conn.Close() })
				_, _ = io.WriteString(conn, sleepHello)
				comes(t, conn, sleepHello, 5*time.Second)
				return conn
			}
			chat, idle := open(), open()
			n.forget(t)
			_, _ = io.WriteString(chat, "hello?")
			t.Logf("told after %v", told(t, chat, "the chat", 6*time.Second).Round(time.Millisecond))
			told(t, idle, "one that listens", 6*time.Second)
			begin := time.Now()
			_ = open()
			if took := time.Since(begin); took > time.Second {
				t.Errorf("the next connection took %v", took)
			}
		})
	}
}
