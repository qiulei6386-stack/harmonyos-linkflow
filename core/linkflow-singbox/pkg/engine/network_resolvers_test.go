package engine

import (
	"fmt"
	"net/netip"
	"strings"
	"testing"
)

func TestParseNetworkResolvers(t *testing.T) {
	for _, c := range []struct{ message, want string }{
		{"RESOLVERS|192.168.1.1", "[192.168.1.1:53]"},
		{"RESOLVERS|240e::1, 192.168.1.1,192.168.1.2", "[192.168.1.1:53 192.168.1.2:53 [240e::1]:53]"},
		{"RESOLVERS|::ffff:192.168.1.1,192.168.1.1", "[192.168.1.1:53]"},
		{"RESOLVERS|fe80::1,fe80::1%wlan0,240e::1%wlan0,127.0.0.1,::1,0.0.0.0,224.0.0.251,255.255.255.255,router,,1.2.3", "[]"},
		{"RESOLVERS|", "[]"},
	} {
		got, ok := parseNetworkResolvers(c.message)
		if fmt.Sprint(got) != c.want || !ok {
			t.Errorf("%s: got %v %v, want %s", c.message, got, ok, c.want)
		}
	}
	for _, message := range []string{"RESOLVERS", "RESET", "WIFI|wlan0|r1#d1", "resolvers|192.168.1.1", ""} {
		if got, ok := parseNetworkResolvers(message); ok {
			t.Errorf("%q is no list of resolvers, got %v", message, got)
		}
	}
}

// The list is handed on without being taken for a change of the network, and nobody repeats an address.
func TestControllerTakesNetworkResolvers(t *testing.T) {
	before := useNetworkResolvers
	t.Cleanup(func() { useNetworkResolvers = before })
	var used []string
	useNetworkResolvers = func(r []netip.AddrPort) { used = append(used, fmt.Sprint(r)) }

	SetSocketProtector(func(int) int32 { return 0 })
	defer SetSocketProtector(nil)
	b := &fakeBackend{linked: true}
	c := NewController(b)
	start := StartParams{TunFd: 32, ConfigJSON: validTestConfig, MemLimitMB: 40}
	if r := c.Start(start); !r.OK {
		t.Fatal(r)
	}
	c.NotifyNetworkChange("WIFI|wlan0|r1#d1", 101, true)
	was := c.Metrics()
	changes := len(b.netUpdates)
	r := c.NotifyNetworkChange("RESOLVERS|192.168.77.1,240e:77::1", 101, true)
	if !r.OK || strings.Contains(fmt.Sprintf("%+v", r), "77") {
		t.Errorf("%+v", r)
	}
	if after := c.Metrics(); after.NetworkSwitches != was.NetworkSwitches || after.RawNetworkEvents != was.RawNetworkEvents || len(b.netUpdates) != changes {
		t.Errorf("taken for a change: %+v", b.netUpdates)
	}
	if s := fmt.Sprintf("%+v %+v", c.Status(), c.Metrics()); strings.Contains(s, "192.168.77.1") || strings.Contains(s, "240e:77::1") {
		t.Error("an address is reported")
	}
	c.Stop()
	if r := c.Start(start); !r.OK {
		t.Fatal(r)
	}
	c.Stop()
	if got, want := fmt.Sprint(used), "[[] [192.168.77.1:53 [240e:77::1]:53] []]"; got != want {
		t.Errorf("got %s, want %s", got, want)
	}
}
