//go:build !singbox || !with_utls

package engine

// Upstream also exports NewRealityClient in reduced builds, but only as a
// stub. Syntactic validity must not make the unavailable client selectable.
const miniRealityLinked = false
const miniVisionLinked = false
