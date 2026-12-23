package engine

import "crypto/sha256"

// keptNames is what a core had learned of the names behind addresses and flows, for the core that takes its place. The
// VPN process restarts a core, or opens a new tunnel for it, to recover a connection. Every application connects again
// then, to addresses it still has, and the new core had never heard of them: a request that shows no name of its own was
// judged by its address, and a chosen service left directly or through the wrong node.
//
// Only a core with the very same document takes it over: names stand for what its rules and nodes made of them. It stays
// in memory, with the times and bounds the core gives it.
type keptNames struct {
	document [sha256.Size]byte
	names    any
}

// namesFor is what the last core learned if it ran document, and nothing otherwise.
func namesFor[T any](k *keptNames, document string) *T {
	if k == nil {
		return new(T)
	}
	sum := sha256.Sum256([]byte(document))
	names, ok := k.names.(*T)
	if !ok || k.document != sum {
		names = new(T)
		k.document, k.names = sum, names
	}
	return names
}
