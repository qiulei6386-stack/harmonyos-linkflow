//go:build !singbox

package engine

import "fmt"

type failClosedBackend struct{}

func newPlatformBackend() Backend {
	return &failClosedBackend{}
}

func (b *failClosedBackend) IsLinked() bool {
	return false
}

func (b *failClosedBackend) Start(_ StartParams) (Instance, error) {
	return nil, fmt.Errorf("%s: upstream sing-box not compiled in (!singbox build)", ErrCoreNotLinked)
}
