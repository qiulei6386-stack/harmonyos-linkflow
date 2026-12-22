//go:build go1.25

package engine

import (
	"testing"
	"testing/synctest"
	"time"
)

func TestIdleAnyTLSDoesNotPinDiscardedLinks(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		f := &fakeAnyTLS{}
		o := f.outbound()
		defer o.close()
		var links [miniAnyTLSMaxIdle]*fakeAnyTLSLink
		for i := range links {
			// Supply independent, already used links without a network connection.
			link := &fakeAnyTLSLink{gone: make(chan struct{})}
			links[i] = link
			o.release(link, 0)
		}
		// Reuse only the oldest link. The others have already closed.
		for i := 1; i < len(links); i++ {
			links[i].abort()
		}
		link, _, err := o.take()
		synctest.Wait()
		if err != nil || link != links[0] || !link.alive() {
			t.Fatal("a reusable link was lost")
		}
		defer link.abort()
		o.mu.Lock()
		defer o.mu.Unlock()
		if len(o.waiting) != 0 || o.timer != nil {
			t.Fatal("empty pool still waiting")
		}
		held := 0
		for _, slot := range o.waiting[:cap(o.waiting)] {
			if slot.miniAnyTLSLink != nil {
				held++
			}
		}
		if held != 0 {
			t.Fatalf("idle pool still holds %d links after removal", held)
		}
	})
}

func TestIdleQUICDropsExpiredTimer(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		f := newFakeQUIC()
		o := f.outbound(t, "203.0.113.1")
		defer o.close()
		c, err := o.connect(t.Context(), "udp", "198.51.100.8:443")
		if err != nil {
			t.Fatal(err)
		}
		_ = c.Close()
		time.Sleep(miniQUICLinger)
		synctest.Wait()
		o.mu.Lock()
		defer o.mu.Unlock()
		if len(o.sessions) != 0 || o.current != nil || f.clients()[0].closed.Load() != 1 {
			t.Fatal("idle session not retired exactly once")
		}
		if o.linger != nil {
			t.Fatal("outbound still holds the expired timer and its session")
		}
	})
}

func TestIdleQUICLateCallbackCannotRetireReusedSession(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		f := newFakeQUIC()
		o := f.outbound(t, "203.0.113.1")
		defer o.close()
		burst := func() {
			t.Helper()
			c, err := o.connect(t.Context(), "tcp", "198.51.100.8:443")
			if err != nil {
				t.Fatal(err)
			}
			_ = c.Close()
		}
		burst()
		o.mu.Lock()
		session, stale := o.current, o.linger
		o.mu.Unlock()
		time.Sleep(miniQUICLinger - time.Millisecond)
		burst()
		// Model the first callback acquiring the lock after the second flow ended.
		o.mu.Lock()
		o.expireLingerLocked(session, stale)
		reused := session != nil && o.current == session && o.linger != nil && o.linger != stale
		o.mu.Unlock()
		if !reused {
			t.Fatal("old timer ended a new idle window")
		}
		time.Sleep(miniQUICLinger)
		synctest.Wait()
		if all := f.clients(); len(all) != 1 || all[0].closed.Load() != 1 {
			t.Fatal("expected exactly one session and one final close")
		}
	})
}
