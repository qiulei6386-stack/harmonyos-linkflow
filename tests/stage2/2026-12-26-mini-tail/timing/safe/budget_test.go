package engine

import (
	"os"
	"os/exec"
	"runtime"
	"sync"
	"testing"
)

// The host coordinator uses a fake scheduler. Only a separately pinned
// subprocess changes its own runtime in the final test.
func TestTrialSerial(t *testing.T) {
	for _, n := range []int{1, 2, 5} {
		p := 5
		set := func(k int) int {
			old := p
			if k > 0 {
				p = k
			}
			return old
		}
		b := new(trialBudget)
		defer b.stop("exit")
		if b.begin(3, set) || !b.begin(n, set) || b.begin(1, set) || new(trialBudget).begin(2, set) {
			t.Fatal("admission")
		}
		for range 400 {
			b.enter()
			b.leave()
		}
		end, reason, restored := b.finish()
		if end != n || reason != "window" || restored != 5 || b.begin(n, set) {
			t.Fatal("serial", end, reason, restored)
		}
		next := new(trialBudget)
		defer next.stop("exit")
		if !next.begin(n, set) {
			t.Fatal("next")
		}
		b.stop("stale")
		b.large()
		b.enter()
		b.leave()
		if p != n {
			t.Fatal("stale callbacks changed next owner")
		}
		next.stop("exit")
	}
}
func TestTrialGuards(t *testing.T) {
	for _, why := range []string{"large", "overlap", "stop", "foreign", "eof", "network"} {
		p := 3
		set := func(k int) int {
			old := p
			if k > 0 {
				p = k
			}
			return old
		}
		b := new(trialBudget)
		defer b.stop("exit")
		if b.begin(1, set) {
			t.Fatal("foreign runtime")
		}
		p = 5
		b.enter()
		if b.begin(1, set) {
			t.Fatal("during dial")
		}
		b.leave()
		if !b.begin(2, set) {
			t.Fatal("begin")
		}
		switch why {
		case "large":
			b.large()
		case "overlap":
			b.enter()
			b.enter()
			b.leave()
			b.leave()
		case "foreign":
			p = 4
			b.large()
		default:
			b.stop(why)
			b.stop("again")
		}
		want := 5
		if why == "foreign" {
			want = 4
		}
		if p != want || b.reason != why {
			t.Fatal(why, p, b.reason)
		}
		b.stop("exit")
	}
}
func TestTrialConcurrentStartRestore(t *testing.T) {
	for _, trigger := range []string{"large", "overlap", "stop"} {
		p := 5
		gate, release := make(chan struct{}), make(chan struct{})
		set := func(k int) int {
			old := p
			if k > 0 {
				p = k
			}
			if k == 1 {
				close(gate)
				<-release
			}
			return old
		}
		b := new(trialBudget)
		done := make(chan bool, 1)
		go func() { done <- b.begin(1, set) }()
		<-gate
		var all sync.WaitGroup
		all.Go(func() {
			switch trigger {
			case "large":
				b.large()
			case "overlap":
				b.enter()
				b.enter()
				b.leave()
				b.leave()
			case "stop":
				b.stop("stop")
			}
		})
		close(release)
		all.Wait()
		if !<-done || p != 5 || b.reason != trigger {
			t.Fatalf("lost event: %d / %s", p, b.reason)
		}
		b.stop("exit")
	}
}
func TestTrialDedicatedRuntime(t *testing.T) {
	if os.Getenv("LINKFLOW_TRIAL_HOST_PIN") != "pin-5" {
		exe, err := os.Executable()
		if err != nil {
			t.Fatal(err)
		}
		child := exec.Command(exe, "-test.run=^TestTrialDedicatedRuntime$")
		child.Env = append(os.Environ(), "GOMAXPROCS=5", "LINKFLOW_TRIAL_HOST_PIN=pin-5", "GORACE=atexit_sleep_ms=0")
		if out, err := child.CombinedOutput(); err != nil {
			t.Fatalf("child failed %v %s", err, out)
		}
		return
	}
	for _, n := range []int{1, 2, 5} {
		for _, why := range []string{"window", "large", "overlap", "stop"} {
			b := new(trialBudget)
			if !b.begin(n, runtime.GOMAXPROCS) || runtime.GOMAXPROCS(0) != n {
				t.Fatal("begin")
			}
			switch why {
			case "window":
				b.finish()
			case "large":
				b.large()
			case "overlap":
				b.enter()
				b.enter()
				b.leave()
				b.leave()
			case "stop":
				b.stop("stop")
			}
			if b.reason != why || runtime.GOMAXPROCS(0) != 5 {
				t.Fatal("bad restore")
			}
			b.stop("exit")
		}
	}
}
