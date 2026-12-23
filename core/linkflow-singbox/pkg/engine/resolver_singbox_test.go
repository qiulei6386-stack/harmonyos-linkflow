//go:build singbox

package engine

import (
	"context"
	"errors"
	"io"
	"net"
	"net/http"
	"net/url"
	"sync/atomic"
	"testing"
	"time"

	mdns "github.com/miekg/dns"
	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/common/tls"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/dns"
	"github.com/sagernet/sing-box/dns/transport"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
	M "github.com/sagernet/sing/common/metadata"
)

// brokenWay opens connections that end while they are being set up.
type brokenWay struct {
	err   error
	dials atomic.Int32
}

type brokenConn struct {
	net.Conn
	err error
}

func (c brokenConn) Read([]byte) (int, error) { return 0, c.err }

func (w *brokenWay) DialContext(context.Context, string, M.Socksaddr) (net.Conn, error) {
	w.dials.Add(1)
	near, far := net.Pipe()
	go func() { _, _ = io.Copy(io.Discard, far) }()
	return brokenConn{near, w.err}, nil
}

func (w *brokenWay) ListenPacket(context.Context, M.Socksaddr) (net.PacketConn, error) {
	return nil, errors.New("not used")
}

// A question is repeated once if the session to the node was given up under it, and after no other error.
func TestResolversAskAgainOnce(t *testing.T) {
	for _, tc := range []struct {
		name  string
		err   error
		dials int32
	}{
		{"given up", errLookupGivenUp, 2},
		{"refused", io.EOF, 1},
		{"closed", net.ErrClosed, 1},
	} {
		for _, kind := range []string{C.DNSTypeTLS, C.DNSTypeHTTPS} {
			for _, async := range []bool{false, true} {
				t.Run(tc.name+" "+kind+map[bool]string{true: " async"}[async], func(t *testing.T) {
					config, err := tls.NewClientWithOptions(tls.ClientOptions{Context: t.Context(), Logger: log.NewNOPFactory().Logger(),
						ServerAddress: "192.0.2.53", Options: option.OutboundTLSOptions{Enabled: true}})
					if err != nil {
						t.Fatal(err)
					}
					way := &brokenWay{err: tc.err}
					address := M.ParseSocksaddr("192.0.2.53:853")
					about := dns.NewTransportAdapter(kind, "dns-remote", nil)
					var r adapter.DNSTransport = tlsResolver{transport.NewTLSRaw(log.NewNOPFactory().Logger(), about, way, address, config)}
					if kind == C.DNSTypeHTTPS {
						r = httpsResolver{transport.NewHTTPSRaw(about, log.NewNOPFactory().Logger(), way,
							&url.URL{Scheme: "https", Host: "192.0.2.53", Path: "/dns-query"}, http.Header{}, address, config)}
					}
					if _, ok := r.(adapter.IdleConnectionKeeper); !ok {
						t.Error("sing-box can no longer tell it to close idle connections")
					}
					defer r.Reset()
					ctx, cancel := context.WithTimeout(t.Context(), 5*time.Second)
					defer cancel()
					question := new(mdns.Msg).SetQuestion("www.example.com.", mdns.TypeA)
					failed := make(chan error, 2)
					if async {
						r.ExchangeAsync(ctx, question, func(_ *mdns.Msg, err error) { failed <- err })
					} else {
						_, err := r.Exchange(ctx, question)
						failed <- err
					}
					if err := <-failed; err == nil || ctx.Err() != nil {
						t.Errorf("%v, %v", err, ctx.Err())
					}
					want := tc.dials
					if kind == C.DNSTypeTLS {
						want++ // with its first question sing-box finds out whether the resolver allows it to share a connection
					}
					time.Sleep(50 * time.Millisecond)
					if n := way.dials.Load(); n != want {
						t.Errorf("%d connections, want %d", n, want)
					}
				})
			}
		}
	}
}
