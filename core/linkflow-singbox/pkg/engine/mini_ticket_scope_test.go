//go:build singbox

package engine

import (
	"crypto/tls"
	"crypto/x509"
	"errors"
	"io"
	"net"
	"sync"
	"testing"
	"time"
)

// Exercise actual TLS handshakes over loopback. Reading a byte ensures that
// post-handshake tickets have reached the client before it dials again.
func exchangeTicket(accept func(net.Conn), cfg *tls.Config) (bool, error) {
	raw, server, err := bufferedPipe()
	if err != nil {
		return false, err
	}
	deadline := time.Now().Add(3 * time.Second)
	_ = server.SetDeadline(deadline)
	_ = raw.SetDeadline(deadline)
	done := make(chan struct{})
	go func() { defer close(done); accept(server) }()
	client := tls.Client(raw, cfg)
	var buf [1]byte
	_, err = io.ReadFull(client, buf[:])
	_ = raw.Close()
	<-done
	return client.ConnectionState().DidResume, err
}

func TestMiniTicketScope(t *testing.T) {
	const name = "tls.example.test"
	cert, roots := testCertificate(t, name)
	side := func() *transportSide {
		return &transportSide{certificate: cert, serve: func(c net.Conn) { _, _ = c.Write([]byte{1}) }}
	}
	v := transportVariant{tls: true}
	enabled := side().acceptWithTickets(v, true)
	ordinary := side().accept(v)
	makeClient := func(host string, pool *x509.CertPool) *tls.Config {
		c, err := miniTLSClient(host, "", "", pool)
		if err != nil {
			t.Fatal(err)
		}
		cfg, err := c.STDConfig()
		if err != nil {
			t.Fatal(err)
		}
		return cfg
	}
	check := func(accept func(net.Conn), cfg *tls.Config, want bool) {
		t.Helper()
		got, err := exchangeTicket(accept, cfg)
		if err != nil || got != want {
			t.Errorf("resumed=%v want=%v error=%v", got, want, err)
		}
	}
	cached := makeClient(name, roots)
	check(enabled, cached, false)
	check(enabled, cached, true)
	// A second node with the same name and trust roots must still start cold.
	check(enabled, makeClient(name, roots), false)
	other := makeClient(name, roots)
	check(ordinary, other, false)
	check(ordinary, other, false)
	for _, bad := range []*tls.Config{makeClient("wrong.example.test", roots), makeClient(name, x509.NewCertPool())} {
		got, err := exchangeTicket(enabled, bad)
		var verify *tls.CertificateVerificationError
		if got || !errors.As(err, &verify) {
			t.Errorf("unexpected authentication result resumed=%v err=%v", got, err)
		}
	}
	var wg sync.WaitGroup
	for range 8 {
		wg.Go(func() { check(enabled, cached, true) })
	}
	wg.Wait()
}
