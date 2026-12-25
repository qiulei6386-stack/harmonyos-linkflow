//go:build singbox && !darwin && !windows

package engine

// Everything with Linux's interface, HarmonyOS's own GOOS included: a system without it must not build this, rather than
// silently go without.

import (
	"syscall"
	"time"

	"golang.org/x/sys/unix"
)

func readTCPLine(socket syscall.RawConn) (s tcpLineState, ok bool) {
	_ = socket.Control(func(fd uintptr) {
		info, err := unix.GetsockoptTCPInfo(int(fd), unix.IPPROTO_TCP, unix.TCP_INFO)
		if err != nil || info.State == 0 || info.Rto == 0 {
			return // a kernel that fills in nothing tells nothing
		}
		ok = true
		s.unacked, s.repeated, s.clean = info.Unacked != 0, info.Retransmits != 0, info.Total_retrans == 0
		s.lastSent = time.Duration(info.Last_data_sent) * time.Millisecond
		s.lastHeard = time.Duration(info.Last_ack_recv) * time.Millisecond
		s.untilRepeat = time.Duration(info.Rto)*time.Microsecond - s.lastSent
		s.roundTrip = time.Duration(info.Rtt) * time.Microsecond
	})
	return s, ok
}

// hurryTCPLine has the kernel send a keepalive packet now, if the connection has been silent for a second.
func hurryTCPLine(socket syscall.RawConn) bool { return keepTCPLine(socket, time.Second) }

// restTCPLine brings back what every connection to a node starts with, in both cores. asleep: none before the next morning.
func restTCPLine(socket syscall.RawConn, asleep bool) {
	idle := miniKeepAlive.Idle
	if asleep {
		idle = miniAsleepKeepAlive
	}
	keepTCPLine(socket, idle)
}

func keepTCPLine(socket syscall.RawConn, idle time.Duration) bool {
	var err error
	if e := socket.Control(func(fd uintptr) {
		err = unix.SetsockoptInt(int(fd), unix.IPPROTO_TCP, unix.TCP_KEEPIDLE, int(idle/time.Second))
	}); e != nil {
		return false
	}
	return err == nil
}
