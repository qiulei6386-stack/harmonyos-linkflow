//go:build singbox && (darwin || windows)

package engine

import "syscall"

// Nothing is known of a connection on other systems, and nothing is given up.
func readTCPLine(syscall.RawConn) (tcpLineState, bool) { return tcpLineState{}, false }
func hurryTCPLine(syscall.RawConn) bool                { return false }
func restTCPLine(syscall.RawConn, bool)                {}
