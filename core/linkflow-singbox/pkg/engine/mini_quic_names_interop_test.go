//go:build singbox && with_quic

package engine

import (
	"context"
	"net"
	"testing"
	"time"

	"github.com/sagernet/sing-box/adapter"
	boxsniff "github.com/sagernet/sing-box/common/sniff"
	qtls "github.com/sagernet/sing-quic"

	"linkflow.local/mini-box/sniff"
	"linkflow.local/mini-box/sniff/snifftest"
)

// quicFirstFlight is what the QUIC library's own client sends for name while no server answers.
func quicFirstFlight(t *testing.T, name string) [][]byte {
	t.Helper()
	server, err := net.ListenUDP("udp", &net.UDPAddr{IP: net.IPv4(127, 0, 0, 1)})
	if err != nil {
		t.Fatal(err)
	}
	defer server.Close()
	client, err := net.Dial("udp", server.LocalAddr().String())
	if err != nil {
		t.Fatal(err)
	}
	ctx, cancel := context.WithCancel(t.Context())
	done := make(chan struct{})
	go func() {
		defer close(done)
		if _, err := qtls.Dial(ctx, client, newMiniQUICTLS(name, "h3", nil), nil); err == nil {
			t.Error("a handshake without a server")
		}
	}()
	defer func() { cancel(); client.Close(); <-done }()
	var flight [][]byte
	for wait := 3 * time.Second; ; wait = 100 * time.Millisecond {
		b := make([]byte, 2000)
		_ = server.SetReadDeadline(time.Now().Add(wait))
		n, err := server.Read(b)
		if err != nil {
			return flight
		}
		flight = append(flight, b[:n])
	}
}

// mini-box's reader and sing-box's, on the packets of a real client and on those a browser's shapes give.
func TestQUICNamesAgreeWithSingBox(t *testing.T) {
	id := []byte{1, 2, 3, 4, 5, 6, 7, 8}
	library := quicFirstFlight(t, "www.youtube.com")
	for _, tc := range []struct {
		label, name string
		ech         bool
		flight      [][]byte
	}{
		{"the library's client", "www.youtube.com", false, library},
		{"version 1", "www.bilibili.com", false, snifftest.Flight(snifftest.V1, id, snifftest.Hello("www.bilibili.com", false, 1800))},
		{"version 2", "chatgpt.com", false, snifftest.Flight(snifftest.V2, id, snifftest.Hello("chatgpt.com", false, 1800))},
		{"encrypted_client_hello", "chatgpt.com", true, snifftest.Flight(snifftest.V1, id, snifftest.Hello("chatgpt.com", true, 1800))},
	} {
		var mine sniff.QUIC
		var theirs adapter.InboundContext
		took, theirsTook := 0, 0
		var got sniff.Result
		for i, datagram := range tc.flight {
			if took == 0 {
				var state sniff.Status
				if got, state = mine.Add(datagram); state == sniff.Done {
					took = i + 1
				}
			}
			if theirsTook == 0 && boxsniff.QUICClientHello(t.Context(), &theirs, datagram) == nil {
				theirsTook = i + 1
			}
		}
		if got != (sniff.Result{Name: tc.name, Protocol: "quic", ECH: tc.ech}) || theirs.Domain != tc.name {
			t.Errorf("%s: %+v, sing-box %q, from %d datagrams", tc.label, got, theirs.Domain, len(tc.flight))
		}
		if took != theirsTook || took < 2 {
			t.Errorf("%s: known after datagram %d, sing-box after %d", tc.label, took, theirsTook)
		}
	}
}
