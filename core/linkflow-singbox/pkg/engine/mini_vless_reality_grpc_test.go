//go:build singbox && with_utls

package engine

import (
	"bytes"
	"context"
	"encoding/binary"
	"io"
	"net"
	"strings"
	"testing"
	"time"

	sbtls "github.com/sagernet/sing-box/common/tls"
	"github.com/sagernet/sing-vmess/vless"
	"github.com/sagernet/sing/common/buf"
	"github.com/sagernet/sing/common/bufio"
	"github.com/sagernet/sing/common/logger"
	M "github.com/sagernet/sing/common/metadata"
)

// VLESS inside gRPC behind REALITY, from the document to a real REALITY server with sing-box's gRPC and VLESS servers.
func TestMiniVLESSRealityInsideGRPC(t *testing.T) {
	config, publicKey := newRealityTestServerConfig(t, realityHandshakeTarget(t, nil))
	side := &transportSide{service: &nodeService{}}
	service := vless.NewService[int](logger.NOP(), side.service)
	service.UpdateUsers([]int{1}, []string{testVLESSUUID}, []string{""})
	side.serve = func(c net.Conn) { _ = service.NewConnection(context.Background(), c, M.Socksaddr{}, nil) }
	hellos := make(chan []byte, 16)
	f, dial := startNode(t, "203.0.113.7:443", func(c net.Conn) {
		ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
		defer cancel()
		hello := make([]byte, 5)
		if _, err := io.ReadFull(c, hello); err != nil {
			return
		}
		hello = append(hello, make([]byte, binary.BigEndian.Uint16(hello[3:]))...)
		if _, err := io.ReadFull(c, hello[5:]); err != nil {
			return
		}
		hellos <- hello
		secure, err := sbtls.ServerHandshake(ctx, bufio.NewCachedConn(c, buf.As(hello)), config)
		if err != nil {
			return
		}
		side.grpc(secure, miniGRPC{On: true, Service: "svc"})
	}, nil, side.service)

	doc := strings.Replace(testVLESSDocument(), testVLESSKey(), publicKey, 1)
	doc = strings.Replace(doc, `"flow":"xtls-rprx-vision"`, `"flow":"","grpc":true,"grpc_service_name":"svc"`, 1)
	spec, ok := parseMini(doc)
	if !ok {
		t.Fatal("the document was refused")
	}
	var err error
	if f.dial, err = (&miniNodeLinks{dial: dial}).outbound(spec.primary(), nil); err != nil {
		t.Fatal(err)
	}
	c := openFlow(t, f, "tcp", countTarget)
	if _, err := c.Write(make([]byte, 100000)); err != nil {
		t.Fatal(err)
	}
	if err := c.(interface{ CloseWrite() error }).CloseWrite(); err != nil {
		t.Fatal(err)
	}
	if answer, err := io.ReadAll(c); err != nil || string(answer) != "00100000000000000000" {
		t.Fatalf("%q %v", answer, err)
	}
	if r := side.request.Load(); r.Host != "reality.example.test:443" || r.RequestURI != "/svc/Tun" {
		t.Errorf("asked %s for %s", r.Host, r.RequestURI)
	}
	// REALITY shows the browser's own client hello, whatever runs inside: h2 and http/1.1.
	if !bytes.Contains(<-hellos, []byte("\x00\x10\x00\x0e\x00\x0c\x02h2\x08http/1.1")) {
		t.Error("not the browser's ALPN list in the client hello")
	}
	echoOver(t, openFlow(t, f, "udp", "198.51.100.8:9"), []byte("a datagram"))

	// Without the node's key: one refused handshake, and no request over plain TLS.
	side.request.Store(nil)
	for len(f.sockets) > 0 {
		<-f.sockets
	}
	spec.VLESS.PublicKey = testVLESSKey()
	wrong, err := (&miniNodeLinks{dial: dial}).outbound(spec.primary(), nil)
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithTimeout(context.Background(), 5*time.Second)
	defer cancel()
	if c, err := wrong(ctx, "tcp", echoTarget); err == nil {
		c.Close()
		t.Fatal("a server without the key was accepted")
	}
	if side.request.Load() != nil || len(f.sockets) != 1 {
		t.Errorf("request=%t, %d connections", side.request.Load() != nil, len(f.sockets))
	}
}
