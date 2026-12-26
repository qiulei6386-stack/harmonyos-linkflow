//go:build singbox

package engine

import (
	"context"
	"sync"
	"time"

	box "github.com/sagernet/sing-box"
	"github.com/sagernet/sing-box/adapter"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-box/protocol/group"
	"github.com/sagernet/sing/service"
	"github.com/sagernet/sing/service/pause"
)

// How long a sleeping session leaves its spare connections open, from the moment it falls asleep and from the first
// traffic after that: a phone locked for a moment finds them again, and a lookup and the requests that follow share them.
const sleepIdleLinger = 20 * time.Second

// A late lookup or a just-closed stream can be followed immediately by
// another request. Share the existing session across that boundary once.
const sleepBurstGrace = time.Second

// A device that was suspended this long said nothing to its servers meanwhile, and a connection to a resolver that looks
// a second old may be long gone.
const sleepSuspended = miniQUICMaxQuiet

// singBoxSleep keeps sing-box quiet while the phone is locked and its traffic has stopped.
//
// sing-box keeps the connection to its resolver and the QUIC session of a Hysteria2 or TUIC node for good, whether or not
// anything uses them. The session sends a packet every few seconds, all night, and the radio never rests. The resolver's
// connection runs through the node, so the session even counts as used. A group that tests its nodes goes on testing.
//
// Asleep, connections nobody uses are closed, once and again after each spell of traffic; the next request opens what it
// needs. A connection in use is never touched. Tests wait until the session is awake and something goes through a node.
// The only timer runs once, and nothing but traffic starts it again.
//
// After a suspension the resolvers get new connections. Nodes over QUIC see for themselves whether their session can have
// survived it (restartingQUIC).
type singBoxSleep struct {
	resolvers adapter.DNSTransportManager
	nodes     adapter.OutboundManager
	pause     pause.Manager
	groups    []testedGroup
	linger    time.Duration

	mu       sync.Mutex
	asleep   bool
	since    time.Time // on the wall clock: the device sleeps too
	wall     time.Time // the wall clock when last looked at
	ran      time.Time // and Go's clock, which stands still while the device is suspended
	moved    bool      // the network changed meanwhile, and the groups did not test on it
	retest   []*group.URLTest
	sweep    *time.Timer
	deadline time.Time // original sweep time, zero once grace has been used
}

type testedGroup struct {
	*group.URLTest
	interval time.Duration
}

// trackSingBox watches the connections of a core that is about to start. closed may be nil.
func trackSingBox(ctx context.Context, instance *box.Box, outbounds []option.Outbound, closed func(activeTotal int64)) *linkflowTrafficTracker {
	tracker := newLinkflowTrafficTracker()
	tracker.sleep = newSingBoxSleep(service.FromContext[adapter.DNSTransportManager](ctx), instance.Outbound(),
		service.FromContext[pause.Manager](ctx), outbounds)
	tracker.registry.SetOnEntryClosed(func(activeTotal int64) {
		tracker.sleep.used(time.Now())
		if closed != nil {
			closed(activeTotal)
		}
	})
	instance.Router().AppendTracker(tracker)
	return tracker
}

func newSingBoxSleep(resolvers adapter.DNSTransportManager, nodes adapter.OutboundManager, manager pause.Manager, outbounds []option.Outbound) *singBoxSleep {
	s := &singBoxSleep{resolvers: resolvers, nodes: nodes, pause: manager, linger: sleepIdleLinger}
	for _, o := range outbounds {
		options, ok := o.Options.(*option.URLTestOutboundOptions)
		if !ok {
			continue
		}
		if outbound, loaded := nodes.Outbound(o.Tag); loaded {
			if g, ok := outbound.(*group.URLTest); ok {
				interval := time.Duration(options.Interval)
				if interval == 0 {
					interval = C.DefaultURLTestInterval
				}
				s.groups = append(s.groups, testedGroup{g, interval})
			}
		}
	}
	return s
}

// set follows the session into and out of the sleep profile.
func (s *singBoxSleep) set(asleep bool) {
	s.look(time.Now())
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.asleep == asleep {
		return
	}
	s.asleep = asleep
	now := time.Now().Round(0)
	if asleep {
		s.since, s.moved, s.retest = now, false, nil
		s.pause.DevicePause()
		s.sweepLocked()
		return
	}
	if s.sweep != nil {
		s.sweep.Stop()
		s.sweep = nil
	}
	s.pause.DeviceWake()
	for _, g := range s.groups {
		if s.moved || now.Sub(s.since) >= g.interval {
			s.retest = append(s.retest, g.URLTest)
		}
	}
}

// look finds out whether the device was suspended since the last time, and gives up what cannot have survived that.
func (s *singBoxSleep) look(now time.Time) {
	s.mu.Lock()
	suspended := !s.ran.IsZero() && now.Round(0).Sub(s.wall)-now.Sub(s.ran) > sleepSuspended
	s.wall, s.ran = now.Round(0), now
	s.mu.Unlock()
	if !suspended {
		return
	}
	for _, r := range s.resolvers.Transports() {
		r.Reset()
	}
}

// used notes traffic, before it goes on. What it opens is closed again a little later.
func (s *singBoxSleep) used(now time.Time) {
	s.look(now)
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.asleep {
		return
	}
	if s.sweep == nil {
		s.sweepLocked()
		return
	}
	// No timer churn on the packet path. Only a packet in the final
	// half of a grace interval can defer cleanup, and only once. Even
	// continuous traffic cannot keep an unused node alive indefinitely.
	grace := min(s.linger, sleepBurstGrace)
	if !s.deadline.IsZero() && s.deadline.Sub(now) <= grace/2 {
		s.deadline = time.Time{}
		if s.sweep.Stop() {
			s.sweep.Reset(grace)
		} else {
			// Its callback already started and is waiting for mu. The
			// replacement's identity invalidates that callback.
			s.armSweepLocked(grace)
		}
	}
}

func (s *singBoxSleep) sweepLocked() {
	s.deadline = time.Now().Add(s.linger)
	s.armSweepLocked(s.linger)
}

func (s *singBoxSleep) armSweepLocked(delay time.Duration) {
	var timer *time.Timer
	timer = time.AfterFunc(delay, func() {
		s.mu.Lock()
		mine := s.sweep == timer
		if mine {
			s.sweep = nil
		}
		s.mu.Unlock()
		if mine {
			s.closeIdle()
		}
	})
	s.sweep = timer
}

// networkChanged notes a change the groups sleep through.
func (s *singBoxSleep) networkChanged() {
	s.mu.Lock()
	s.moved = s.moved || s.asleep
	s.mu.Unlock()
}

// routed notes a request that left through an exit. The first one through a node after a long sleep makes the groups test
// again, as they would have meanwhile.
func (s *singBoxSleep) routed(exit adapter.Outbound) {
	if len(s.groups) == 0 || exit == nil || exit.Type() == C.TypeDirect {
		return
	}
	s.mu.Lock()
	groups := s.retest
	s.retest = nil
	s.mu.Unlock()
	for _, g := range groups {
		go g.CheckOutbounds()
	}
}

func (s *singBoxSleep) closeIdle() {
	s.mu.Lock()
	stillIdle := s.asleep && s.sweep == nil // a newer burst may have won the lock
	s.mu.Unlock()
	if !stillIdle {
		return
	}
	// The resolvers first: while their connection is open, the node's session is in use.
	for _, r := range s.resolvers.Transports() {
		if k, ok := r.(adapter.IdleConnectionKeeper); ok {
			k.CloseIdleConnections()
		}
	}
	for _, n := range s.nodes.Outbounds() {
		if k, ok := n.(adapter.IdleConnectionKeeper); ok {
			k.CloseIdleConnections()
		}
	}
}
