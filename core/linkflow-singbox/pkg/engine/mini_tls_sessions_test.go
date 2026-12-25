//go:build singbox && with_utls

package engine

import (
	"context"
	"crypto/tls"
	"crypto/x509"
	"io"
	"net"
	"testing"
	"time"

	minibox "linkflow.local/mini-box"
)

// A node sends its certificates once, not with every connection. Only a client hello that has to look like a browser's stays
// as the library makes it.
func TestMiniNodesSendTheirCertificatesOnce(t *testing.T) {
	const name = "tls.example.test"
	certificate, _ := testCertificate(t, name)
	parsed, err := x509.ParseCertificate(certificate.Certificate[0])
	if err != nil {
		t.Fatal(err)
	}
	roots := x509.NewCertPool()
	roots.AddCert(parsed)
	server := miniServer{Host: "", Endpoint: testVLESSOptions().Endpoint}
	for kind, c := range map[string]struct {
		open func(miniVLESSDialFunc) (minibox.DialFunc, error)
		want bool
	}{
		"trojan with ALPN": {func(dial miniVLESSDialFunc) (minibox.DialFunc, error) {
			return newMiniTrojanOutbound(miniTrojanOptions{Server: server, ServerName: name, Password: "synthetic password", ALPN: "h2,http/1.1"}, dial, roots)
		}, true},
		"trojan like a browser": {func(dial miniVLESSDialFunc) (minibox.DialFunc, error) {
			return newMiniTrojanOutbound(miniTrojanOptions{Server: server, ServerName: name, Password: "synthetic password", Fingerprint: "chrome"}, dial, roots)
		}, false},
		"vmess": {func(dial miniVLESSDialFunc) (minibox.DialFunc, error) {
			return newMiniVMessOutbound(miniVMessOptions{Server: server, ServerName: name, UUID: testVLESSUUID, Security: "auto", TLS: true}, dial, roots)
		}, true},
		"vless": {func(dial miniVLESSDialFunc) (minibox.DialFunc, error) {
			return newMiniVLESSTLSOutbound(miniVLESSOptions{Endpoint: server.Endpoint, ServerName: name, UUID: testVLESSUUID, TLS: true}, dial, roots)
		}, true},
		"anytls": {func(dial miniVLESSDialFunc) (minibox.DialFunc, error) {
			o, err := newMiniAnyTLSOutbound(miniAnyTLSOptions{Server: server, ServerName: name, Password: "synthetic password"}, dial, roots)
			if err != nil {
				return nil, err
			}
			t.Cleanup(o.close)
			return o.connect, nil
		}, true},
	} {
		t.Run(kind, func(t *testing.T) {
			door, err := tls.Listen("tcp", "127.0.0.1:0", &tls.Config{Certificates: []tls.Certificate{certificate}})
			if err != nil {
				t.Fatal(err)
			}
			defer door.Close()
			resumed, asked := make(chan bool, 1), make(chan struct{}, 1)
			go func() {
				for {
					c, err := door.Accept()
					if err != nil {
						return
					}
					_ = c.SetDeadline(time.Now().Add(3 * time.Second))
					if c.(*tls.Conn).Handshake() != nil {
						resumed <- false
					} else {
						resumed <- c.(*tls.Conn).ConnectionState().DidResume
						<-asked
						_, _ = c.Write(make([]byte, 64)) // no protocol's answer: the client gives up
						_ = c.(*tls.Conn).CloseWrite()
						_, _ = io.Copy(io.Discard, c)
					}
					_ = c.Close()
				}
			}()
			connect, err := c.open(func(ctx context.Context, _, _ string) (net.Conn, error) {
				return (&net.Dialer{}).DialContext(ctx, "tcp", door.Addr().String())
			})
			if err != nil {
				t.Fatal(err)
			}
			for i := range 3 {
				conn, err := connect(t.Context(), "tcp", "198.51.100.8:443")
				if err != nil {
					t.Fatal(err)
				}
				_ = conn.SetDeadline(time.Now().Add(3 * time.Second))
				_, _ = conn.Write([]byte("hello"))
				asked <- struct{}{}
				_, _ = conn.Read(make([]byte, 1))
				_ = conn.Close()
				if got := <-resumed; got != (c.want && i > 0) {
					t.Errorf("connection %d: resumed %v", i+1, got)
				}
			}
		})
	}
}
