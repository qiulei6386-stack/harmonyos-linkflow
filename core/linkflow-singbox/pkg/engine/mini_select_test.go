//go:build singbox

package engine

import (
	"strings"
	"syscall"
	"testing"
)

const syntheticMini = `{"linkflow_core":"mini-box","protocol":"trojan","policy":"global_proxy","server":"192.0.2.1","server_port":443,"server_name":"proxy.invalid","password":"fixture","dns_ip":"192.0.2.2","local_dns_ip":"192.0.2.3","bypass_private":true,"inbounds":[{"type":"tun","mtu":1400,"address":["10.88.0.2/24"]}]}`

func TestMiniRejectsUnsupportedBeforeAnyStart(t *testing.T) {
	b := &fakeBackend{linked: true}
	c := NewController(b)
	for _, input := range []string{
		strings.Replace(syntheticMini, "trojan", "vless", 1),
		strings.Replace(syntheticMini, "global_proxy", "overseas_proxy", 1),
		strings.Replace(syntheticMini, "mini-box", "unknown-engine", 1),
		strings.Replace(syntheticMini, "1400", "400", 1),
		strings.Replace(syntheticMini, "192.0.2.1", "localhost", 1),
		strings.Replace(syntheticMini, "192.0.2.1", "192.0.2.1.5", 1),
		strings.Replace(syntheticMini, "192.0.2.1", "service invalid.test", 1),
		strings.Replace(syntheticMini, "443", "0", 1),
		strings.Replace(syntheticMini, "{", `{"insecure":true,`, 1),
		syntheticMini + syntheticMini,
	} {
		if c.CheckConfig(input).Valid {
			t.Fatal("invalid request accepted")
		}
		r := c.Start(StartParams{ConfigJSON: input, TunFd: 9999})
		if r.OK || r.Running || r.ErrorCode != ErrConfigInvalid || strings.Contains(r.ErrorMessage, "fixture") || b.lastParams.ConfigJSON != "" {
			t.Fatal("unexpected fallback or diagnostic disclosure")
		}
	}
}

func TestMiniSelectedStartUsesOnlyRequestedEngine(t *testing.T) {
	miniTestProtector(t, func(int) int32 { return 0 })
	pair, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
	if err != nil {
		t.Fatal(err)
	}
	defer syscall.Close(pair[0])
	defer syscall.Close(pair[1])
	b := &fakeBackend{linked: true}
	c := NewController(b)
	defer c.Stop()
	if !c.CheckConfig(syntheticMini).Valid || !c.CheckConfig(validTestConfig).Valid {
		t.Fatal("selection")
	}
	for n := 0; n < 4; n++ {
		r := c.Start(StartParams{TunFd: pair[0], ConfigJSON: syntheticMini})
		if !r.OK || !r.Running || !c.Status().TunChannelAlive || b.lastParams.ConfigJSON != "" {
			t.Fatalf("mini start failed %s", r.ErrorCode)
		}
		if _, ok := c.instance.(*miniInstance); !ok {
			t.Fatal("incorrect backend")
		}
		if other := c.Start(StartParams{TunFd: pair[0], ConfigJSON: validTestConfig}); other.OK || other.ErrorCode != ErrAlreadyRunning {
			t.Fatal("live swap")
		}
		if !c.Stop().OK || c.Status().Running {
			t.Fatal("cannot stop mini")
		}
	}
	r := c.Start(StartParams{TunFd: pair[0], ConfigJSON: validTestConfig})
	if !r.OK || b.lastParams.ConfigJSON != validTestConfig {
		t.Fatal("explicit return to default failed")
	}
}
