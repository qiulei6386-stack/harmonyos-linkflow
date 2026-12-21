//go:build singbox && with_utls && race

package engine

// The pinned sing-vmess NewVisionConn terminates a race-instrumented
// process at runtime.checkptrArithmetic. Do not disable pointer checks.
// Keep RAW available and reject Vision before touching a socket.
const miniRealityLinked = true
const miniVisionLinked = false
