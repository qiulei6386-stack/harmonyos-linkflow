//go:build go1.25

package engine

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"encoding/json"
	"errors"
	"fmt"
	"io"
	"math/big"
	"net"
	"reflect"
	"slices"
	"strings"
	"sync"
	"sync/atomic"
	"testing"
	"testing/synctest"
	"time"
	"unsafe"
)

// nodeWorld is a number of nodes on a virtual clock: which of them take a connection, how long that takes, and which bring
// an answer from the resolver.
type nodeWorld struct {
	*nodeFailover
	keeper *failoverKeeper

	mu     sync.Mutex
	state  []nodeState
	asked  []string // the trials' questions, in order
	dialed []int    // the requests, by node
	open   int      // connections nobody has closed
	turns  []string
	away   bool // the network: nothing gets through, although the system says it is there
}

type nodeState struct {
	refuses bool // at once
	silent  bool // takes nothing, and does not say so
	deaf    bool // takes connections, and carries nothing
	delay   time.Duration
}

var errRefused = errors.New("connection refused")

func newNodeWorld(t *testing.T, nodes int) *nodeWorld {
	t.Helper()
	w := &nodeWorld{keeper: &failoverKeeper{}, state: make([]nodeState, nodes)}
	w.start(t)
	return w
}

// start is a core with the same document as the one before.
func (w *nodeWorld) start(t *testing.T) {
	t.Helper()
	w.nodeFailover.close()
	var tags []string
	for i := range w.state {
		tags = append(tags, fmt.Sprintf("n%d", i))
	}
	w.nodeFailover = newNodeFailover(t.Context(), w.keeper.memoryFor("a document", tags), func(ctx context.Context, node int) error {
		w.mu.Lock()
		w.asked = append(w.asked, fmt.Sprintf("n%d", node))
		w.mu.Unlock()
		return w.reach(ctx, node, true)
	})
	w.turned = func(from, to int) { // without the failover's lock
		w.mu.Lock()
		defer w.mu.Unlock()
		w.turns = append(w.turns, fmt.Sprintf("n%d-n%d", from, to))
	}
	w.online = func() bool { return true }
}

func (w *nodeWorld) set(node int, s nodeState) {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.state[node] = s
}

func (w *nodeWorld) reach(ctx context.Context, node int, through bool) error {
	w.mu.Lock()
	s, away := w.state[node], w.away
	w.mu.Unlock()
	if away || s.silent || through && s.deaf {
		<-ctx.Done()
		return ctx.Err()
	}
	if s.delay > 0 {
		select {
		case <-time.After(s.delay):
		case <-ctx.Done():
			return ctx.Err()
		}
	}
	if s.refuses {
		return errRefused
	}
	return nil
}

// request is what an application asks for, with a limit as the nodes' own dialers have it.
func (w *nodeWorld) request(limit time.Duration) (node int, took time.Duration, err error) {
	began := time.Now()
	_, a, err := carry(context.Background(), w.nodeFailover, false, true, func(ctx context.Context, node int) (int, error) {
		w.mu.Lock()
		w.dialed = append(w.dialed, node)
		w.mu.Unlock()
		ctx, cancel := context.WithTimeout(ctx, limit)
		defer cancel()
		if err := w.reach(ctx, node, false); err != nil {
			return 0, err
		}
		w.mu.Lock()
		w.open++
		w.mu.Unlock()
		return node, nil
	}, func(int) {
		w.mu.Lock()
		w.open--
		w.mu.Unlock()
	})
	if err == nil {
		w.mu.Lock()
		w.open--
		w.mu.Unlock()
	}
	return a.node, time.Since(began), err
}

func (w *nodeWorld) expect(t *testing.T, node int, changes, trials uint64) {
	t.Helper()
	synctest.Wait()
	r := w.stats()
	if r.Node != fmt.Sprintf("n%d", node) || r.Changes != changes || r.Trials != trials {
		t.Errorf("%+v, want n%d after %d changes and %d trials", *r, node, changes, trials)
	}
	if w.open != 0 {
		t.Errorf("%d connections were left open", w.open)
	}
}

// fails has a request fail every so often until the time is over, and tells when one got through.
func (w *nodeWorld) fails(pause, limit, total time.Duration) (node int, after time.Duration) {
	began := time.Now()
	for time.Since(began) < total {
		if node, _, err := w.request(limit); err == nil {
			return node, time.Since(began)
		}
		time.Sleep(pause)
	}
	return -1, time.Since(began)
}

func failoverTest(t *testing.T, name string, run func(t *testing.T)) {
	t.Helper()
	t.Run(name, func(t *testing.T) { synctest.Test(t, run) })
}

// The phone is locked and the page frozen. The node takes no connections any more; an application asks again and again. It
// went on failing until somebody unlocked the phone.
func TestDeadNodeIsReplaced(t *testing.T) {
	for _, tc := range []struct {
		name   string
		dead   nodeState
		pause  time.Duration
		within time.Duration
	}{
		{"it refuses", nodeState{refuses: true}, 2 * time.Second, 20 * time.Second},
		{"it is silent", nodeState{silent: true}, 2 * time.Second, 25 * time.Second},
		{"asked rarely", nodeState{silent: true}, 4 * time.Minute, 9 * time.Minute},
	} {
		failoverTest(t, tc.name, func(t *testing.T) {
			w := newNodeWorld(t, 3)
			w.set(0, tc.dead)
			node, after := w.fails(tc.pause, 5*time.Second, time.Hour)
			t.Logf("the first request that got through: node %d after %v", node, after)
			if node != 1 || after > tc.within {
				t.Errorf("node %d after %v, want 1 within %v", node, after, tc.within)
			}
			w.expect(t, 1, 1, 1)
			if r := w.stats(); r.From != "n0" || r.Reason != "connection" || r.AtMs != time.Now().UnixMilli() && tc.dead.refuses {
				t.Errorf("%+v", *r)
			}
			if !slices.Equal(w.turns, []string{"n0-n1"}) {
				t.Errorf("turns %v", w.turns)
			}
			for range 5 {
				if node, took, err := w.request(5 * time.Second); node != 1 || err != nil || took != 0 {
					t.Errorf("then node %d, %v after %v", node, err, took)
				}
			}
		})
	}
}

// The request that finds the node dead for the third time gets through itself: the application may not come again for long.
func TestRequestWaitsForTheOutcome(t *testing.T) {
	failoverTest(t, "", func(t *testing.T) {
		w := newNodeWorld(t, 2)
		w.set(0, nodeState{silent: true})
		w.set(1, nodeState{delay: 300 * time.Millisecond})
		for range 2 {
			if _, took, err := w.request(5 * time.Second); err == nil || took != 5*time.Second {
				t.Fatalf("%v after %v", err, took)
			}
			time.Sleep(10 * time.Minute)
		}
		node, took, err := w.request(10 * time.Second)
		if want := failoverSlow + failoverFair + 300*time.Millisecond; node != 1 || err != nil || took != want {
			t.Errorf("node %d, %v after %v, want 1 after %v", node, err, took, want)
		}
		w.expect(t, 1, 1, 1)
	})
	failoverTest(t, "but not for ever", func(t *testing.T) {
		w := newNodeWorld(t, 2)
		w.set(0, nodeState{refuses: true})
		w.set(1, nodeState{silent: true})
		for range 2 {
			w.request(5 * time.Second)
			time.Sleep(time.Minute)
		}
		if _, took, err := w.request(10 * time.Second); err != errRefused || took != failoverPatience {
			t.Errorf("%v after %v", err, took)
		}
	})
	failoverTest(t, "nor when its application has gone", func(t *testing.T) {
		w := newNodeWorld(t, 2)
		w.set(0, nodeState{silent: true})
		w.set(1, nodeState{silent: true})
		for range 4 {
			ctx, cancel := context.WithTimeout(t.Context(), 4*time.Second)
			began := time.Now()
			_, _, err := carry(ctx, w.nodeFailover, false, true, func(ctx context.Context, node int) (int, error) { return 0, w.reach(ctx, node, false) }, func(int) {})
			if took := time.Since(began); took != 4*time.Second || !errors.Is(err, context.DeadlineExceeded) {
				t.Errorf("%v after %v", err, took)
			}
			cancel()
			time.Sleep(10 * time.Second)
		}
		time.Sleep(failoverCheck)
		w.expect(t, 0, 0, 1)
	})
}

// None of this is a dead node.
func TestNodeIsNotGivenUpFor(t *testing.T) {
	const limit = 5 * time.Second
	for _, tc := range []struct {
		name string
		run  func(t *testing.T, w *nodeWorld)
	}{
		{"a restart", func(t *testing.T, w *nodeWorld) {
			w.set(0, nodeState{refuses: true})
			for range 14 {
				w.request(limit)
				time.Sleep(time.Second)
			}
			w.set(0, nodeState{})
			for range 30 {
				if node, _, err := w.request(limit); node != 0 || err != nil {
					t.Fatalf("node %d, %v", node, err)
				}
				time.Sleep(time.Second)
			}
		}},
		{"two failures, however long apart", func(t *testing.T, w *nodeWorld) {
			w.set(0, nodeState{silent: true})
			w.request(limit)
			time.Sleep(time.Hour)
			w.request(limit)
		}},
		{"a page's twenty requests at once", func(t *testing.T, w *nodeWorld) {
			w.set(0, nodeState{silent: true})
			for range 2 {
				var wg sync.WaitGroup
				for i := range 20 {
					wg.Go(func() {
						time.Sleep(time.Duration(i) * 200 * time.Millisecond)
						w.request(limit)
					})
				}
				wg.Wait()
				time.Sleep(20 * time.Second)
			}
		}},
		{"failures between successes", func(t *testing.T, w *nodeWorld) {
			for range 50 {
				for range 2 {
					w.set(0, nodeState{refuses: true})
					w.request(limit)
					time.Sleep(10 * time.Second)
				}
				w.set(0, nodeState{})
				w.request(limit)
				time.Sleep(10 * time.Second)
			}
		}},
		{"requests their applications gave up", func(t *testing.T, w *nodeWorld) {
			w.set(0, nodeState{silent: true})
			for range 20 {
				ctx, cancel := context.WithCancel(t.Context())
				time.AfterFunc(4*time.Second, cancel)
				_, _, err := carry(ctx, w.nodeFailover, false, true, func(ctx context.Context, node int) (int, error) { return 0, w.reach(ctx, node, false) }, func(int) {})
				if !errors.Is(err, context.Canceled) {
					t.Fatal(err)
				}
				time.Sleep(10 * time.Second)
			}
		}},
		{"requests with little patience", func(t *testing.T, w *nodeWorld) {
			w.set(0, nodeState{delay: 2 * time.Second})
			for range 20 {
				ctx, cancel := context.WithTimeout(t.Context(), time.Second)
				_, _, _ = carry(ctx, w.nodeFailover, false, true, func(ctx context.Context, node int) (int, error) { return 0, w.reach(ctx, node, false) }, func(int) {})
				cancel()
				time.Sleep(10 * time.Second)
			}
		}},
		{"a phone without a network", func(t *testing.T, w *nodeWorld) {
			w.set(0, nodeState{refuses: true})
			w.online = func() bool { return false }
			w.fails(10*time.Second, limit, 10*time.Minute)
		}},
		{"a phone that changes its network all the time", func(t *testing.T, w *nodeWorld) {
			w.set(0, nodeState{refuses: true})
			for range 20 {
				w.request(limit)
				time.Sleep(6 * time.Second)
				w.request(limit)
				time.Sleep(6 * time.Second)
				w.changed(true)
			}
		}},
		{"what began on another network", func(t *testing.T, w *nodeWorld) {
			w.set(0, nodeState{silent: true})
			for range 5 {
				go w.request(12 * time.Second)
				time.Sleep(6 * time.Second)
				w.changed(false)
				time.Sleep(10 * time.Second)
			}
		}},
		{"a failover the user turned off", func(t *testing.T, w *nodeWorld) {
			w.keeper.follow(nodeOrder{})
			w.set(0, nodeState{refuses: true})
			w.fails(5*time.Second, limit, time.Hour)
		}},
	} {
		failoverTest(t, tc.name, func(t *testing.T) {
			w := newNodeWorld(t, 3)
			tc.run(t, w)
			w.expect(t, 0, 0, 0)
			if len(w.asked) != 0 {
				t.Errorf("asked %v", w.asked)
			}
		})
	}
}

// A trial may find that nothing is wrong with the node, or that nothing works at all. Then everything stays, and the next one
// waits.
func TestTrialThatChangesNothing(t *testing.T) {
	failoverTest(t, "the node works", func(t *testing.T) {
		w := newNodeWorld(t, 3)
		w.set(0, nodeState{refuses: true})
		for range 2 {
			w.request(5 * time.Second)
			time.Sleep(10 * time.Second)
		}
		w.nodeFailover.check = func(ctx context.Context, node int) error {
			w.set(0, nodeState{}) // it is back just now
			if node == 0 {
				time.Sleep(4900 * time.Millisecond) // slower than any backup
			}
			return nil
		}
		w.request(5 * time.Second)
		w.expect(t, 0, 0, 1)
		if r := w.stats(); r.Alarms != 1 || r.Nobody != 0 || r.From != "" || r.AtMs != 0 {
			t.Errorf("%+v", *r)
		}
	})
	failoverTest(t, "a request gets through meanwhile", func(t *testing.T) {
		w := newNodeWorld(t, 2)
		w.set(0, nodeState{silent: true})
		w.set(1, nodeState{silent: true})
		for range 2 {
			w.request(5 * time.Second)
			time.Sleep(5 * time.Second)
		}
		time.AfterFunc(failoverSlow+time.Second, func() { w.set(0, nodeState{}) })
		go w.request(20 * time.Second) // starts the trial
		time.Sleep(failoverSlow + 1500*time.Millisecond)
		if node, _, err := w.request(5 * time.Second); node != 0 || err != nil {
			t.Errorf("node %d, %v", node, err)
		}
		w.expectSoon(t, 0, 0, 1)
		if r := w.stats(); r.Alarms != 1 {
			t.Errorf("%+v", *r)
		}
	})
	failoverTest(t, "nothing works for a day", func(t *testing.T) {
		w := newNodeWorld(t, 3)
		w.mu.Lock()
		w.away = true
		w.mu.Unlock()
		w.fails(20*time.Second, 5*time.Second, 24*time.Hour)
		r := w.stats()
		t.Logf("%d trials, %d questions", r.Trials, len(w.asked))
		if r.Node != "n0" || r.Changes != 0 || r.Trials < 80 || r.Trials > 110 || r.Nobody != r.Trials {
			t.Errorf("%+v", *r)
		}
		// It comes back, and the node does not.
		w.mu.Lock()
		w.away = false
		w.mu.Unlock()
		w.set(0, nodeState{silent: true})
		if node, after := w.fails(20*time.Second, 5*time.Second, time.Hour); node != 1 || after > failoverMaxRest+30*time.Second {
			t.Errorf("node %d after %v", node, after)
		}
	})
	failoverTest(t, "another network", func(t *testing.T) {
		w := newNodeWorld(t, 2)
		w.away = true
		w.fails(20*time.Second, 5*time.Second, 6*time.Hour)
		w.mu.Lock()
		w.away = false
		w.mu.Unlock()
		w.set(0, nodeState{silent: true})
		w.changed(true)
		if node, after := w.fails(2*time.Second, 5*time.Second, time.Hour); node != 1 || after > 25*time.Second {
			t.Errorf("node %d after %v: the rest belongs to the network before", node, after)
		}
	})
}

func (w *nodeWorld) expectSoon(t *testing.T, node int, changes, trials uint64) {
	t.Helper()
	time.Sleep(30 * time.Second)
	w.expect(t, node, changes, trials)
}

// The node in use has at least five seconds to show that it works, however quick a backup is, and three times as long as a
// slow backup took.
func TestNodeInUseGetsAFairChance(t *testing.T) {
	for _, tc := range []struct {
		current, backup time.Duration
		node            int
	}{
		{4900 * time.Millisecond, 10 * time.Millisecond, 0},
		{5100 * time.Millisecond, 10 * time.Millisecond, 1},
		{8900 * time.Millisecond, 3 * time.Second, 0},
		{9100 * time.Millisecond, 3 * time.Second, 1},
	} {
		failoverTest(t, fmt.Sprintf("%v against %v", tc.current, tc.backup), func(t *testing.T) {
			w := newNodeWorld(t, 2)
			w.set(0, nodeState{refuses: true})
			w.nodeFailover.check = func(ctx context.Context, node int) error {
				select {
				case <-time.After([]time.Duration{tc.current, tc.backup}[node]):
					return nil
				case <-ctx.Done():
					return ctx.Err()
				}
			}
			for range 3 {
				w.request(time.Second)
				time.Sleep(10 * time.Second)
			}
			w.expect(t, tc.node, uint64(tc.node), 1)
		})
	}
}

// The backups are asked in the user's order. One that is dead does not hold up the next for long, and those that work are not
// all asked.
func TestBackupsAreAskedInOrder(t *testing.T) {
	for _, tc := range []struct {
		name  string
		state []nodeState // of the backups
		node  int
		asked []string
	}{
		{"the first works", []nodeState{{}, {}, {}}, 1, []string{"n0", "n1"}},
		{"the first refuses", []nodeState{{refuses: true}, {}, {}}, 2, []string{"n0", "n1", "n2"}},
		{"the first is silent", []nodeState{{silent: true}, {}, {}}, 2, []string{"n0", "n1", "n2"}},
		{"the first carries nothing", []nodeState{{deaf: true}, {refuses: true}, {}}, 3, []string{"n0", "n1", "n2", "n3"}},
		{"the first is slow, but works", []nodeState{{delay: 1900 * time.Millisecond}, {}, {}}, 1, []string{"n0", "n1"}},
		{"none does", []nodeState{{silent: true}, {refuses: true}, {deaf: true}}, 0, []string{"n0", "n1", "n2", "n3"}},
	} {
		failoverTest(t, tc.name, func(t *testing.T) {
			w := newNodeWorld(t, 4)
			w.set(0, nodeState{refuses: true})
			for i, s := range tc.state {
				w.set(1+i, s)
			}
			for range 3 {
				w.request(5 * time.Second)
				time.Sleep(12 * time.Second)
			}
			time.Sleep(failoverCheck)
			w.expect(t, tc.node, min(uint64(tc.node), 1), 1)
			slices.Sort(w.asked[:2]) // both at once
			if !slices.Equal(w.asked, tc.asked) {
				t.Errorf("asked %v, want %v", w.asked, tc.asked)
			}
		})
	}
}

// Nodes that fail one after the other are not tried round and round.
func TestChangesAreLimited(t *testing.T) {
	failoverTest(t, "", func(t *testing.T) {
		w := newNodeWorld(t, 9)
		began := time.Now()
		var at []time.Duration
		w.turned = func(_, to int) {
			at = append(at, time.Since(began).Round(time.Second))
			w.set(to, nodeState{refuses: true}) // as soon as it is used
		}
		w.set(0, nodeState{refuses: true})
		w.fails(5*time.Second, 5*time.Second, 100*time.Minute)
		t.Logf("changes after %v", at)
		for i := range at {
			n := 0 // changes in the half hour before
			for _, earlier := range at[:i] {
				n += boolInt(at[i]-earlier < failoverWindow)
			}
			if n >= failoverTurns {
				t.Errorf("change %d is the fourth in half an hour", i)
			} else if n > 0 && at[i]-at[i-1] < failoverCooldown<<(n-1) {
				t.Errorf("change %d came %v after the last, and that one was the %d. in half an hour", i, at[i]-at[i-1], n)
			}
		}
		if len(at) < 6 || at[0] > 20*time.Second {
			t.Errorf("%d changes, the first after %v", len(at), at[0])
		}
	})
	failoverTest(t, "back to the selected node, when that one works again and the backup does not", func(t *testing.T) {
		w := newNodeWorld(t, 2)
		w.set(0, nodeState{refuses: true})
		if node, _ := w.fails(5*time.Second, 5*time.Second, time.Minute); node != 1 {
			t.Fatalf("node %d", node)
		}
		w.set(0, nodeState{})
		for range 100 { // the backup works: nothing changes by itself
			w.request(5 * time.Second)
			time.Sleep(time.Minute)
		}
		w.expect(t, 1, 1, 1)
		w.set(1, nodeState{refuses: true})
		if node, after := w.fails(5*time.Second, 5*time.Second, time.Minute); node != 0 || after > 20*time.Second {
			t.Errorf("node %d after %v", node, after)
		}
		if r := w.stats(); r.From != "n1" || r.Changes != 2 {
			t.Errorf("%+v", *r)
		}
	})
	failoverTest(t, "a node that has just failed is not asked again", func(t *testing.T) {
		w := newNodeWorld(t, 2)
		w.set(0, nodeState{refuses: true})
		w.fails(5*time.Second, 5*time.Second, time.Minute)
		w.set(0, nodeState{})
		time.Sleep(failoverCooldown)
		w.set(1, nodeState{refuses: true})
		node, after := w.fails(5*time.Second, 5*time.Second, time.Hour)
		if node != 0 || after < failoverSkip-failoverCooldown-time.Minute || after > failoverSkip {
			t.Errorf("node %d after %v", node, after)
		}
	})
}

// The user's word counts at any time: a node that was taken back is not even asked, and does not stand in the way of the next.
// What happens while the user keeps the node is not held against it later.
func TestWhatTheUserAllowsCounts(t *testing.T) {
	failoverTest(t, "the first backup was taken back", func(t *testing.T) {
		w := newNodeWorld(t, 3)
		w.keeper.follow(nodeOrder{allowed: []string{"n0", "n2"}})
		w.set(0, nodeState{refuses: true})
		if node, after := w.fails(5*time.Second, 5*time.Second, time.Hour); node != 2 || after > 20*time.Second {
			t.Errorf("node %d after %v", node, after)
		}
		w.expect(t, 2, 1, 1)
		if slices.Contains(w.asked, "n1") || slices.Contains(w.dialed, 1) {
			t.Errorf("asked %v, used %v", w.asked, w.dialed)
		}
	})
	failoverTest(t, "turned off when it had begun to fail, and later on again", func(t *testing.T) {
		w := newNodeWorld(t, 2)
		w.set(0, nodeState{refuses: true})
		for range 2 {
			w.request(5 * time.Second)
			time.Sleep(10 * time.Second)
		}
		w.keeper.follow(nodeOrder{})
		w.set(0, nodeState{})
		w.request(5 * time.Second)
		w.keeper.follow(nodeOrder{allowed: []string{"n0", "n1"}})
		w.set(0, nodeState{refuses: true})
		w.request(5 * time.Second)
		w.expect(t, 0, 0, 0)
	})
	failoverTest(t, "turned off, and later on again", func(t *testing.T) {
		w := newNodeWorld(t, 2)
		w.keeper.follow(nodeOrder{})
		w.set(0, nodeState{refuses: true})
		w.fails(5*time.Second, 5*time.Second, 10*time.Minute)
		if w.begin().wary {
			t.Error("a request is watched although nothing can come of it")
		}
		w.set(0, nodeState{})
		if _, _, err := w.request(5 * time.Second); err != nil {
			t.Fatal(err)
		}
		w.keeper.follow(nodeOrder{allowed: []string{"n0", "n1"}})
		w.set(0, nodeState{refuses: true})
		w.request(5 * time.Second)
		w.expect(t, 0, 0, 0)
		if node, after := w.fails(5*time.Second, 5*time.Second, time.Hour); node != 1 || after > 20*time.Second {
			t.Errorf("node %d after %v", node, after)
		}
	})
}

// The network changes, or the core ends, while a trial is under way: what it finds is not worth anything.
func TestTrialEndsWithItsNetwork(t *testing.T) {
	for _, tc := range []struct {
		name string
		do   func(w *nodeWorld)
	}{
		{"another network", func(w *nodeWorld) { w.changed(true) }},
		{"the connections are reset", func(w *nodeWorld) { w.changed(false) }},
		{"the core stops", func(w *nodeWorld) { w.close() }},
		{"the user turns it off", func(w *nodeWorld) { w.keeper.follow(nodeOrder{}) }},
		{"the user removes the backup", func(w *nodeWorld) { w.keeper.follow(nodeOrder{allowed: []string{"n0", "n2"}}) }},
	} {
		failoverTest(t, tc.name, func(t *testing.T) {
			w := newNodeWorld(t, 3)
			w.set(0, nodeState{silent: true})
			for range 2 {
				w.request(5 * time.Second)
				time.Sleep(10 * time.Second)
			}
			go w.request(20 * time.Second)
			time.Sleep(failoverSlow + time.Second) // the backup has passed, the node in use is not done yet
			if r := w.stats(); r.Trials != 1 || r.Changes != 0 {
				t.Fatalf("%+v", *r)
			}
			tc.do(w)
			time.Sleep(time.Minute)
			w.expect(t, 0, 0, 1)
			if r := w.stats(); r.Nobody != 0 || r.Alarms != 0 {
				t.Errorf("a trial that was not finished has a result: %+v", *r)
			}
			if len(w.turns) != 0 {
				t.Errorf("turns %v", w.turns)
			}
		})
	}
}

// A core takes the place of another to recover the connection. It goes on with the node the last one had found, and with
// what the user has said since. Connecting anew starts with the node the user selected.
func TestFailoverOutlivesItsCore(t *testing.T) {
	failoverTest(t, "", func(t *testing.T) {
		w := newNodeWorld(t, 3)
		w.set(0, nodeState{refuses: true})
		w.fails(5*time.Second, 5*time.Second, time.Minute)
		w.expect(t, 1, 1, 1)
		old := w.nodeFailover
		w.start(t)
		w.expect(t, 1, 1, 1)
		if old.failed(attempt{node: 1, began: time.Now()}, true, true, true) != nil || w.memory.dials.count != 0 {
			t.Error("the old core still counts")
		}
		w.keeper.follow(nodeOrder{first: "n2"}) // what another process knew is older than what this one remembers
		w.keeper.follow(nodeOrder{allowed: []string{"n0", "n2"}})
		w.start(t)
		if r := w.stats(); r.Node != "n1" || r.Backups != 2 {
			t.Errorf("%+v", *r)
		}
		w.keeper.follow(nodeOrder{allowed: []string{"n1", "n2"}}) // the user took back the one that was selected
		w.start(t)
		if r := w.stats(); r.Node != "n1" || r.Backups != 1 {
			t.Errorf("%+v", *r)
		}
		w.keeper.follow(nodeOrder{})
		w.start(t)
		if r := w.stats(); r.Node != "n1" || r.Backups != 0 {
			t.Errorf("%+v", *r)
		}
		w.keeper.follow(nodeOrder{begin: true})
		w.start(t)
		if r := w.stats(); r.Node != "n0" || r.Backups != 2 || r.Changes != 0 {
			t.Errorf("%+v", *r)
		}
		if other := w.keeper.memoryFor("another document", []string{"n0", "n1", "n2"}); other == w.memory {
			t.Error("another document goes on with this one's memory")
		}
	})
	failoverTest(t, "failures before it count", func(t *testing.T) {
		w := newNodeWorld(t, 2)
		w.set(0, nodeState{refuses: true})
		for range 2 {
			w.request(5 * time.Second)
			time.Sleep(10 * time.Second)
		}
		w.start(t)
		if node, _, err := w.request(5 * time.Second); node != 1 || err != nil {
			t.Errorf("node %d, %v", node, err)
		}
	})
}

// The device was suspended: Go's clock stood still, the wall clock did not.
func TestElapsedCountsSuspension(t *testing.T) {
	then := time.Now()
	now := then.Add(time.Second)
	if d := elapsed(now, then); d != time.Second {
		t.Error(d)
	}
	awake := now.Add(time.Hour)
	(*struct { // as time.Time is
		wall uint64
		ext  int64 // Go's clock
		loc  *time.Location
	})(unsafe.Pointer(&awake)).ext -= int64(time.Hour)
	if d := awake.Sub(then); d != time.Second {
		t.Fatalf("Go's clock went on for %v", d)
	}
	if d := elapsed(awake, then); d != time.Hour+time.Second {
		t.Error(d)
	}
	if d := elapsed(now.Round(0).Add(time.Hour), then); d < time.Hour {
		t.Error(d)
	}
	if d := elapsed(now, then.Round(0).Add(time.Hour)); d > 0 { // the clock was set back
		t.Error(d)
	}
}

func TestNodesCommand(t *testing.T) {
	for _, tc := range []struct {
		text  string
		order nodeOrder
		ok    bool
	}{
		{"NODES|*", nodeOrder{begin: true}, true},
		{"NODES|= b1 ", nodeOrder{first: "b1"}, true},
		{"NODES|", nodeOrder{}, true},
		{"NODES|b1, b2 ,,", nodeOrder{allowed: []string{"b1", "b2"}}, true},
		{"NODES", nodeOrder{}, false},
		{"RESOLVERS|1.1.1.1", nodeOrder{}, false},
		{"WIFI|wlan0", nodeOrder{}, false},
	} {
		if order, ok := parseFailoverNodes(tc.text); !reflect.DeepEqual(order, tc.order) || ok != tc.ok {
			t.Errorf("%q: %+v %v", tc.text, order, ok)
		}
	}
}

// The VPN process was replaced by another one. What it says before its core starts is all that is left of the connection.
func TestConnectionGoesOnInAnotherProcess(t *testing.T) {
	tags := []string{"a", "b", "c"}
	for _, tc := range []struct {
		name   string
		orders []string
		node   int
		off    bool
		barred []bool
	}{
		{"nothing is said", nil, 0, false, []bool{false, false, false}},
		{"with the node in use", []string{"NODES|=b"}, 1, false, []bool{false, false, false}},
		{"with a node the document has no more", []string{"NODES|=z"}, 0, false, []bool{false, false, false}},
		{"and the user took one back", []string{"NODES|=b", "NODES|b,c"}, 1, false, []bool{true, false, false}},
		{"and the user turned it off", []string{"NODES|=b", "NODES|"}, 1, true, []bool{true, true, true}},
		{"the user connects", []string{"NODES|=b", "NODES|b", "NODES|*"}, 0, false, []bool{false, false, false}},
	} {
		t.Run(tc.name, func(t *testing.T) {
			var c Controller
			for _, order := range tc.orders {
				if r := c.NotifyNetworkChange(order, 0, false); !r.OK || r.ErrorMessage != "" {
					t.Fatalf("%q: %+v", order, r)
				}
			}
			m := c.nodes.memoryFor("d", tags)
			if m.node != tc.node || m.off != tc.off || !slices.Equal(m.barred, tc.barred) {
				t.Errorf("node %d, off %v, barred %v", m.node, m.off, m.barred)
			}
			if c.rawNetworkEvents != 0 {
				t.Error("counted as an event of the network")
			}
		})
	}
}

// scriptedConn is a connection to a resolver whose answers the test gives.
type scriptedConn struct {
	net.Conn
	reads  chan []byte // nil: the end
	closed chan struct{}
	once   sync.Once
}

var scriptedQuestion = make([]byte, 60) // as long as one in TLS. The greeting that comes first is longer still

func newScriptedConn() *scriptedConn {
	return &scriptedConn{reads: make(chan []byte, 8), closed: make(chan struct{})}
}

func (c *scriptedConn) Write(p []byte) (int, error) { return len(p), nil }
func (c *scriptedConn) Close() error                { c.once.Do(func() { close(c.closed) }); return nil }
func (c *scriptedConn) Read(p []byte) (int, error) {
	select {
	case b := <-c.reads:
		if b == nil {
			return 0, errors.New("the other side closed it")
		}
		return copy(p, b), nil
	case <-c.closed:
		return 0, net.ErrClosed
	}
}

// What a connection to the resolver tells of the node.
func TestResolverConnectionTellsOfTheNode(t *testing.T) {
	hello, answer := []byte{0x16, 3, 3}, []byte{0x17, 3, 3}
	errAgain := errors.New("ask again")
	for _, tc := range []struct {
		name  string
		steps string // w: write, h: handshake, a: answer, p: a website's page, 1: a second passes, e: the other side ends it, c: this side does, g: the node gave it up
		fails bool
		works bool
	}{
		{"an answer", "wh wa", false, true},
		{"an answer, and the end", "wh wa e", false, true},
		{"an answer, and this side's end after a while", "wh wa 1111 c", false, true},
		{"a second question without an answer", "wh wa w 11 c", true, false},
		{"a second question, cut off by the other side", "wh wa w e", true, false},
		{"a second question, given up at once", "wh wa w c", false, true},
		{"nothing at all", "w 11111 c", true, false},
		{"nothing, and the other side ends it", "w e", true, false},
		{"a handshake that does not go on", "wh c", true, false},
		{"a handshake, and no answer", "wh w 1 c", true, false},
		{"a website answers instead", "wp c", true, false},
		{"a website goes on answering", "wp wp c", true, false},
		{"never used", "c", false, false},
		{"the node begins anew", "wh wa w 1111 g", false, true},
		{"the node begins anew during the handshake", "w 1111 g", false, false},
	} {
		failoverTest(t, tc.name, func(t *testing.T) {
			w := newNodeWorld(t, 2)
			w.memory.lookups = failureRun{1, time.Now(), time.Now()}
			raw := newScriptedConn()
			conn := w.resolver(raw, w.begin(), errAgain)
			buffer := make([]byte, 100)
			ended := false
			for _, step := range strings.ReplaceAll(tc.steps, " ", "") {
				switch step {
				case 'w':
					_, _ = conn.Write(scriptedQuestion)
				case 'h', 'a', 'p':
					raw.reads <- map[rune][]byte{'h': hello, 'a': answer, 'p': []byte("HTTP/1.1 400")}[step]
					if _, err := conn.Read(buffer); err != nil {
						t.Fatal(err)
					}
				case '1':
					time.Sleep(time.Second)
				case 'e':
					raw.reads <- nil
					if _, err := conn.Read(buffer); err == nil {
						t.Fatal("no end")
					}
				case 'g':
					conn.(*resolverLine).Conn = brokenAgain{raw, errAgain}
					if _, err := conn.Read(buffer); err != errAgain {
						t.Fatal(err)
					}
				case 'c':
					ended = true
					_ = conn.Close()
				}
			}
			if !ended {
				_ = conn.Close()
			}
			_ = conn.Close() // again, as some do
			switch n := w.memory.lookups.count; {
			case tc.fails && n != 2-boolInt(strings.Contains(tc.steps, "a")), tc.works && n != 0, !tc.fails && !tc.works && n != 1:
				t.Errorf("%d failures", n)
			}
			if len(w.nodeFailover.resolvers) != 0 {
				t.Error("the connection is still known")
			}
		})
	}
}

type brokenAgain struct {
	*scriptedConn
	err error
}

func (c brokenAgain) Read([]byte) (int, error) { return 0, c.err }

func boolInt(b bool) int {
	if b {
		return 1
	}
	return 0
}

// The node takes every connection and carries nothing: every request to it seems to succeed. Only the resolver tells.
func TestNodeThatCarriesNothing(t *testing.T) {
	failoverTest(t, "", func(t *testing.T) {
		w := newNodeWorld(t, 2)
		w.set(0, nodeState{deaf: true})
		errAgain := errors.New("ask again")
		open := func() (*scriptedConn, net.Conn, int) {
			raw := newScriptedConn()
			conn, a, err := carry(t.Context(), w.nodeFailover, true, true, func(context.Context, int) (net.Conn, error) { return raw, nil }, func(c net.Conn) { c.Close() })
			if err != nil {
				t.Fatal(err)
			}
			conn = w.resolver(conn, a, errAgain)
			_, _ = conn.Write(scriptedQuestion)
			return raw, conn, a.node
		}
		for i := range 2 {
			_, conn, node := open()
			if node != 0 {
				t.Fatalf("question %d to node %d", i, node)
			}
			time.Sleep(9 * time.Second)
			w.request(5 * time.Second) // a site by its address: the node takes the connection
			time.Sleep(time.Second)
			_ = conn.Close()
		}
		_, late, node := open() // the third does not have to fail
		time.Sleep(failoverSlow - time.Millisecond)
		w.expect(t, 0, 0, 0)
		time.Sleep(time.Millisecond)
		w.expect(t, 0, 0, 1)
		time.Sleep(failoverFair)
		w.expect(t, 1, 1, 1)
		if r := w.stats(); r.Reason != "answer" {
			t.Errorf("%+v", *r)
		}
		if _, err := late.Read(make([]byte, 10)); node != 0 || err != errAgain {
			t.Errorf("a question that was under way: %v, node %d", err, node)
		}
		raw, conn, node := open()
		raw.reads <- []byte{0x16}
		if _, err := conn.Read(make([]byte, 10)); err != nil || node != 1 {
			t.Errorf("%v, node %d", err, node)
		}
	})
}

// The node gives a question's connection up, and the question is asked again on another one. That gives the node no more time.
// Nothing that is written on a connection that has ended is a question: HTTP/2 may still withdraw one there.
func TestQuestionThatIsAskedAgainKeepsItsTime(t *testing.T) {
	for name, trials := range map[string]uint64{"no answer": 1, "an answer": 0, "withdrawn": 0, "nothing was asked": 0} {
		failoverTest(t, name, func(t *testing.T) {
			w := newNodeWorld(t, 2)
			errAgain := errors.New("ask again")
			answered := func() (*scriptedConn, net.Conn) {
				raw := newScriptedConn()
				conn := w.resolver(raw, w.begin(), errAgain)
				for _, b := range []byte{0x16, 0x17} {
					_, _ = conn.Write(scriptedQuestion)
					raw.reads <- []byte{b}
					_, _ = conn.Read(make([]byte, 9))
				}
				return raw, conn
			}
			raw, first := answered()
			w.memory.lookups = failureRun{failoverFailures - 1, time.Now().Add(-failoverOutage), time.Now()}
			time.Sleep(time.Millisecond)
			if name != "nothing was asked" {
				_, _ = first.Write(scriptedQuestion)
			}
			time.Sleep(failoverUnheard / 2)
			if name != "withdrawn" {
				first.(*resolverLine).Conn = brokenAgain{raw, errAgain}
				if _, err := first.Read(make([]byte, 9)); err != errAgain {
					t.Fatal(err)
				}
				_, _ = first.Write(scriptedQuestion)
			}
			_ = first.Close()
			if name == "an answer" {
				_, second := answered()
				defer second.Close()
			}
			time.Sleep(failoverSlow - failoverUnheard/2 - time.Millisecond)
			w.expect(t, 0, 0, 0)
			time.Sleep(time.Millisecond)
			w.expect(t, 0, 0, trials)
			time.Sleep(failoverSlow)
			w.expect(t, 0, 0, trials)
		})
	}
}

// The other side ends the connection under a question, and that is one failure too many. The question waits for the outcome,
// as a request does that finds no connection, and is asked again if another node takes over.
func TestQuestionThatIsCutOffWaitsForTheOutcome(t *testing.T) {
	errAgain := errors.New("ask again")
	for _, tc := range []struct {
		name     string
		failures int
		backup   nodeState
		patience time.Duration
		after    time.Duration
		again    bool
		node     int
	}{
		{"another node takes over", failoverFailures - 1, nodeState{}, time.Minute, failoverFair, true, 1},
		{"nobody answers", failoverFailures - 1, nodeState{deaf: true}, time.Minute, failoverCheck, false, 0},
		{"nobody waits any more", failoverFailures - 1, nodeState{}, time.Second, time.Second, false, 0},
		{"the node is not suspected", 0, nodeState{}, time.Minute, 0, false, 0},
	} {
		failoverTest(t, tc.name, func(t *testing.T) {
			w := newNodeWorld(t, 2)
			w.set(0, nodeState{deaf: true})
			w.set(1, tc.backup)
			if tc.failures > 0 {
				w.memory.lookups = failureRun{tc.failures, time.Now().Add(-failoverOutage), time.Now()}
			}
			time.Sleep(time.Millisecond)
			raw := newScriptedConn()
			conn := w.resolver(raw, w.begin(), errAgain)
			_, _ = conn.Write(scriptedQuestion)
			raw.reads <- nil
			began := time.Now()
			gone := time.AfterFunc(tc.patience, func() { _ = conn.Close() })
			_, err := conn.Read(make([]byte, 9))
			gone.Stop()
			if took := time.Since(began); took != tc.after || err == nil || (err == errAgain) != tc.again {
				t.Errorf("%v after %v", err, took)
			}
			if n := w.current(); n != tc.node {
				t.Errorf("node %d is in use", n)
			}
			_ = conn.Close()
		})
	}
}

// A shared connection to the resolver lives for hours. What fails on it is the question, and that is what counts: neither
// did the outage begin with the connection, nor is the failure an old one.
func TestQuestionOnAnOldConnection(t *testing.T) {
	failoverTest(t, "", func(t *testing.T) {
		w := newNodeWorld(t, 2)
		answered := func() (*scriptedConn, net.Conn) {
			raw := newScriptedConn()
			conn := w.resolver(raw, w.begin(), errors.New("ask again"))
			for _, b := range []byte{0x16, 0x17} {
				_, _ = conn.Write(scriptedQuestion)
				raw.reads <- []byte{b}
				_, _ = conn.Read(make([]byte, 9))
			}
			return raw, conn
		}
		_, first := answered()
		raw, second := answered()
		time.Sleep(time.Hour)
		asked := time.Now()
		_, _ = first.Write(scriptedQuestion)
		time.Sleep(5 * time.Second)
		_ = first.Close()
		if run := w.memory.lookups; run.count != 1 || !run.first.Equal(asked) {
			t.Errorf("%d failures since %v before the question", run.count, asked.Sub(run.first))
		}
		time.Sleep(time.Second)
		_, _ = second.Write(scriptedQuestion)
		time.Sleep(5 * time.Second)
		_ = second.Close()
		if n := w.memory.lookups.count; n != 2 {
			t.Errorf("%d failures after two questions", n)
		}
		_ = raw
		w.expect(t, 0, 0, 0)

		// The connections were not cut when the network was reset. An answer on one of them is as good as any.
		raw, third := answered()
		w.changed(false)
		time.Sleep(time.Second)
		w.memory.lookups = failureRun{2, time.Now(), time.Now()}
		_, _ = third.Write(scriptedQuestion)
		raw.reads <- []byte{0x17}
		_, _ = third.Read(make([]byte, 9))
		if n := w.memory.lookups.count; n != 0 {
			t.Errorf("%d failures after an answer", n)
		}
	})
}

// A connection that was made just before another node took over leads through the old one.
func TestResolverConnectionOfTheOldNode(t *testing.T) {
	failoverTest(t, "", func(t *testing.T) {
		w := newNodeWorld(t, 2)
		a := w.begin()
		w.memory.node = 1
		raw := newScriptedConn()
		errAgain := errors.New("ask again")
		conn := w.resolver(raw, a, errAgain)
		if _, err := conn.Read(make([]byte, 1)); err != errAgain {
			t.Error(err)
		}
	})
}

// issueCertificate signs one for an address or a name, and has roots trust it if there are any.
func issueCertificate(t *testing.T, roots *x509.CertPool, address, name string) tls.Certificate {
	t.Helper()
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	c := &x509.Certificate{SerialNumber: big.NewInt(1), NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(time.Hour), IsCA: true, BasicConstraintsValid: true}
	if address != "" {
		c.IPAddresses = []net.IP{net.ParseIP(address)}
	}
	if name != "" {
		c.DNSNames = []string{name}
	}
	der, err := x509.CreateCertificate(rand.Reader, c, c, key.Public(), key)
	if err != nil {
		t.Fatal(err)
	}
	if roots != nil {
		own, err := x509.ParseCertificate(der)
		if err != nil {
			t.Fatal(err)
		}
		roots.AddCert(own)
	}
	return tls.Certificate{Certificate: [][]byte{der}, PrivateKey: key}
}

// Some nodes pass a connection on to a website when they do not know their user, and that answers too, with a certificate
// anybody would trust. It is not the resolver's.
func TestResolverIsKnownByItsCertificate(t *testing.T) {
	roots := x509.NewCertPool()
	for _, c := range []struct {
		name        string
		certificate tls.Certificate
		is          bool
	}{
		{"the resolver", issueCertificate(t, roots, "8.8.8.8", ""), true},
		{"a website", issueCertificate(t, roots, "", "site.example.test"), false},
		{"another resolver", issueCertificate(t, roots, "1.1.1.1", ""), false},
		{"whoever says so", issueCertificate(t, nil, "8.8.8.8", ""), false},
	} {
		t.Run(c.name, func(t *testing.T) {
			near, far := net.Pipe()
			go func() {
				defer far.Close()
				_ = tls.Server(far, &tls.Config{Certificates: []tls.Certificate{c.certificate}}).HandshakeContext(t.Context())
			}()
			ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
			defer cancel()
			if err := checkResolver(ctx, near, "8.8.8.8", roots); (err == nil) != c.is {
				t.Errorf("%v", err)
			}
		})
	}
}

// lastWords holds up whoever closes a connection, between the goodbye and the end, until the other side has hung up.
type lastWords struct {
	net.Conn
	closing atomic.Bool
	ended   chan struct{} // the reader has heard of it
}

func (c *lastWords) Write(p []byte) (int, error) {
	n, err := c.Conn.Write(p)
	if c.closing.Load() {
		<-c.ended
	}
	return n, err
}

// TLS says goodbye when it closes a connection, and the resolver may hang up upon that before the rest of the closing is
// done. No answer is missing then: when the network changes, this would be the first failure on the new one.
func TestGoodbyeIsNoQuestion(t *testing.T) {
	roots := x509.NewCertPool()
	certificate := issueCertificate(t, roots, "8.8.8.8", "")
	for name, version := range map[string]uint16{"TLS 1.2": tls.VersionTLS12, "TLS 1.3": tls.VersionTLS13} {
		for _, goodbye := range []bool{true, false} {
			t.Run(fmt.Sprint(name, " goodbye=", goodbye), func(t *testing.T) {
				w := newNodeWorld(t, 2)
				near, far := net.Pipe()
				words := &lastWords{Conn: near, ended: make(chan struct{})}
				go func() { // the resolver answers the first question and hangs up upon whatever comes next
					defer far.Close()
					server, b := tls.Server(far, &tls.Config{Certificates: []tls.Certificate{certificate}, MaxVersion: version}), make([]byte, 100)
					if n, err := server.Read(b); err == nil {
						_, _ = server.Write(b[:n])
						_, _ = server.Read(b)
					}
				}()
				conn := tls.Client(w.resolver(words, w.begin(), errors.New("ask again")), &tls.Config{ServerName: "8.8.8.8", RootCAs: roots, MaxVersion: version})
				question := make([]byte, 2+12+5) // the shortest there is: its length, a header, and the root
				if _, err := conn.Write(question); err != nil {
					t.Fatal(err)
				}
				if _, err := io.ReadFull(conn, question); err != nil {
					t.Fatal(err)
				}
				go func() {
					defer close(words.ended)
					_, _ = conn.Read(make([]byte, 100))
				}()
				w.changed(true)
				want := 0
				if goodbye {
					words.closing.Store(true)
				} else {
					want = 1
					_, _ = conn.Write(question)
					<-words.ended
				}
				_ = conn.Close()
				if n := w.memory.lookups.count; n != want {
					t.Errorf("%d failures, want %d", n, want)
				}
			})
		}
	}
}

// Nothing of an address or a password goes into the report.
func TestFailoverReport(t *testing.T) {
	var f *nodeFailover
	if f.stats() != nil {
		t.Error("a report without a failover")
	}
	f.changed(true)
	f.close()
	f = newNodeFailover(t.Context(), (*failoverKeeper)(nil).memoryFor("the password", []string{"n0", "n1"}), nil)
	defer f.close()
	text, err := json.Marshal(f.stats())
	if want := `{"node":"n0","changes":0,"trials":0,"alarms":0,"nobody":0,"backups":1,"nodes":["n0","n1"]}`; err != nil || string(text) != want {
		t.Errorf("%s %v", text, err)
	}
}

// Revoking a backup while a trial is running also cancels outstanding probes
// and prevents the stagger timer from contacting the next candidate.
func TestRevocationStopsProbes(t *testing.T) {
	for _, tc := range []struct {
		name    string
		allowed []string
	}{
		{"switching disabled", nil},
		{"next candidate removed", []string{"n0", "n1"}},
	} {
		failoverTest(t, tc.name, func(t *testing.T) {
			w := newNodeWorld(t, 3)
			w.set(0, nodeState{silent: true})
			w.set(1, nodeState{silent: true})
			for range 2 {
				w.request(5 * time.Second)
				time.Sleep(10 * time.Second)
			}
			go w.request(20 * time.Second)
			time.Sleep(failoverSlow + failoverStagger/2)
			synctest.Wait()
			trial := w.begin().trial
			if trial == nil || len(w.asked) != 2 || slices.Contains(w.asked, "n2") {
				t.Fatalf("expected the stagger gap before n2, probes %v", w.asked)
			}
			w.keeper.follow(nodeOrder{allowed: []string{"n0", "n1", "n2"}})
			if w.begin().trial != trial {
				t.Fatal("repeating the same permissions canceled a running trial")
			}
			w.keeper.follow(nodeOrder{allowed: tc.allowed})
			select {
			case <-trial.done:
			default:
				t.Error("requests are still waiting on the obsolete trial")
			}
			time.Sleep(time.Minute)
			w.expect(t, 0, 0, 1)
			if slices.Contains(w.asked, "n2") {
				t.Errorf("probed the withdrawn backup: %v", w.asked)
			}
		})
	}
	failoverTest(t, "remove and immediately add a candidate back", func(t *testing.T) {
		w := newNodeWorld(t, 2)
		w.set(0, nodeState{silent: true})
		for range 2 {
			w.request(5 * time.Second)
			time.Sleep(10 * time.Second)
		}
		go w.request(20 * time.Second)
		time.Sleep(failoverSlow + time.Second)
		synctest.Wait()
		if w.begin().trial == nil || !slices.Contains(w.asked, "n1") {
			t.Fatal("the backup was not checked")
		}
		w.keeper.follow(nodeOrder{})
		w.keeper.follow(nodeOrder{allowed: []string{"n0", "n1"}})
		time.Sleep(time.Minute)
		w.expect(t, 0, 0, 1) // the result from before the revocation must not switch nodes
	})
}
