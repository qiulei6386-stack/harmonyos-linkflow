//go:build singbox && with_utls

package engine

import (
	"context"
	"crypto/ecdh"
	"crypto/rand"
	"crypto/tls"
	"encoding/base64"
	"errors"
	"io"
	"net"
	"net/netip"
	"strings"
	"testing"
	"time"

	sbtls "github.com/sagernet/sing-box/common/tls"
	"github.com/sagernet/sing-box/option"
	"github.com/sagernet/sing-vmess/vless"
	"github.com/sagernet/sing/common/logger"
	M "github.com/sagernet/sing/common/metadata"
	N "github.com/sagernet/sing/common/network"
	minibox "linkflow.local/mini-box"
)

// No forwarding or resolution. Only the local client and a one-shot library
// peer exchange a fixed payload. All test material is ephemeral or synthetic.
type miniLoopbackEcho struct{ answered bool }

func (h *miniLoopbackEcho) NewConnectionEx(_ context.Context, c net.Conn, _, dst M.Socksaddr, _ N.CloseHandlerFunc) {
	if dst.String() != "198.51.100.8:443" {
		return
	}
	buf := make([]byte, 7)
	if _, err := io.ReadFull(c, buf); err != nil || string(buf) != "request" {
		return
	}
	n, err := c.Write([]byte("response"))
	h.answered = n == 8 && err == nil
}

func (*miniLoopbackEcho) NewPacketConnectionEx(_ context.Context, c N.PacketConn, _, _ M.Socksaddr, _ N.CloseHandlerFunc) {
	_ = c.Close()
}

// Both listeners are IPv4 loopback only. Even when routing fails the direct
// substitute is an in-memory pipe, never a system dial to the fixture address.
func TestMiniLocalRealityExchange(t *testing.T) {
	modes := []string{"raw"}
	if miniVisionLinked {
		modes = append(modes, "vision")
	}
	for _, mode := range modes {
		t.Run(mode, func(t *testing.T) {
			opts := testVLESSOptions()
			if mode == "raw" {
				opts.Flow = ""
			}
			key, err := ecdh.X25519().GenerateKey(rand.Reader)
			if err != nil {
				t.Fatal("generate ephemeral fixture")
			}
			opts.PublicKey = base64.RawURLEncoding.EncodeToString(key.PublicKey().Bytes())
			doc := strings.Replace(testVLESSDocument(), testVLESSKey(), opts.PublicKey, 1)
			doc = strings.Replace(doc, miniVisionFlow, opts.Flow, 1)
			plan := testRuleSetDir(t, "overseas_proxy")
			doc = strings.Replace(doc, `"policy":"global_proxy"`, `"policy":"overseas_proxy","routing":`+string(mustJSON(t, plan)), 1)
			report, spec := runtimeConfig(doc)
			if !report.Valid || spec == nil || spec.Routing == nil {
				t.Fatal("adapter preflight")
			}
			ctx, cancel := context.WithTimeout(context.Background(), 6*time.Second)
			defer cancel()
			deadline, _ := ctx.Deadline()
			target, err := tls.Listen("tcp4", "127.0.0.1:0", &tls.Config{
				Certificates: []tls.Certificate{vlessTestCertificate(t, opts.ServerName)},
				MinVersion:   tls.VersionTLS13, NextProtos: []string{"h2", "http/1.1"},
			})
			if err != nil {
				t.Fatal(err)
			}
			defer target.Close()
			endpoint, err := net.Listen("tcp4", "127.0.0.1:0")
			if err != nil {
				t.Fatal(err)
			}
			defer endpoint.Close()
			inbound := option.InboundTLSOptions{Enabled: true, ServerName: opts.ServerName, Reality: &option.InboundRealityOptions{
				Enabled: true, PrivateKey: base64.RawURLEncoding.EncodeToString(key.Bytes()), ShortID: []string{opts.ShortID},
				Handshake: option.InboundRealityHandshakeOptions{ServerOptions: option.ServerOptions{
					Server: "127.0.0.1", ServerPort: uint16(target.Addr().(*net.TCPAddr).Port),
				}},
			}}
			server, err := sbtls.NewRealityServer(ctx, nil, inbound)
			if err != nil {
				t.Fatal("create local server")
			}
			defer server.Close()
			if err := server.Start(); err != nil {
				t.Fatal("start local server")
			}
			if err := endpoint.(*net.TCPListener).SetDeadline(deadline); err != nil {
				t.Fatal(err)
			}
			targetDone := make(chan struct{})
			go func() {
				defer close(targetDone)
				c, err := target.Accept()
				if err != nil {
					return
				}
				defer c.Close()
				_ = c.SetDeadline(deadline)
				_, _ = io.Copy(io.Discard, c)
			}()
			defer func() { target.Close(); <-targetDone }()
			verdict := make(chan string, 1)
			go func() {
				raw, err := endpoint.Accept()
				if err != nil {
					verdict <- "no local connection"
					return
				}
				defer raw.Close()
				_ = raw.SetDeadline(deadline)
				secure, err := sbtls.ServerHandshake(ctx, raw, server)
				if err != nil {
					verdict <- "local handshake failed"
					return
				}
				_ = secure.SetDeadline(deadline)
				sink := &miniLoopbackEcho{}
				svc := vless.NewService[int](logger.NOP(), sink)
				svc.UpdateUsers([]int{1}, []string{opts.UUID}, []string{opts.Flow})
				if err := svc.NewConnection(ctx, secure, M.Socksaddr{}, nil); err != nil || !sink.answered {
					verdict <- "local service did not echo"
					return
				}
				verdict <- "ok"
			}()
			dial, err := newMiniVLESSOutbound(spec.VLESS, func(ctx context.Context, network, addr string) (net.Conn, error) {
				if network != "tcp" || addr != opts.Endpoint.String() {
					return nil, errors.New("unexpected fixture request")
				}
				return (&net.Dialer{}).DialContext(ctx, "tcp4", endpoint.Addr().String())
			})
			if err != nil {
				t.Fatal("construct adapter")
			}
			// Use the rules read from the same checked document as the adapter.
			cfg := miniConfig(*spec)
			inst := &miniInstance{registry: NewConnectionRegistry(DefaultHalfCloseLinger)}
			direct := make(chan miniDial, 2)
			engine, err := minibox.Open(cfg, minibox.Outbounds{Direct: inst.track(miniFakeOutbounds(direct).Direct), Proxy: inst.track(dial)})
			if err != nil {
				t.Fatal(err)
			}
			defer engine.Close()
			if err := engine.UpdateNetwork("1/WIFI/wlan0", true); err != nil {
				t.Fatal(err)
			}
			addr := netip.MustParseAddrPort("198.51.100.8:443")
			c, err := engine.DialFlow(ctx, "tcp", addr, "www.bilibili.com")
			if err != nil {
				t.Fatal("direct fixture")
			}
			_ = c.Close()
			if len(direct) != 1 || (<-direct).outbound != "direct" {
				t.Fatal("direct selection")
			}
			c, err = engine.DialFlow(ctx, "tcp", addr, "chatgpt.com")
			if err != nil {
				t.Fatal("client handshake or request rejected", err)
			}
			defer c.Close()
			_ = c.SetDeadline(deadline)
			if _, err = c.Write([]byte("request")); err != nil {
				t.Fatal("client write", err)
			}
			reply := make([]byte, 8)
			_, readErr := io.ReadFull(c, reply)
			select {
			case status := <-verdict:
				if status != "ok" {
					t.Fatal(status)
				}
			case <-ctx.Done():
				t.Fatal("local server blocked")
			}
			if readErr != nil || string(reply) != "response" || len(direct) != 0 {
				t.Fatal("wrong reply or outbound", readErr)
			}
			if err = engine.UpdateNetwork("2/WIFI/wlan1", true); err != nil {
				t.Fatal(err)
			}
			if inst.registry.Snapshot().ActiveTotal != 0 {
				t.Fatal("old stream still tracked")
			}
		})
	}
}
