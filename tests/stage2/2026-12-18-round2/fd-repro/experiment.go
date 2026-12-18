// Finite, local-only diagnostic. No dialing, DNS, interface changes or input.
// All descriptors counted are in this process. os.ReadDir contributes the
// same transient directory descriptor to each reading, as in LinkFlow.
package main

import (
	"net"
	"os"
	"runtime"
)

const trials = 6

type sample struct {
	OK    bool `json:"ok"`
	FD    int  `json:"fd"`
	Delta int  `json:"delta"`
}

type result struct {
	Baseline   sample `json:"baseline"`
	Control    sample `json:"control"`
	Interfaces sample `json:"interfaces"`
	Addrs      sample `json:"addrs"`
	AfterGC    sample `json:"afterGC"`
}

func count() int {
	entries, err := os.ReadDir("/proc/self/fd")
	if err != nil {
		return -1
	}
	return len(entries)
}

func measure(before int, successful bool) sample {
	after := count()
	if before < 0 || after < 0 {
		return sample{FD: -1}
	}
	return sample{OK: successful, FD: after, Delta: after - before}
}

func run() result {
	var r result
	_ = count()
	runtime.GC()
	base := count()
	if base < 0 {
		return r
	}
	r.Baseline = sample{OK: true, FD: base}

	ok := true
	for i := 0; i < trials; i++ {
		if count() < 0 {
			ok = false
		}
	}
	r.Control = measure(base, ok)
	if !r.Control.OK {
		return r
	}

	var batch []net.Interface
	for i := 0; i < trials; i++ {
		current, err := net.Interfaces()
		if err != nil || len(current) == 0 {
			ok = false
			break
		}
		batch = current
	}
	r.Interfaces = measure(r.Control.FD, ok)
	if !r.Interfaces.OK {
		return r
	}

	// Use the same previously returned batch. Bound Addrs calls to exactly
	// six so even the unmodified binary cannot reveal the number of links.
	for i := 0; i < trials; i++ {
		if _, err := batch[i%len(batch)].Addrs(); err != nil {
			ok = false
			break
		}
	}
	r.Addrs = measure(r.Interfaces.FD, ok)
	runtime.GC()
	r.AfterGC = measure(base, ok && r.Addrs.OK)
	return r
}
