package engine

import (
	"fmt"
	"sync"
	"sync/atomic"
)

// SocketProtectorFn binds an outbound socket fd to an active physical network.
type SocketProtectorFn func(fd int) int32

type protectorRegistry struct {
	mu            sync.RWMutex
	fn            SocketProtectorFn
	netAvailable  atomic.Bool
	success       atomic.Uint64
	failure       atomic.Uint64
	offlineAborts atomic.Uint64
}

func newProtectorRegistry() *protectorRegistry {
	r := &protectorRegistry{}
	r.netAvailable.Store(true)
	return r
}

var globalProtector = newProtectorRegistry()

func SetSocketProtector(fn SocketProtectorFn) {
	globalProtector.mu.Lock()
	globalProtector.fn = fn
	globalProtector.mu.Unlock()
}

func SetNetworkAvailable(available bool) {
	globalProtector.netAvailable.Store(available)
}

func IsNetworkAvailable() bool {
	return globalProtector.netAvailable.Load()
}

func HasSocketProtector() bool {
	globalProtector.mu.RLock()
	has := globalProtector.fn != nil
	globalProtector.mu.RUnlock()
	return has
}

func ProtectSocket(fd int) error {
	if !globalProtector.netAvailable.Load() {
		globalProtector.offlineAborts.Add(1)
		return fmt.Errorf("%s: physical network offline, aborting outbound dial on fd=%d", ErrNetworkOffline, fd)
	}
	globalProtector.mu.RLock()
	fn := globalProtector.fn
	globalProtector.mu.RUnlock()
	if fn == nil {
		globalProtector.failure.Add(1)
		return fmt.Errorf("%s: no physical socket protector registered", ErrProtectorMissing)
	}
	rc := fn(fd)
	if rc != 0 {
		globalProtector.failure.Add(1)
		return fmt.Errorf("socket protect(%d) failed rc=%d", fd, rc)
	}
	globalProtector.success.Add(1)
	return nil
}

func ProtectorStats() (uint64, uint64) {
	return globalProtector.success.Load(), globalProtector.failure.Load()
}

func ProtectorOfflineAborts() uint64 {
	return globalProtector.offlineAborts.Load()
}
