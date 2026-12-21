//go:build !singbox

package engine

const miniLinked = false

func startMiniBackend(params StartParams, _ miniSpec) (Instance, error) {
	return (&failClosedBackend{}).Start(params)
}

func newPlatformBackend() Backend {
	return &failClosedBackend{}
}
