//go:build singbox && with_utls

package engine

import (
	"context"
	"errors"
	"net"
	"os"
	"testing"
	"time"
)

// A VLESS node with REALITY does not hear that an application has finished sending. Its connection stayed open for another
// half minute after the application had closed, and its end switched the radio on once more.
func TestMiniVLESSRealityConnectionEndsSoonAfterItsApplication(t *testing.T) {
	unused := func(context.Context, string, string) (net.Conn, error) { return nil, errors.New("not used") }
	for name, c := range map[string]struct {
		flow string
		grpc bool
		tail bool
	}{"alone": {"", false, true}, "Vision": {miniVisionFlow, false, true}, "gRPC, which passes it on": {"", true, false}} {
		o := testVLESSOptions()
		o.Flow, o.GRPC = c.flow, miniGRPC{On: c.grpc}
		d, err := newMiniVLESSLibraryDialer(o, unused)
		if err != nil {
			t.Fatal(name, err)
		}
		if d.tail != c.tail {
			t.Errorf("%s: tail %v", name, d.tail)
		}
	}

	server := startRealityTestServer(t, realityHandshakeTarget(t, nil))
	d, err := newMiniVLESSLibraryDialer(realityRawOptions(server.publicKey), server.dial)
	if err != nil {
		t.Fatal(err)
	}
	c, err := d.connect(t.Context(), "tcp", "198.51.100.20:8443")
	if err != nil {
		t.Fatal(err)
	}
	defer c.Close()
	realityEcho(t, c, "hello")
	if err := c.(interface{ CloseWrite() error }).CloseWrite(); !errors.Is(err, errors.ErrUnsupported) {
		t.Fatal(err)
	}
	_ = c.SetReadDeadline(time.Now().Add(30 * time.Second)) // as the relay does
	start := time.Now()
	if _, err := c.Read(make([]byte, 1)); !errors.Is(err, os.ErrDeadlineExceeded) || time.Since(start) < miniTailQuiet || time.Since(start) > miniTailQuiet+time.Second {
		t.Errorf("%v after %v, want the end after %v", err, time.Since(start), miniTailQuiet)
	}
}
