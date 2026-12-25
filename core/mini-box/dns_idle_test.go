//go:build go1.25

package minibox

import (
	"context"
	"crypto/ecdsa"
	"crypto/elliptic"
	"crypto/rand"
	"crypto/tls"
	"crypto/x509"
	"io"
	"math/big"
	"net"
	"net/netip"
	"sync"
	"testing"
	"testing/synctest"
	"time"

	"linkflow.local/mini-box/policy"
)

// open tells after how long the last connection to a resolver ended, up to a minute.
func (n *shareNode) endsAfter(t *testing.T) time.Duration {
	t.Helper()
	for began := time.Now(); time.Since(began) <= time.Minute; time.Sleep(50 * time.Millisecond) {
		synctest.Wait()
		if _, open, _ := n.took(); open == 0 {
			return time.Since(began)
		}
	}
	t.Fatal("it never ended")
	return 0
}

// While the phone is locked an unused connection ends sooner, whether it was there already or is made then.
func TestUnusedConnectionToAResolverCanEndSooner(t *testing.T) {
	const locked = 2 * time.Second
	for name, c := range map[string]struct {
		prepare func(*testing.T, *Engine)
		want    time.Duration
	}{
		"just used": {func(t *testing.T, e *Engine) {
			shareLookup(t, e, "a.test")
			e.KeepIdle(locked)
		}, locked},
		"used a second ago": {func(t *testing.T, e *Engine) {
			shareLookup(t, e, "a.test")
			time.Sleep(time.Second)
			e.KeepIdle(locked)
		}, time.Second},
		"unused for longer than that": {func(t *testing.T, e *Engine) {
			shareLookup(t, e, "a.test")
			time.Sleep(5 * time.Second)
			e.KeepIdle(locked)
		}, 0},
		"of two exits": {func(t *testing.T, e *Engine) {
			shareLookup(t, e, "a.test")
			shareLookup(t, e, "www.other.test")
			e.KeepIdle(locked)
		}, locked},
		"made later": {func(t *testing.T, e *Engine) {
			e.KeepIdle(locked)
			time.Sleep(time.Hour)
			shareLookup(t, e, "a.test")
		}, locked},
		"made after a network change": {func(t *testing.T, e *Engine) {
			e.KeepIdle(locked)
			if err := e.UpdateNetwork("another", true); err != nil {
				t.Error(err)
			}
			shareLookup(t, e, "a.test")
		}, locked},
		"unlocked again": {func(t *testing.T, e *Engine) {
			shareLookup(t, e, "a.test")
			e.KeepIdle(locked)
			time.Sleep(time.Second)
			e.KeepIdle(0)
		}, dnsShareIdle - time.Second},
		"locked twice": {func(t *testing.T, e *Engine) {
			shareLookup(t, e, "a.test")
			e.KeepIdle(locked)
			time.Sleep(time.Second)
			e.KeepIdle(locked)
		}, time.Second},
	} {
		t.Run(name, func(t *testing.T) {
			synctest.Test(t, func(t *testing.T) {
				n := &shareNode{}
				e := shareEngine(t, n)
				c.prepare(t, e)
				if got := n.endsAfter(t); got != c.want {
					t.Errorf("it ended after %v, want %v", got, c.want)
				}
				if took := shareLookup(t, e, "b.test"); took != shareSetup+shareAnswer {
					t.Errorf("the next lookup took %v", took)
				}
				_ = e.Close()
			})
		})
	}
}

// Nobody loses an answer over it.
func TestConnectionInUseIsNotCutShort(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		n := &shareNode{}
		e := shareEngine(t, n)
		for name, wait := range map[string]time.Duration{"being made": shareSetup / 2, "waiting for an answer": shareSetup + shareAnswer/2} {
			e.KeepIdle(0)
			before, _, _ := n.took()
			var all sync.WaitGroup
			all.Go(func() {
				if took := shareLookup(t, e, "a.test"); took != shareSetup+shareAnswer {
					t.Errorf("%s: the lookup took %v", name, took)
				}
			})
			time.Sleep(wait)
			e.KeepIdle(50 * time.Millisecond)
			all.Wait()
			if dials, _, _ := n.took(); dials != before+1 {
				t.Errorf("%s: %d connections for one lookup", name, dials-before)
			}
			if got := n.endsAfter(t); got != 50*time.Millisecond {
				t.Errorf("%s: it ended after %v", name, got)
			}
			e.ResetDNS() // forget the answer
		}
		_ = e.Close()
		e.KeepIdle(time.Second) // nothing is left to change
	})
}

// The resolver sends its certificates once for each exit, not with every connection.
func TestResolverSendsItsCertificatesOnce(t *testing.T) {
	resolver := netip.MustParseAddrPort("192.0.2.53:853")
	key, err := ecdsa.GenerateKey(elliptic.P256(), rand.Reader)
	if err != nil {
		t.Fatal(err)
	}
	pattern := &x509.Certificate{SerialNumber: big.NewInt(1), IPAddresses: []net.IP{resolver.Addr().AsSlice()},
		NotBefore: time.Now().Add(-time.Hour), NotAfter: time.Now().Add(time.Hour)}
	der, err := x509.CreateCertificate(rand.Reader, pattern, pattern, key.Public(), key)
	if err != nil {
		t.Fatal(err)
	}
	parsed, err := x509.ParseCertificate(der)
	if err != nil {
		t.Fatal(err)
	}
	roots := x509.NewCertPool()
	roots.AddCert(parsed)
	door, err := tls.Listen("tcp", "127.0.0.1:0", &tls.Config{Certificates: []tls.Certificate{{Certificate: [][]byte{der}, PrivateKey: key}}})
	if err != nil {
		t.Fatal(err)
	}
	defer door.Close()
	n := &shareNode{dials: map[string]int{}}
	resumed := make(chan bool, 1)
	go func() {
		for {
			c, err := door.Accept()
			if err != nil {
				return
			}
			go func() {
				if c.(*tls.Conn).Handshake() != nil {
					_ = c.Close()
					resumed <- false
					return
				}
				resumed <- c.(*tls.Conn).ConnectionState().DidResume
				n.serve(c)
			}()
		}
	}()
	dial := func(ctx context.Context, _, _ string) (net.Conn, error) {
		return (&net.Dialer{}).DialContext(ctx, "tcp", door.Addr().String())
	}
	open := func(roots *x509.CertPool) *Engine {
		e, err := Open(Config{Default: policy.Proxy, ProxyDNS: resolver, ProxyDNSTLS: true, Roots: roots,
			Rules: []policy.Rule{{Action: policy.Proxy, Outbound: "proxy-x1", Suffixes: []string{"other.test"}}}},
			Outbounds{Proxy: dial, Extra: map[string]DialFunc{"proxy-x1": dial}})
		if err != nil {
			t.Fatal(err)
		}
		e.KeepIdle(50 * time.Millisecond)
		return e
	}
	e := open(roots)
	defer e.Close()
	for _, c := range []struct {
		name string
		want bool
	}{{"a.test", false}, {"b.test", true}, {"c.test", true}, {"www.other.test", false}, {"api.other.test", true}, {"d.test", true}} {
		time.Sleep(150 * time.Millisecond) // the last connection has ended
		shareLookup(t, e, c.name)
		if got := <-resumed; got != c.want {
			t.Errorf("%s: resumed %v, want %v", c.name, got, c.want)
		}
	}
	if err := e.UpdateNetwork("another", true); err != nil {
		t.Fatal(err)
	}
	shareLookup(t, e, "e.test")
	if !<-resumed {
		t.Error("the certificates were sent again on another network")
	}
	// Another run knows nothing of this one, and one that does not trust the resolver takes no answer from it.
	stranger := open(x509.NewCertPool())
	defer stranger.Close()
	if _, err := stranger.ExchangeDNS(t.Context(), shareQuery("a.test")); err == nil || err == io.EOF {
		t.Errorf("got %v from a resolver without a valid certificate", err)
	}
	if <-resumed {
		t.Error("a session of another run")
	}
}
