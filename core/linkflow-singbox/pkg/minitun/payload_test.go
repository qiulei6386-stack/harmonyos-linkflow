//go:build singbox

package minitun

import (
	"bytes"
	"testing"

	"github.com/sagernet/gvisor/pkg/tcpip"
)

// Model the stack retaining its last reader, including after a partial write.
type retainingEndpoint struct {
	tcpip.Endpoint
	last tcpip.Payloader
	take int
}

func (e *retainingEndpoint) Write(p tcpip.Payloader, _ tcpip.WriteOptions) (int64, tcpip.Error) {
	e.last = p
	if e.take == 0 {
		return 0, &tcpip.ErrWouldBlock{}
	}
	n, _ := p.Read(make([]byte, e.take))
	return int64(n), nil
}

func TestStreamReleasesLastWrite(t *testing.T) {
	const size = 32 << 10
	for _, take := range []int{0, 1, size} {
		raw := &retainingEndpoint{take: take}
		ep := streamEndpoint{raw}
		src := bytes.NewReader(make([]byte, size))
		n, err := ep.Write(src, tcpip.WriteOptions{})
		if int(n) != take || src.Len() != size-take || (err != nil) != (take == 0) {
			t.Fatalf("requested %d, wrote %d, left %d, error %v", take, n, src.Len(), err)
		}
		if p, ok := raw.last.(*streamPayload); !ok || p.Payloader != nil {
			t.Fatalf("write of %d bytes retained the source", take)
		}
	}
}
