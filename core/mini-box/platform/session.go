package platform

import (
	"errors"
	"sync"
	"sync/atomic"
)

// Engine is the part of the mini-box engine a session drives. *minibox.Engine satisfies it, and so can
// a wrapper around another core.
type Engine interface {
	UpdateNetwork(token string, online bool) error
	Close() error
}

// PowerEvent is a display or system power change.
type PowerEvent string

const (
	ScreenOff   PowerEvent = "screen_off"
	ScreenOn    PowerEvent = "screen_on"
	LidClosed   PowerEvent = "lid_closed"
	LidOpened   PowerEvent = "lid_opened"
	SystemSleep PowerEvent = "system_sleep"
	SystemWake  PowerEvent = "system_wake"
)

// PowerAction is what the host does after a power event.
type PowerAction int

const (
	// PowerNone: nothing. The tunnel stays as it is; nothing is restarted, probed or scheduled.
	PowerNone PowerAction = iota
	// PowerReportNetwork: the machine may have slept through network callbacks. Read the current
	// default network once and report it with Network. Unchanged, it is a duplicate and costs nothing;
	// changed, it is the handover that was missed. One read, not a loop.
	PowerReportNetwork
)

// UIEvent is a window or configuration change of the app's UI. None of them restarts or touches the
// tunnel: the session lives with the tunnel provider, not with a window.
type UIEvent string

const (
	Rotated        UIEvent = "rotated"
	SplitScreen    UIEvent = "split_screen"
	WindowResized  UIEvent = "window_resized"
	UIBackgrounded UIEvent = "ui_backgrounded"
	UIForegrounded UIEvent = "ui_foregrounded"
	UIRecreated    UIEvent = "ui_recreated" // an Android activity or a HarmonyOS window rebuilt
)

// Options is what the host brings to a session.
type Options struct {
	// Required unless the host profile's protection is implicit. May be left out when Dialer is set.
	Protector SocketProtector

	// The dialer behind the engine's outbounds (see NewDialer). With it, a socket that cannot be
	// protected stops the session: the engine closes at once, OnStop runs once, and every later event
	// is ignored. The session's Close stops the dialer too.
	Dialer *Dialer

	// Called once, without locks held, when the session stops by itself. The host takes its OS tunnel
	// down and tells the user; it never retries with unprotected sockets. It must not block.
	OnStop func(error)
}

// Stats counts what reached the session and what reached the engine.
type Stats struct {
	Generation    uint64 // this session; a later Start always gets a larger one
	EngineUpdates int    // network transitions handed to the engine
	Duplicates    int    // the current state reported again
	Reordered     int    // superseded by a default report or an outage (Seq)
	Stale         int    // loss of a network that is not the current default
	OtherSession  int    // callbacks registered for another session (NetworkFor)
	Secondary     int    // networks that do not carry default traffic
	Virtual       int    // VPN interfaces, this tunnel's own included
	Invalid       int    // events without a known kind or a network
	AfterClose    int    // callbacks after the session closed or stopped
	PowerEvents   int    // display and system power changes
	WakeReports   int    // PowerReportNetwork answers
	UIEvents      int    // rotation, split screen, windows rebuilt, ...
	Sleeping      bool   // screen off, lid closed or system asleep
	Online        bool   // the engine is told a default network is up
	Closed        bool   // closed by the host or stopped by itself
	ProtectFailed bool   // stopped because a socket could not be protected
}

var (
	// ErrNoEngine is returned by Start without an engine.
	ErrNoEngine = errors.New("platform: no engine")
	// ErrDialerHost is returned by Start for a dialer built for another host profile.
	ErrDialerHost = errors.New("platform: dialer built for another host")
)

var generations atomic.Uint64

// Session hands one tunnel's OS events to its engine. All methods are safe to call from any OS callback
// thread, also after Close, and none of them blocks on anything but the engine itself.
type Session struct {
	mu        sync.Mutex
	engine    Engine
	dialer    *Dialer
	onStop    func(error)
	net       networkState
	screenOff bool // waking the system does not imply the display was turned on
	suspended bool // a lid close or system sleep was seen and no wake yet
	stats     Stats
	seq       atomic.Uint64
}

// Start checks everything the host must provide before the tunnel is opened (tunnel spec, socket
// protection), then takes over the engine's network and power events. The engine is set offline
// first: until the OS names a default network nothing is dialed. Start starts no goroutine and no
// timer; the session only ever acts on a callback.
//
// Register the OS network callbacks after Start (every host then reports the current default network
// at once), or report it right after Start yourself.
func Start(p Profile, spec TunnelSpec, opts Options, engine Engine) (*Session, error) {
	if engine == nil {
		return nil, ErrNoEngine
	}
	if err := ValidateTunnel(p, spec); err != nil {
		return nil, err
	}
	protector := opts.Protector
	if opts.Dialer != nil {
		if opts.Dialer.kind != p.Kind {
			return nil, ErrDialerHost
		}
		if protector == nil {
			protector = opts.Dialer.protector
		}
	}
	if err := requireProtector(p, protector); err != nil {
		return nil, err
	}
	s := &Session{engine: engine, dialer: opts.Dialer, onStop: opts.OnStop}
	s.stats.Generation = generations.Add(1)
	if opts.Dialer != nil {
		if err := opts.Dialer.attach(s); err != nil {
			return nil, err
		}
	}
	if err := engine.UpdateNetwork("", false); err != nil {
		s.mu.Lock()
		s.stats.Closed = true
		s.mu.Unlock()
		if opts.Dialer != nil {
			opts.Dialer.release()
		}
		return nil, err
	}
	return s, nil
}

// Generation identifies this session. Hosts tag OS callbacks with it when they register them, so a
// callback still queued for an earlier session can be told apart (see NetworkFor).
func (s *Session) Generation() uint64 {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.stats.Generation
}

// Stamp returns the next callback order number for NetworkEvent.Seq. Call it first thing in the OS
// callback, on the thread the OS delivered it on. It never blocks.
func (s *Session) Stamp() uint64 { return s.seq.Add(1) }

// Network applies one OS network callback. The engine hears only about real changes of the physical
// default network (see networkState).
func (s *Session) Network(ev NetworkEvent) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.applyLocked(ev)
}

// NetworkFor is Network for a callback registered by the session with the given generation. A callback
// of another session is ignored, so it can never move this session's engine.
func (s *Session) NetworkFor(generation uint64, ev NetworkEvent) error {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.stats.Closed {
		s.stats.AfterClose++
		return nil
	}
	if generation != s.stats.Generation {
		s.stats.OtherSession++
		return nil
	}
	return s.applyLocked(ev)
}

func (s *Session) applyLocked(ev NetworkEvent) error {
	if s.stats.Closed {
		s.stats.AfterClose++
		return nil
	}
	v, token, online := s.net.next(ev)
	switch v {
	case verdictApply:
		s.stats.EngineUpdates++
		s.stats.Online = online
		return s.engine.UpdateNetwork(token, online)
	case verdictDuplicate:
		s.stats.Duplicates++
	case verdictReordered:
		s.stats.Reordered++
	case verdictVirtual:
		s.stats.Virtual++
	case verdictSecondary:
		s.stats.Secondary++
	case verdictStale:
		s.stats.Stale++
	default:
		s.stats.Invalid++
	}
	return nil
}

// Power records a display or system power change. It never touches the engine: no restart, no
// reconnect, no probe, no timer. Only a wake after a lid close or system sleep asks the host, once, to
// report the current default network, in case the machine slept through a change.
func (s *Session) Power(ev PowerEvent) PowerAction {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.stats.Closed {
		s.stats.AfterClose++
		return PowerNone
	}
	s.stats.PowerEvents++
	switch ev {
	case ScreenOff:
		s.screenOff = true
		s.stats.Sleeping = true
	case ScreenOn:
		s.screenOff = false
		s.stats.Sleeping = s.suspended
	case LidClosed, SystemSleep:
		s.stats.Sleeping = true
		s.suspended = true
	case LidOpened, SystemWake:
		s.stats.Sleeping = s.screenOff
		if s.suspended {
			s.suspended = false
			s.stats.WakeReports++
			return PowerReportNetwork
		}
	}
	return PowerNone
}

// UI records a window or configuration change. The tunnel is never restarted or touched for it.
func (s *Session) UI(ev UIEvent) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.stats.Closed {
		s.stats.AfterClose++
		return
	}
	s.stats.UIEvents++
}

// Close stops the engine and the session's dialer once. Repeated calls and callbacks that arrive
// afterwards are no-ops.
func (s *Session) Close() error {
	s.mu.Lock()
	if s.stats.Closed {
		s.mu.Unlock()
		return nil
	}
	s.stats.Closed = true
	s.stats.Online = false
	engine, dialer := s.engine, s.dialer
	s.mu.Unlock()
	if dialer != nil {
		dialer.release()
	}
	return engine.Close()
}

// Stats returns a copy of the counters.
func (s *Session) Stats() Stats {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.stats
}

// protectionLost stops the session after a socket could not be protected: the engine closes at once,
// so no flow is admitted and nothing else is dialed, and the host hears about it once.
func (s *Session) protectionLost(err error) {
	s.mu.Lock()
	if s.stats.Closed {
		s.mu.Unlock()
		return
	}
	s.stats.Closed = true
	s.stats.Online = false
	s.stats.ProtectFailed = true
	engine, onStop := s.engine, s.onStop
	s.mu.Unlock()
	_ = engine.Close()
	if onStop != nil {
		onStop(err)
	}
}
