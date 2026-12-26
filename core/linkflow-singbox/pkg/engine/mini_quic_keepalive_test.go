//go:build singbox && with_quic && go1.25

package engine

import (
	"context"
	"crypto/tls"
	"fmt"
	"io"
	"net"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"

	"github.com/sagernet/quic-go"
	qtls "github.com/sagernet/sing-quic"
	aTLS "github.com/sagernet/sing/common/tls"
)

// silentServerTLS has the server send no keepalive packets of its own, as those of the protocols' authors do. sing-box's sends
// one after ten seconds of silence at the latest, and none of its options turns that off.
type silentServerTLS struct{ quicServerTLS }

func (c silentServerTLS) Listen(conn net.PacketConn, o *quic.Config) (qtls.Listener, error) {
	return quic.Listen(conn, c.config, c.silent(o))
}

func (c silentServerTLS) ListenEarly(conn net.PacketConn, o *quic.Config) (qtls.EarlyListener, error) {
	return quic.ListenEarly(conn, c.config, c.silent(o))
}

func (silentServerTLS) ConfigureHTTP3() {}

func (silentServerTLS) silent(o *quic.Config) *quic.Config {
	o = o.Clone()
	o.KeepAlivePeriod = 0
	return o
}

func silentConfigs() []quicNodeConfig {
	configs := timedConfigs()
	for i, c := range configs {
		configs[i].serve = func(t testing.TB, ctx context.Context, conn net.PacketConn, tls aTLS.ServerConfig, h *nodeService, idle time.Duration) {
			c.serve(t, ctx, conn, silentServerTLS{tls.(quicServerTLS)}, h, idle)
		}
	}
	return configs
}

// waiting opens a flow of an application that waits for messages, and returns what it says to show that it is still there.
func (n *quicNode) waiting(t *testing.T) (alive func()) {
	t.Helper()
	c := n.flowTo(t, "tcp", echoTarget)
	_ = c.SetDeadline(time.Time{})
	n.echo(t, c, "hello")
	return func() { t.Helper(); n.echo(t, c, "still there") }
}

func (n *quicNode) line(t *testing.T) (*miniQUICPath, *miniQUICLine) {
	t.Helper()
	synctest.Wait()
	n.mu.Lock()
	defer n.mu.Unlock()
	if n.current == nil {
		t.Fatal("no connection")
	}
	p := &n.current.path
	p.mu.Lock()
	defer p.mu.Unlock()
	return p, p.line
}

// With the phone locked, an application that waits for messages costs the radio as little as the node's server permits,
// for hours, and the connection stays the same one.
func TestLockedQUICSpeaksOnlyWhenItMust(t *testing.T) {
	const night = 8 * time.Hour
	for _, config := range silentConfigs() {
		for _, server := range []struct{ patience, awake, locked time.Duration }{
			{0, 15 * time.Second, 25 * time.Second}, // the usual 30 seconds
			{2 * time.Minute, 15 * time.Second, 25 * time.Second},
			{20 * time.Second, 10 * time.Second, 15 * time.Second},
			{10 * time.Second, 5 * time.Second, 5 * time.Second}, // that of TUIC's authors
			{6 * time.Second, 3 * time.Second, 3 * time.Second},
		} {
			t.Run(fmt.Sprintf("%s patience=%v", config.name, server.patience), func(t *testing.T) {
				quicBubble(t, config, server.patience, func(t *testing.T, n *quicNode, wire *memoryNet) {
					alive := n.waiting(t)
					check := func(while, every time.Duration) {
						t.Helper()
						time.Sleep(time.Minute)
						wire.woken()
						time.Sleep(while)
						// The next pause begins with the answer, which takes 40 ms, and 25 more if it is not sent at once.
						got, want := wire.woken(), int(while/(every+40*time.Millisecond))
						if got < want*98/100-1 || got > want*101/100+1 {
							t.Errorf("the radio was switched on %d times in %v, want %d", got, while, want)
						}
						alive()
					}
					check(time.Hour, server.awake)
					n.setAsleep(true, miniAsleepIdle)
					check(night, server.locked)
					n.setAsleep(false, 0)
					check(time.Hour, server.awake)
					if _, sockets := wire.taken(); sockets != 1 {
						t.Errorf("%d connections, want 1", sockets)
					}
				})
			})
		}
	}
}

func TestQUICPauses(t *testing.T) {
	for _, c := range []struct{ patience, awake, locked time.Duration }{
		{time.Hour, 15 * time.Second, 25 * time.Second}, // the NATs on the way do not wait for as long as such a server
		{30 * time.Second, 15 * time.Second, 25 * time.Second},
		{15 * time.Second, 7500 * time.Millisecond, 10 * time.Second},
		{6 * time.Second, 3 * time.Second, 3 * time.Second},
	} {
		l := &miniQUICLine{patience: c.patience}
		if awake, locked := l.pause(false), l.pause(true); awake != c.awake || locked != c.locked {
			t.Errorf("%v: %v and %v, want %v and %v", c.patience, awake, locked, c.awake, c.locked)
		}
	}
}

// A reply cancels the one-second retry itself, not just the packet it would send.
func TestLockedQUICReplyCancelsRetry(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		p := &miniQUICPath{sparing: new(miniQUICSparing)}
		p.sparing.locked.Store(true)
		p.received(time.Now())
		var calls, packets atomic.Int32
		l := &miniQUICLine{patience: 30 * time.Second, speak: func() {
			packets.Add(1)
			p.sent(time.Now())
		}}
		p.mu.Lock()
		p.line = l
		l.next = time.AfterFunc(l.pause(true), func() {
			calls.Add(1)
			p.keepAlive(l)
		})
		p.mu.Unlock()
		defer l.next.Stop()
		wait := func(d time.Duration, want int32) {
			t.Helper()
			time.Sleep(d)
			synctest.Wait()
			if calls.Load() != want || packets.Load() != want {
				t.Errorf("got %d callbacks, %d packets, want %d each", calls.Load(), packets.Load(), want)
			}
		}
		wait(miniQUICKeepAliveLocked, 1)
		wait(miniQUICAgain, 2) // the first was lost
		time.Sleep(40 * time.Millisecond)
		p.received(time.Now())
		wait(miniQUICKeepAliveLocked-time.Millisecond, 2)
		wait(time.Millisecond, 3)

		// Unlock during a lost probe. Its scheduled retry still goes out on time.
		time.Sleep(10 * time.Millisecond)
		p.sparing.locked.Store(false)
		p.used()
		wait(miniQUICAgain-11*time.Millisecond, 3)
		wait(time.Millisecond, 4)
		p.received(time.Now())
		wait(miniQUICKeepAlive, 5)
	})
}

func TestUnlockedQUICDoesNotRepeatPendingProbe(t *testing.T) {
	for _, config := range silentConfigs() {
		t.Run(config.name, func(t *testing.T) {
			quicBubble(t, config, 0, func(t *testing.T, n *quicNode, wire *memoryNet) {
				alive := n.waiting(t)
				n.setAsleep(true, miniAsleepIdle)
				time.Sleep(time.Second)
				p, _ := n.line(t)
				time.Sleep(time.Until(time.Unix(0, p.heard.Load()).Add(miniQUICKeepAliveLocked + 10*time.Millisecond)))
				if p.asked.Load() == 0 {
					t.Fatal("no probe in flight")
				}
				wire.taken()
				n.setAsleep(false, 0)
				synctest.Wait()
				if sent, _ := wire.taken(); sent != 0 {
					t.Errorf("unlock sent %d more packets before the reply", sent)
				}
				time.Sleep(time.Second)
				alive()
			})
		})
	}
}

// Nothing is sent in between: another packet makes the next one of these later.
func TestLockedQUICWaitsAnewAfterEachPacket(t *testing.T) {
	for _, config := range silentConfigs() {
		t.Run(config.name, func(t *testing.T) {
			quicBubble(t, config, 0, func(t *testing.T, n *quicNode, wire *memoryNet) {
				alive := n.waiting(t)
				n.setAsleep(true, miniAsleepIdle)
				wire.woken()
				for range 30 {
					time.Sleep(20 * time.Second)
					alive()
				}
				if got := wire.woken(); got != 30 {
					t.Errorf("the radio was switched on %d times for 30 messages", got)
				}
			})
		})
	}
}

// When the phone is used again, a connection that has been silent for longer than usual shows at once whether it is there.
func TestUnlockedQUICSpeaksAtOnce(t *testing.T) {
	for _, config := range silentConfigs() {
		t.Run(config.name, func(t *testing.T) {
			quicBubble(t, config, 0, func(t *testing.T, n *quicNode, wire *memoryNet) {
				alive := n.waiting(t)
				after := func(silent time.Duration) (packets int) {
					t.Helper()
					n.setAsleep(true, miniAsleepIdle)
					alive()
					time.Sleep(silent)
					wire.taken()
					n.setAsleep(false, 0)
					time.Sleep(time.Second)
					packets, _ = wire.taken()
					return packets
				}
				if sent := after(20 * time.Second); sent == 0 {
					t.Error("nothing was sent after 20 seconds of silence")
				}
				if sent := after(10 * time.Second); sent != 0 {
					t.Errorf("%d packets after 10 seconds of silence", sent)
				}
				alive()
			})
		})
	}
}

// What is sent late may get lost, and then there is time to repeat it.
func TestLockedQUICSurvivesALostPacket(t *testing.T) {
	for _, config := range silentConfigs() {
		for _, gap := range []time.Duration{500 * time.Millisecond, 1500 * time.Millisecond, 3 * time.Second, 3900 * time.Millisecond} {
			t.Run(fmt.Sprintf("%s %v", config.name, gap), func(t *testing.T) {
				quicBubble(t, config, 0, func(t *testing.T, n *quicNode, wire *memoryNet) {
					alive := n.waiting(t)
					n.setAsleep(true, miniAsleepIdle)
					alive()
					p, _ := n.line(t)
					time.Sleep(time.Until(time.Unix(0, p.heard.Load()).Add(miniQUICKeepAliveLocked - 10*time.Millisecond)))
					away := func(away bool) {
						wire.mu.Lock()
						defer wire.mu.Unlock()
						wire.away = away
					}
					away(true)
					time.Sleep(gap)
					away(false)
					time.Sleep(time.Minute)
					alive()
					// After three seconds without an answer another connection finds out whether the node is there. The one
					// that is waited on lives, and goes on as before.
					if _, sockets := wire.taken(); sockets > 1 && gap < miniQUICMaxUnanswered || !n.sparing.now() {
						t.Errorf("%d connections, sparing %v", sockets, n.sparing.now())
					}
				})
			})
		}
	}
}

// An application asks for something while the connection waits for the answer to what it has just said. That is no reason to
// open another one.
func TestLockedQUICIsUsedWhileItWaits(t *testing.T) {
	for _, config := range silentConfigs() {
		t.Run(config.name, func(t *testing.T) {
			quicBubble(t, config, 0, func(t *testing.T, n *quicNode, wire *memoryNet) {
				alive := n.waiting(t)
				n.setAsleep(true, miniAsleepIdle)
				alive()
				time.Sleep(time.Second)
				p, _ := n.line(t)
				time.Sleep(time.Until(time.Unix(0, p.heard.Load()).Add(miniQUICKeepAliveLocked + 10*time.Millisecond)))
				if p.asked.Load() == 0 {
					t.Fatal("nothing was said") // and this test would prove nothing
				}
				n.echo(t, n.flowTo(t, "tcp", echoTarget), "a message")
				alive()
				if _, sockets := wire.taken(); sockets != 1 {
					t.Errorf("%d connections, want 1", sockets)
				}
			})
		})
	}
}

// Out of reach, it does not go on speaking.
func TestLockedQUICFallsSilentWithoutANetwork(t *testing.T) {
	for _, config := range silentConfigs() {
		t.Run(config.name, func(t *testing.T) {
			quicBubble(t, config, 0, func(t *testing.T, n *quicNode, wire *memoryNet) {
				_ = n.waiting(t)
				n.setAsleep(true, miniAsleepIdle)
				time.Sleep(time.Minute)
				wire.mu.Lock()
				wire.away = true
				wire.mu.Unlock()
				wire.taken()
				p, l := n.line(t)
				var spoke atomic.Int32
				p.mu.Lock()
				speak := l.speak
				l.speak = func() { spoke.Add(1); speak() }
				p.mu.Unlock()
				time.Sleep(time.Minute)
				if up, _ := wire.taken(); spoke.Load() < 5 || spoke.Load() > 7 || up > 70 { // most of them try to open another connection
					t.Errorf("it spoke %d times and sent %d packets in a minute, want 6 and some 60", spoke.Load(), up)
				}
				time.Sleep(10 * time.Minute)
				if up, _ := wire.taken(); up != 0 {
					t.Errorf("%d packets in the next 10 minutes", up)
				}
			})
		})
	}
}

// A phone or a network for which the margin was too small gets the usual one for an hour, and then another chance.
func TestLockedQUICIsCarefulAfterALoss(t *testing.T) {
	for _, config := range silentConfigs() {
		for name, trouble := range map[string]func(t *testing.T, n *quicNode, wire *memoryNet){
			"the connection was lost": func(t *testing.T, n *quicNode, wire *memoryNet) {
				wire.cutAll()
				time.Sleep(time.Minute)
				_ = n.waiting(t)
			},
			"the device was suspended": func(t *testing.T, n *quicNode, wire *memoryNet) {
				p, _ := n.line(t)
				p.heard.Add(-int64(3 * time.Second)) // the clocks of its timers stood still
				for wire.woken() == 0 {
					time.Sleep(time.Second)
				}
				if time.Sleep(16 * time.Second); wire.woken() != 1 {
					t.Error("the next pause after a late one is a long one, too")
				}
				time.Sleep(time.Minute)
			},
		} {
			t.Run(config.name+": "+name, func(t *testing.T) {
				quicBubble(t, config, 0, func(t *testing.T, n *quicNode, wire *memoryNet) {
					_ = n.waiting(t)
					n.setAsleep(true, miniAsleepIdle)
					pauses := func() int {
						t.Helper()
						wire.woken()
						time.Sleep(10 * time.Minute)
						return wire.woken()
					}
					if got := pauses(); got < 23 || got > 24 {
						t.Errorf("%d times in 10 minutes before", got)
					}
					trouble(t, n, wire)
					if got := pauses(); got < 39 || got > 40 {
						t.Errorf("%d times in 10 minutes after it, want 40", got)
					}
					n.setAsleep(false, 0) // using it for a moment changes nothing about the way
					n.setAsleep(true, miniAsleepIdle)
					if got := pauses(); got < 39 || got > 40 {
						t.Errorf("%d times in the next 10 minutes, want 40", got)
					}
					time.Sleep(40 * time.Minute)
					if got := pauses(); got < 23 || got > 24 {
						t.Errorf("%d times in 10 minutes after an hour", got)
					}
				})
			})
		}
	}
}

// The user sets the clock, or the network does.
func TestLockedQUICWithAnotherClock(t *testing.T) {
	for _, config := range silentConfigs() {
		for _, by := range []time.Duration{-time.Hour, time.Hour} {
			t.Run(fmt.Sprintf("%s %v", config.name, by), func(t *testing.T) {
				quicBubble(t, config, 0, func(t *testing.T, n *quicNode, wire *memoryNet) {
					alive := n.waiting(t)
					n.setAsleep(true, miniAsleepIdle)
					alive()
					time.Sleep(time.Second)
					p, _ := n.line(t)
					p.heard.Add(-int64(by)) // when it was heard, as the new clock sees it
					time.Sleep(2 * time.Minute)
					alive()
					if _, sockets := wire.taken(); sockets != 1 {
						t.Errorf("%d connections, want 1", sockets)
					}
				})
			})
		}
	}
}

// To HTTP/3 it says one whole stream of a type without a meaning. A server can forget it as soon as it has read that.
func TestHTTP3HearsNothingThatMeansAnything(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		wire := newMemoryNet()
		certificate, pool := testCertificate(t, "tls.example.test")
		l, err := quic.Listen(wire.server, &tls.Config{Certificates: []tls.Certificate{certificate}, NextProtos: []string{"h3"}}, nil)
		if err != nil {
			t.Fatal(err)
		}
		socket, err := wire.dial(t.Context(), "udp", "203.0.113.7:443")
		if err != nil {
			t.Fatal(err)
		}
		q, err := newMiniQUICTLS("tls.example.test", "h3", pool).Dial(t.Context(), socket, nil)
		if err != nil {
			t.Fatal(err)
		}
		speakHTTP3(q)
		server, err := l.Accept(t.Context())
		if err != nil {
			t.Fatal(err)
		}
		s, err := server.AcceptUniStream(t.Context())
		if err != nil {
			t.Fatal(err)
		}
		if said, err := io.ReadAll(s); err != nil || string(said) != "\x21" {
			t.Errorf("%x, %v", said, err)
		}
		_ = q.CloseWithError(0, "")
		l.Close()
		wire.server.Close()
		time.Sleep(2 * time.Minute)
	})
}

func TestMiniQUICTLSCopies(t *testing.T) {
	kept := false
	c := newMiniQUICTLS("tls.example.test", "h3", nil)
	c.timeout, c.keep = time.Second, func(*quic.Conn) { kept = true }
	clone := c.Clone().(*miniQUICTLS)
	clone.keep(nil)
	if !kept || clone.timeout != c.timeout || clone.config == c.config || clone.ServerName() != c.ServerName() {
		t.Errorf("%+v", clone)
	}
}

// The library knows how long the server waits, and is asked by the name that it gives this. When that changes, it keeps the
// connections alive itself, and this test says so.
func TestQUICPatienceIsKnown(t *testing.T) {
	if !quicPatienceKnown {
		t.Fatal("the library does not know it by this name any more")
	}
	for _, config := range silentConfigs() {
		for server, want := range map[time.Duration]time.Duration{0: 30 * time.Second, 7 * time.Second: 7 * time.Second, time.Hour: 30 * time.Second} {
			quicBubble(t, config, server, func(t *testing.T, n *quicNode, wire *memoryNet) {
				alive := n.waiting(t)
				p, l := n.line(t)
				if l == nil || l.patience != want {
					t.Fatalf("%s: %+v, want %v", config.name, l, want)
				}
				alive()
				n.moved()
				time.Sleep(time.Second)
				if p.mu.Lock(); p.line != nil || l.next.Stop() {
					t.Errorf("%s: a closed connection is kept alive", config.name)
				}
				p.mu.Unlock()
			})
		}
	}
}

// A library that calls it something else keeps the connection alive as it did before.
func TestQUICPatienceIsNotKnown(t *testing.T) {
	quicPatienceKnown = false
	defer func() { quicPatienceKnown = true }()
	for _, config := range silentConfigs() {
		t.Run(config.name, func(t *testing.T) {
			quicBubble(t, config, 0, func(t *testing.T, n *quicNode, wire *memoryNet) {
				alive := n.waiting(t)
				n.setAsleep(true, miniAsleepIdle)
				if _, l := n.line(t); l != nil {
					t.Fatal("two keep it alive")
				}
				wire.woken()
				time.Sleep(time.Hour)
				if got := wire.woken(); got < 238 || got > 240 {
					t.Errorf("%d times in an hour, want 240", got)
				}
				alive()
			})
		})
	}
}

// Unlocking a path which answered recently should cost no timer callback
// until an actual probe is due. The deadline is relative to the last reply.
func TestMiniUnlockSchedulesRemainingInterval(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		p := &miniQUICPath{sparing: new(miniQUICSparing)}
		p.sparing.locked.Store(true)
		p.received(time.Now())
		var calls, packets atomic.Int32
		l := &miniQUICLine{patience: 30 * time.Second, speak: func() { packets.Add(1) }}
		p.mu.Lock()
		p.line = l
		l.next = time.AfterFunc(l.pause(true), func() {
			calls.Add(1)
			p.keepAlive(l)
		})
		p.mu.Unlock()
		defer l.next.Stop()
		time.Sleep(4 * time.Second)
		p.received(time.Now())
		for range 10 {
			time.Sleep(time.Second)
			p.sparing.locked.Store(false)
			p.used()
			synctest.Wait()
			p.sparing.locked.Store(true)
		}
		p.sparing.locked.Store(false)
		time.Sleep(5*time.Second - time.Nanosecond)
		synctest.Wait()
		if calls.Load() != 0 || packets.Load() != 0 {
			t.Errorf("early callbacks=%d packets=%d", calls.Load(), packets.Load())
		}
		time.Sleep(time.Nanosecond)
		synctest.Wait()
		if calls.Load() != 1 || packets.Load() != 1 {
			t.Errorf("at due time callbacks=%d packets=%d", calls.Load(), packets.Load())
		}
		// This wall-clock change must not turn into an hour-long wait.
		p.heard.Store(time.Now().Add(time.Hour).UnixNano())
		p.used()
		synctest.Wait()
		if packets.Load() != 2 {
			t.Fatal("clock change did not trigger an immediate check")
		}
	})
}
