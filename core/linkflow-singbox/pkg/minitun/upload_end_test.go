//go:build singbox

package minitun

import (
	"bytes"
	"github.com/sagernet/gvisor/pkg/waiter"
	"io"
	"net"
	"testing"
)

type finalRead struct {
	net.Conn
	data  *bytes.Reader
	end   error
	reads []int
}

func (s *finalRead) ready() waiter.EventMask { return waiter.EventRdHUp | waiter.EventIn }
func (s *finalRead) Read(b []byte) (int, error) {
	s.reads = append(s.reads, len(b))
	n, err := s.data.Read(b)
	if err == io.EOF {
		return n, s.end
	}
	return n, err
}

func TestUploadReadsPastHangup(t *testing.T) {
	for _, size := range []int{0, 1, 128, 129, 65537} {
		for _, end := range []error{io.EOF, net.ErrClosed} {
			data := bytes.Repeat([]byte{0x71}, size)
			from := &finalRead{data: bytes.NewReader(data), end: end}
			to := new(recordsOut)
			r := newRelay(from, to)
			if err := r.upload(); err != end || !bytes.Equal(to.data.Bytes(), data) {
				t.Fatalf("tail %d: got %d, %v", size, to.data.Len(), err)
			}
			if from.reads[0] > 128 || size > 128 && from.reads[1] != 32<<10 {
				t.Fatal(from.reads)
			}
		}
	}
}
