package trojan

import (
	"crypto/tls"
	box "linkflow.local/mini-box"
	"linkflow.local/mini-box/policy"
	"testing"
	"time"
)

func TestReviewOfflineTLS(t *testing.T) {
	release := make(chan struct{})
	defer close(release)
	c := testClient(t, func(s *tls.Conn) error {
		if err := expect(s, authLine+"\x01"+ip4Dst+"\r\n"); err != nil {
			return err
		}
		<-release
		return nil
	})
	e, err := box.Open(box.Config{Default: policy.Proxy}, box.Outbounds{Proxy: c.connect})
	if err != nil {
		t.Fatal(err)
	}
	defer e.Close()
	for range 2 {
		if _, err := e.DialContext(t.Context(), "tcp", "192.0.2.1:443"); err != nil {
			t.Fatal(err)
		}
	}
	start := time.Now()
	err = e.UpdateNetwork("offline", false)
	if elapsed := time.Since(start); elapsed > time.Second || err != nil {
		t.Fatalf("offline transition of two stalled sockets took %v, result %v", elapsed, err)
	}
}
