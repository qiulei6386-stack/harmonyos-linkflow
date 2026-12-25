package engine

import (
	"encoding/json"
	"os"
	"runtime"
	"runtime/debug"
	"strconv"
	"strings"
	"syscall"
	"testing"
)

// The record tells whose memory it is: what the core allocates is in both numbers, what anything else in the process maps
// is only in the process's.
func TestProcessMemoryTellsTheCoresShare(t *testing.T) {
	const size, slack = 32 << 20, 6 << 20
	touch := func(b []byte) {
		for i := 0; i < len(b); i += 4096 {
			b[i] = 1
		}
	}
	read := func() (core, process int64) {
		m := NewController(nil).Metrics().ProcessMemory
		return int64(m.GoBytes), int64(m.AnonBytes + m.SwapBytes)
	}
	runtime.GC()
	core, process := read()
	mapped, err := syscall.Mmap(-1, 0, size, syscall.PROT_READ|syscall.PROT_WRITE, syscall.MAP_PRIVATE|syscall.MAP_ANON)
	if err != nil {
		t.Skip(err)
	}
	defer func() { _ = syscall.Munmap(mapped) }()
	touch(mapped)
	core1, process1 := read()
	if core <= 0 || core1-core > slack || process1-process < size-slack {
		t.Errorf("mapped by others: the core's went from %d to %d, the process's from %d to %d", core, core1, process, process1)
	}
	own := make([]byte, size)
	touch(own)
	core2, process2 := read()
	runtime.KeepAlive(own)
	if core2-core1 < size-slack || process2-process1 < size/2 {
		t.Errorf("allocated by the core: its went from %d to %d, the process's from %d to %d", core1, core2, process1, process2)
	}
	own = nil
	debug.FreeOSMemory()
	if core3, _ := read(); core3 > core2-size+slack {
		t.Errorf("given back by the core: its went from %d to %d", core2, core3)
	}
}

// The report tells how soon the system would end the process, as it is at that moment.
func TestMetricsTellTheRankWhenMemoryRunsShort(t *testing.T) {
	const file = "/proc/self/oom_score_adj"
	raw, err := os.ReadFile(file)
	if err != nil {
		t.Skip(err)
	}
	was, err := strconv.Atoi(strings.TrimSpace(string(raw)))
	if err != nil {
		t.Fatal(err)
	}
	set := func(rank int) error { return os.WriteFile(file, []byte(strconv.Itoa(rank)), 0) }
	defer func() { _ = set(was) }()
	for _, rank := range []int{was, 400, 500} {
		if err := set(rank); err != nil {
			t.Skip(err)
		}
		text, err := json.Marshal(NewController(nil).Metrics())
		if err != nil {
			t.Fatal(err)
		}
		var told struct{ OomScoreAdj *int }
		if err := json.Unmarshal(text, &told); err != nil || told.OomScoreAdj == nil || *told.OomScoreAdj != rank {
			t.Fatalf("at %d: %v, %v", rank, told.OomScoreAdj, err)
		}
	}
}
