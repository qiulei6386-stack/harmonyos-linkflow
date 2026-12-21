package platform

import (
	"math/rand/v2"
	"slices"
	"strconv"
	"testing"
)

// Replay the OS timeline from scratch using just the facts delivered so far.
// This reference has no loss table, high watermark, or token-based matching.
func TestDefaultLinkReference(t *testing.T) {
	rng := rand.New(rand.NewPCG(1225, 20261221))
	const histories = 5000
	const size = 16
	for i := 0; i < histories; i++ {
		var trace [size]NetworkEvent
		var received [size]bool
		for j := range trace {
			ev := available(strconv.Itoa(rng.IntN(4)), WiFi)
			switch rng.IntN(10) {
			case 0:
				ev.Kind = NetChanged
			case 1, 2:
				ev.Kind = NetLost
			case 3:
				ev.Kind = NetUnavailable
			case 4:
				ev.Default = false
			case 5:
				ev.Medium = VirtualLink
			case 6:
				ev.ID = ""
			}
			ev.Seq = uint64(j + 1)
			trace[j] = ev
		}
		s := networkState{}
		current := ""
		order := rng.Perm(size)
		for n, index := range order {
			received[index] = true
			want := ""
			for j, ev := range trace {
				if !received[j] || ev.Medium == VirtualLink {
					continue
				}
				switch ev.Kind {
				case NetUnavailable:
					want = ""
				case NetLost:
					if want == ev.ID {
						want = ""
					}
				case NetAvailable, NetChanged:
					if ev.Default && ev.ID != "" {
						want = ev.ID
					}
				}
			}
			if want != "" {
				want = NetworkToken(want)
			}
			v, token, online := s.next(trace[index])
			if (v == verdictApply) != (current != want) || (v == verdictApply && (online != (want != "") || online && token != want)) || s.online != (want != "") || (s.online && s.token != want) {
				t.Fatalf("history=%d order=%v step=%d timeline=%+v", i, order, n, trace)
			}
			current = want
			// No repeated notification may cause a second transition.
			if again, _, _ := s.next(trace[index]); again == verdictApply {
				t.Fatalf("duplicate %d/%d", i, n)
			}
		}
	}
	t.Logf("%d prefixes checked, each event repeated", histories*size)
}

func TestLossHistoryBoundAndRelease(t *testing.T) {
	var n networkState
	seqs := make([]int, 4096)
	for i := range seqs {
		seqs[i] = i + 2
	}
	rng := rand.New(rand.NewPCG(7, 12))
	rng.Shuffle(len(seqs), func(i, j int) { seqs[i], seqs[j] = seqs[j], seqs[i] })
	for _, seq := range seqs {
		n.next(NetworkEvent{Kind: NetLost, ID: strconv.Itoa(seq), Seq: uint64(seq)})
		if len(n.lost) > maxLostLinks {
			t.Fatal("unbounded history")
		}
	}
	slices.Sort(seqs)
	if len(n.lost) != maxLostLinks || n.lossFloor != uint64(seqs[len(seqs)-maxLostLinks-1]) {
		t.Fatal("wrong eviction")
	}
	for _, seq := range seqs[len(seqs)-maxLostLinks:] {
		if n.lost[NetworkToken(strconv.Itoa(seq))] != uint64(seq) {
			t.Fatal("lost newer record")
		}
	}
	n.next(NetworkEvent{Kind: NetChanged, Default: true, ID: "fresh", Seq: 5000})
	if !n.online || len(n.lost) != 0 {
		t.Fatal("current report did not recover and prune")
	}
}
