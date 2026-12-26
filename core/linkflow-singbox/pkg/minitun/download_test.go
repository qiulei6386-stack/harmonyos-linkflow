//go:build singbox

package minitun

import (
	"bytes"
	"errors"
	"io"
	"net"
	"sync"
	"testing"
)

// Each read ends at the next record boundary. The final read may also
// report EOF, just as a stream carrying a final partial record can.
type recordsIn struct {
	net.Conn
	left  []byte
	sizes []int
	reads []int
}

func (s *recordsIn) Read(p []byte) (int, error) {
	s.reads = append(s.reads, len(p))
	if len(s.sizes) == 0 {
		return 0, io.EOF
	}
	n := min(len(p), s.sizes[0])
	copy(p, s.left[:n])
	s.left = s.left[n:]
	s.sizes[0] -= n
	if s.sizes[0] == 0 {
		s.sizes = s.sizes[1:]
	}
	if len(s.sizes) == 0 {
		return n, io.EOF
	}
	return n, nil
}

type recordsOut struct {
	net.Conn
	data   bytes.Buffer
	stopAt int
	writes int
}

func (s *recordsOut) Write(p []byte) (int, error) {
	s.writes++
	if s.writes == s.stopAt {
		return 0, nil
	}
	return s.data.Write(p)
}
func readRecords(sizes ...int) (*recordsIn, []byte) {
	var total int
	for _, n := range sizes {
		total += n
	}
	data := make([]byte, total)
	for i := range data {
		data[i] = byte(i % 251)
	}
	return &recordsIn{sizes: sizes, left: data}, data
}
func TestDownloadRecordBoundaries(t *testing.T) {
	var budget downloadBudget
	for _, c := range []struct {
		name         string
		sizes, reads []int
	}{
		{"short", []int{52, 88}, []int{quietBuffer, quietBuffer}},
		{"thin after bulk", []int{downloadSize, downloadSize, 5, 7}, []int{quietBuffer, downloadSize, downloadSize, downloadSize, quietBuffer}},
		{"record then tail", []int{quietBuffer, 10}, []int{quietBuffer, downloadSize}},
	} {
		t.Run(c.name, func(t *testing.T) {
			in, want := readRecords(c.sizes...)
			out := new(recordsOut)
			r := relay{local: out, remote: in}
			if err := r.downloadWith(make([]byte, quietBuffer), &budget); err != io.EOF || !bytes.Equal(want, out.data.Bytes()) || budget.active.Load() != 0 {
				t.Fatalf("end %v, bytes %d, slots %d", err, out.data.Len(), budget.active.Load())
			}
			if len(in.reads) != len(c.reads) {
				t.Fatalf("reads %v", in.reads)
			}
			for i, n := range in.reads {
				if n != c.reads[i] {
					t.Fatalf("reads %v", in.reads)
				}
			}
		})
	}
	in, _ := readRecords(2 * downloadSize)
	out := &recordsOut{stopAt: 2}
	r := relay{local: out, remote: in}
	if err := r.downloadWith(make([]byte, quietBuffer), &budget); !errors.Is(err, errPassing) || budget.active.Load() != 0 || out.writes != 2 {
		t.Fatalf("failed write: %v, slots %d", err, budget.active.Load())
	}
}
func TestDownloadBusySlotsDoNotBlock(t *testing.T) {
	var budget downloadBudget
	var group sync.WaitGroup
	held := make(chan *[downloadSize]byte, 64)
	for range cap(held) {
		group.Go(func() { held <- budget.take() })
	}
	group.Wait()
	close(held)
	seen := make(map[*[downloadSize]byte]bool)
	for b := range held {
		if b != nil {
			if seen[b] {
				t.Fatal("shared buffer")
			}
			seen[b] = true
			b[0] = 1
		}
	}
	if len(seen) != downloadSlots {
		t.Fatalf("%d entered", len(seen))
	}
	in, want := readRecords(3 * downloadSize)
	out := new(recordsOut)
	r := relay{local: out, remote: in}
	if err := r.downloadWith(make([]byte, quietBuffer), &budget); err != io.EOF || !bytes.Equal(want, out.data.Bytes()) {
		t.Fatal("fallback lost bytes", err)
	}
	for _, n := range in.reads {
		if n != quietBuffer {
			t.Fatal("exceeded budget")
		}
	}
	for b := range seen {
		budget.put(b)
		if b[0] != 0 {
			t.Fatal("retained payload")
		}
	}
	if budget.active.Load() != 0 {
		t.Fatal("leaked slot")
	}
}
func TestDownloadFullRecords(t *testing.T) {
	for _, old := range []bool{true, false} {
		var budget downloadBudget
		sizes := make([]int, 12)
		for i := range sizes {
			sizes[i] = downloadSize
		}
		in, want := readRecords(sizes...)
		out := new(recordsOut)
		r := relay{local: out, remote: in}
		small := make([]byte, quietBuffer)
		var err error
		expected := 13
		if old {
			expected = 24
			large := make([]byte, 32<<10)
			for err == nil {
				var n int
				n, err = r.pass(out, in, small)
				if n == len(small) && err == nil {
					_, err = r.pass(out, in, large)
				}
			}
		} else {
			err = r.downloadWith(small, &budget)
		}
		t.Logf("alternating=%v writes=%d bytes=%d", old, out.writes, out.data.Len())
		if err != io.EOF || !bytes.Equal(want, out.data.Bytes()) || out.writes != expected || budget.active.Load() != 0 {
			t.Fatal("unexpected output", err)
		}
	}
}
