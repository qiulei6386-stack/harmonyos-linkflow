//go:build singbox

package engine

import (
	"net"
	"sync"
	"sync/atomic"
	"syscall"
	"time"
)

const (
	// miniAsleepIdle is how long an unused connection waits for a next request while the phone is locked.
	miniAsleepIdle = 2 * time.Second
	// miniAsleepKeepAlive is after how much silence the kernel asks by itself then. It takes a little more at most.
	miniAsleepKeepAlive = 9 * time.Hour
	// miniAskAnew is for how long at least a connection was silent that is asked, however long the device was suspended.
	miniAskAnew = 5 * time.Second
)

// miniSleep keeps mini-box from switching the radio on while the phone is locked and its traffic has stopped. After a packet,
// however small, the radio stays on for some ten seconds, and that is what a night costs. So mini-box sends nothing at a time
// of its own:
//
//   - A connection that is kept for a next request ends soon after the last one, while the radio is still on, and not when
//     that has just been switched off.
//   - A connection in use does not send a keepalive packet after every five minutes of silence, each one at another time.
//     Whenever something else is sent or arrives, and once when the phone is used again, all that have been silent for so
//     long are asked together. What is on the way to the node is reminded of them, and those that were lost end at once: the
//     application connects anew, and does not wait for messages in vain.
//
// Nothing runs for this between two packets. Awake it costs an atomic load for each read and write. Only a node over QUIC
// has to hear from the phone for as long as a flow is open, every 25 seconds then instead of 15 (miniQUICOutbound).
type miniSleep struct {
	asleep atomic.Bool
	due    atomic.Int64 // when the connections may be asked again, on the wall clock: the device sleeps too

	mu     sync.Mutex
	wall   time.Time // the wall clock when they were asked last, or the phone was locked
	ran    time.Time // and Go's clock, which stands still while the device is suspended, as the kernel's does
	direct map[*net.TCPConn]syscall.RawConn
}

// next starts another five minutes and returns since when, by the kernel's clock, a connection must have been silent to be
// asked now. mu is held.
func (s *miniSleep) next(now time.Time) time.Time {
	suspended := now.Round(0).Sub(s.wall) - now.Sub(s.ran)
	s.wall, s.ran = now.Round(0), now
	s.due.Store(now.Add(miniKeepAlive.Idle).UnixNano())
	return now.Add(-max(miniKeepAlive.Idle-max(suspended, 0), miniAskAnew))
}

// add notes a direct connection. Those to a node are the node's (tcpLines).
func (s *miniSleep) add(conn *net.TCPConn) {
	socket, err := conn.SyscallConn()
	if err != nil {
		return
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.direct == nil {
		s.direct = map[*net.TCPConn]syscall.RawConn{}
	}
	s.direct[conn] = socket
	if s.asleep.Load() {
		restTCPLine(socket, true)
	}
}

func (s *miniSleep) remove(conn *net.TCPConn) {
	s.mu.Lock()
	defer s.mu.Unlock()
	delete(s.direct, conn)
}

// askDirect asks the direct connections that have been silent since then. Whether one is lost the kernel decides, or its
// application: without a VPN nobody else would ask.
func (s *miniSleep) askDirect(since time.Time) {
	s.mu.Lock()
	var asked []syscall.RawConn
	for _, socket := range s.direct {
		if state, ok := readTCPLine(socket); ok && !state.unacked && time.Now().Add(-state.lastHeard).Before(since) && hurryTCPLine(socket) {
			asked = append(asked, socket)
		}
	}
	s.mu.Unlock()
	if len(asked) == 0 {
		return
	}
	time.Sleep(tcpLineAnswer)
	s.mu.Lock()
	defer s.mu.Unlock()
	for _, socket := range asked {
		restTCPLine(socket, s.asleep.Load())
	}
}

// setAsleep follows the session into and out of the sleep profile. The controller's lock is held: nothing here waits.
func (m *miniInstance) setAsleep(asleep bool) {
	s := &m.sleep
	s.mu.Lock()
	if s.asleep.Load() == asleep {
		s.mu.Unlock()
		return
	}
	s.asleep.Store(asleep)
	since := s.next(time.Now())
	for _, socket := range s.direct {
		restTCPLine(socket, asleep)
	}
	s.mu.Unlock()
	idle := time.Duration(0) // as usual
	if asleep {
		idle = miniAsleepIdle
	}
	m.engine.KeepIdle(idle)
	m.links.setAsleep(asleep, idle)
	if !asleep {
		m.links.askSilent(since) // the kernel asks the direct ones by itself
	}
}

// used: something was sent or has arrived, and the radio is on.
func (m *miniInstance) used() {
	s := &m.sleep
	if !s.asleep.Load() {
		return
	}
	since, direct, due := s.claimCheck(time.Now())
	if !due {
		return
	}
	m.links.askSilent(since)
	if direct {
		go s.askDirect(since)
	}
}

// claimCheck lets just one of the packets that found the interval over
// check the quiet connections. A pre-lock timestamp may be older than
// the last winner's; that is contention, not a clock set back by hand.
func (s *miniSleep) claimCheck(now time.Time) (since time.Time, direct, due bool) {
	early := func() bool {
		left := s.due.Load() - now.UnixNano()
		return left > 0 && left <= int64(miniKeepAlive.Idle)
	}
	if early() {
		return time.Time{}, false, false
	}
	s.mu.Lock()
	defer s.mu.Unlock()
	now = time.Now()
	if !s.asleep.Load() || early() {
		return time.Time{}, false, false
	}
	return s.next(now), len(s.direct) > 0, true
}

func (l *miniNodeLinks) setAsleep(asleep bool, idle time.Duration) {
	if l == nil {
		return
	}
	for _, q := range l.quic {
		q.setAsleep(asleep, idle)
	}
	for _, p := range l.pools {
		p.keepIdle(idle)
	}
	for _, n := range l.lines {
		n.setAsleep(asleep)
	}
}

func (l *miniNodeLinks) askSilent(since time.Time) {
	if l == nil {
		return
	}
	for _, n := range l.lines {
		n.askSilent(since)
	}
}
