//go:build singbox && go1.25

package engine

import (
	"context"
	"errors"
	"fmt"
	"sync"
	"testing"
	"testing/synctest"
	"time"

	mdns "github.com/miekg/dns"
	"github.com/sagernet/sing-box/adapter"
	C "github.com/sagernet/sing-box/constant"
	R "github.com/sagernet/sing-box/route/rule"
	N "github.com/sagernet/sing/common/network"
)

// failingDNS is sing-box's DNS: it fails after a while, until it is told to answer.
type failingDNS struct {
	adapter.DNSRouter
	asked []time.Time
	takes time.Duration
	err   error
	reset int
	works bool // from the next reset on
}

func (d *failingDNS) ExchangeAsync(_ context.Context, q *mdns.Msg, _ adapter.DNSQueryOptions, cb func(*mdns.Msg, error)) {
	d.asked = append(d.asked, time.Now())
	err := d.err
	time.AfterFunc(d.takes, func() {
		if err != nil {
			cb(nil, err)
		} else {
			cb(new(mdns.Msg).SetReply(q), nil)
		}
	})
}

func (d *failingDNS) ResetNetwork() {
	time.Sleep(10 * time.Millisecond)
	if d.reset++; d.works {
		d.err = nil
	}
}

type heldFixture struct {
	*deliveringDNS
	inner *failingDNS
	begin time.Time
	mu    sync.Mutex
	said  []string // what the application heard, or sing-box in its place, and when
}

func newHeldFixture(t *testing.T) *heldFixture {
	inner := &failingDNS{takes: 100 * time.Millisecond, err: errors.New("the network is unreachable")}
	names := new(addressNames)
	return &heldFixture{inner: inner, begin: time.Now(), deliveringDNS: &deliveringDNS{DNSRouter: inner, answers: names.newSources(),
		sites: knownSites{Sites: &names.sites}, failed: new(heldLookups)}}
}

func (f *heldFixture) ask(network, from string) {
	ctx := adapter.WithContext(context.Background(), &adapter.InboundContext{InboundType: from, Network: network})
	f.ExchangeAsync(ctx, new(mdns.Msg).SetQuestion("www.example.com.", mdns.TypeA), adapter.DNSQueryOptions{}, func(reply *mdns.Msg, err error) {
		f.mu.Lock()
		defer f.mu.Unlock()
		f.said = append(f.said, fmt.Sprintf("%t after %v", err == nil && reply != nil, time.Since(f.begin)))
	})
}

func (f *heldFixture) expect(t *testing.T, questions int, said ...string) {
	t.Helper()
	synctest.Wait()
	if len(f.inner.asked) != questions || fmt.Sprint(f.said) != fmt.Sprint(said) {
		t.Errorf("%d questions and %v, want %d and %v", len(f.inner.asked), f.said, questions, said)
	}
}

// The application does not hear that its lookup failed. It is asked again when the network has changed.
func TestFailedLookupIsAskedOnTheNextNetwork(t *testing.T) {
	for _, tc := range []struct {
		name string
		run  func(t *testing.T, f *heldFixture)
	}{
		{"it changes later", func(t *testing.T, f *heldFixture) {
			f.ask(N.NetworkUDP, "tun")
			time.Sleep(2 * time.Second)
			f.expect(t, 1)
			f.inner.works = true
			f.ResetNetwork()
			time.Sleep(time.Second)
			f.expect(t, 2, "true after 2.11s")
		}},
		{"it has changed before the failure", func(t *testing.T, f *heldFixture) {
			f.ask(N.NetworkUDP, "tun")
			f.inner.works = true
			f.ResetNetwork()
			time.Sleep(time.Second)
			f.expect(t, 2, "true after 200ms")
		}},
		{"it goes, and another comes", func(t *testing.T, f *heldFixture) {
			f.ask(N.NetworkUDP, "tun")
			time.Sleep(time.Second)
			f.ResetNetwork()
			time.Sleep(3 * time.Second)
			f.expect(t, 2)
			f.inner.works = true
			f.ResetNetwork()
			time.Sleep(time.Second)
			f.expect(t, 3, "true after 4.12s")
		}},
	} {
		t.Run(tc.name, func(t *testing.T) { synctest.Test(t, func(t *testing.T) { tc.run(t, newHeldFixture(t)) }) })
	}
}

// Nothing is held longer than sing-box lets a lookup take, however often the network changes meanwhile.
func TestFailedLookupIsNotHeldForEver(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		f := newHeldFixture(t)
		f.ask(N.NetworkUDP, "tun")
		for range 30 {
			time.Sleep(950 * time.Millisecond)
			f.ResetNetwork()
		}
		f.expect(t, 11, "false after 10s")
		if f.failed.held != nil {
			t.Error("something is still held")
		}
	})
	synctest.Test(t, func(t *testing.T) {
		f := newHeldFixture(t)
		f.ask(N.NetworkUDP, "tun")
		time.Sleep(time.Minute)
		f.expect(t, 1, "false after "+C.DNSTimeout.String())
	})
}

// An answer is passed on as it comes, and so is a failure that says something: of a rule, to an application that holds a
// connection, or to sing-box itself.
func TestOtherLookupsAreNotHeld(t *testing.T) {
	for _, tc := range []struct {
		name, network, from, said string
		err                       error
	}{
		{"an answer", N.NetworkUDP, "tun", "true after 100ms", nil},
		{"a rule", N.NetworkUDP, "tun", "false after 100ms", &R.RejectedError{Cause: errors.New("a rule")}},
		{"over TCP", N.NetworkTCP, "tun", "false after 100ms", errors.New("failed")},
		{"sing-box's own", N.NetworkUDP, "", "false after 100ms", errors.New("failed")},
	} {
		t.Run(tc.name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				f := newHeldFixture(t)
				f.inner.err = tc.err
				f.ask(tc.network, tc.from)
				time.Sleep(time.Second)
				f.ResetNetwork()
				time.Sleep(time.Second)
				f.expect(t, 1, tc.said)
				if f.inner.reset != 1 {
					t.Errorf("sing-box was told %d times of the change", f.inner.reset)
				}
			})
		})
	}
}

// There is room for some, and the end of the core ends them all: they would keep it in memory.
func TestHeldLookupsAreBounded(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		f := newHeldFixture(t)
		for range maxHeldLookups + 5 {
			f.ask(N.NetworkUDP, "tun")
		}
		time.Sleep(time.Second)
		synctest.Wait()
		if len(f.failed.held) != maxHeldLookups || len(f.said) != 5 {
			t.Errorf("%d held and %d failed", len(f.failed.held), len(f.said))
		}
		f.failed.close()
		synctest.Wait()
		if len(f.failed.held) != 0 || len(f.said) != maxHeldLookups+5 || len(f.inner.asked) != maxHeldLookups+5 {
			t.Errorf("at the end %d held, %d failed, %d asked", len(f.failed.held), len(f.said), len(f.inner.asked))
		}
		f.ask(N.NetworkUDP, "tun")
		time.Sleep(time.Second)
		synctest.Wait()
		if len(f.failed.held) != 0 {
			t.Error("held after the end")
		}
	})
}

// The core that ends lets go of what it holds: the timers would keep all of it for another ten seconds.
func TestHeldLookupsEndWithTheCore(t *testing.T) {
	core := &singBoxInstance{platform: &ohosPlatformAdapter{}}
	held, gone := &core.platform.lookups, make(chan struct{})
	held.hold(held.network(), time.Now(), func() { t.Error("asked again") }, func() { close(gone) })
	if len(held.held) != 1 {
		t.Fatal("not held")
	}
	if err := core.Stop(); err != nil {
		t.Fatal(err)
	}
	select {
	case <-gone:
	case <-time.After(time.Second):
		t.Error("still held")
	}
}
