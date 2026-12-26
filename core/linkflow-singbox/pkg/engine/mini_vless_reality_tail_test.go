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

// Finishing the upload must not truncate a server response that takes longer than five seconds.
func TestMiniVLESSRealityHalfCloseKeepsRelayDeadline(t *testing.T) {
	unused := func(context.Context, string, string) (net.Conn, error) { return nil, errors.New("not used") }
	for name, c := range map[string]struct {
		flow string
		grpc bool
		tail bool
	}{"alone": {"", false, false}, "Vision": {miniVisionFlow, false, false}, "gRPC, which passes it on": {"", true, false}} {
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
	wait := miniTailQuiet + time.Second
	start := time.Now()
	if err := c.SetReadDeadline(start.Add(wait)); err != nil {
		t.Fatal(err)
	}
	if _, err := c.Read(make([]byte, 1)); !errors.Is(err, os.ErrDeadlineExceeded) || time.Since(start) < wait {
		t.Errorf("read ended after %v, want caller deadline %v: %v", time.Since(start), wait, err)
	}
}
