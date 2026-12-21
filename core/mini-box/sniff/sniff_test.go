package sniff_test

import (
	"crypto/tls"
	"net"
	"strings"
	"testing"
	"time"

	"linkflow.local/mini-box/sniff"
)

// goClientHello captures the first flight of Go's own TLS client over an in-memory pipe.
func goClientHello(t *testing.T, serverName string) []byte {
	t.Helper()
	client, server := net.Pipe()
	defer server.Close()
	go func() {
		defer client.Close()
		_ = tls.Client(client, &tls.Config{ServerName: serverName, MinVersion: tls.VersionTLS12}).Handshake()
	}()
	if err := server.SetReadDeadline(time.Now().Add(5 * time.Second)); err != nil {
		t.Fatal(err)
	}
	var got []byte
	buf := make([]byte, 4096)
	for {
		n, err := server.Read(buf)
		got = append(got, buf[:n]...)
		if _, st := sniff.Parse(got); st == sniff.Done {
			return got
		}
		if err != nil {
			t.Fatalf("after %d bytes: %v", len(got), err)
		}
	}
}

// refragment re-wraps the handshake bytes of one TLS record into records of at most size bytes.
func refragment(record []byte, size int) []byte {
	n := int(record[3])<<8 | int(record[4])
	payload := record[5 : 5+n]
	var out []byte
	for len(payload) > 0 {
		k := min(size, len(payload))
		out = append(out, 0x16, 3, 1, byte(k>>8), byte(k))
		out = append(out, payload[:k]...)
		payload = payload[k:]
	}
	return out
}

func ext(typ uint16, data []byte) []byte {
	return append([]byte{byte(typ >> 8), byte(typ), byte(len(data) >> 8), byte(len(data))}, data...)
}

func sni(name string) []byte {
	entry := append([]byte{0, byte(len(name) >> 8), byte(len(name))}, name...)
	return ext(0, append([]byte{byte(len(entry) >> 8), byte(len(entry))}, entry...))
}

// hello builds a minimal ClientHello record with the given extensions.
func hello(handshakeType byte, extensions ...[]byte) []byte {
	body := []byte{3, 3}
	body = append(body, make([]byte, 32)...)
	body = append(body, 0, 0, 2, 0x13, 0x01, 1, 0) // no session id, one suite, null compression
	var exts []byte
	for _, e := range extensions {
		exts = append(exts, e...)
	}
	if len(extensions) > 0 {
		body = append(body, byte(len(exts)>>8), byte(len(exts)))
		body = append(body, exts...)
	}
	msg := append([]byte{handshakeType, byte(len(body) >> 16), byte(len(body) >> 8), byte(len(body))}, body...)
	return append([]byte{0x16, 3, 1, byte(len(msg) >> 8), byte(len(msg))}, msg...)
}

func TestRealClientHello(t *testing.T) {
	for _, name := range []string{"www.google.com", "chatgpt.com", "rr3---sn-a5mekn6r.googlevideo.com", "WWW.Example.TEST"} {
		got, st := sniff.Parse(goClientHello(t, name))
		if st != sniff.Done || got.Name != strings.ToLower(name) || got.Protocol != "tls" || got.ECH {
			t.Errorf("%s: %+v %v", name, got, st)
		}
	}
}

func TestClientHelloAcrossRecordsAndSegments(t *testing.T) {
	record := goClientHello(t, "www.youtube.com")
	for _, size := range []int{16, 64, 512} {
		stream := refragment(record, size)
		if len(stream) >= sniff.MaxPrefix {
			t.Fatalf("record size %d: %d bytes exceed what a caller buffers", size, len(stream))
		}
		for i := 1; i < len(stream); i++ {
			if got, st := sniff.Parse(stream[:i]); st != sniff.NeedMore {
				t.Fatalf("record size %d, prefix %d/%d: %+v %v", size, i, len(stream), got, st)
			}
		}
		if got, st := sniff.Parse(stream); st != sniff.Done || got.Name != "www.youtube.com" {
			t.Fatalf("record size %d: %+v %v", size, got, st)
		}
	}
	// A ChangeCipherSpec and early data after the hello do not hide it.
	withCCS := append(append([]byte{}, record...), 0x14, 3, 3, 0, 1, 1, 0x17, 3, 3, 0, 2, 0xaa, 0xbb)
	if got, st := sniff.Parse(withCCS); st != sniff.Done || got.Name != "www.youtube.com" {
		t.Fatalf("with CCS: %+v %v", got, st)
	}
	// A different record type after a record boundary, before the hello is complete, ends the search.
	cut := append([]byte{}, refragment(record, 64)[:5+64]...)
	cut = append(cut, 0x15, 3, 3, 0, 2, 2, 40)
	if got, st := sniff.Parse(cut); st != sniff.Done || got.Name != "" {
		t.Fatalf("interrupted hello: %+v %v", got, st)
	}
}

func TestSyntheticClientHellos(t *testing.T) {
	malformed := hello(1, sni("a.test"))
	malformed[len(malformed)-len("a.test")-6] = 0xff // the server_name extension now claims 255 bytes
	for _, tc := range []struct {
		name  string
		input []byte
		want  sniff.Result
	}{
		{"ECH outer name", hello(1, sni("cloudflare-ech.com"), ext(0xfe0d, []byte{0, 1, 2})), sniff.Result{Name: "cloudflare-ech.com", Protocol: "tls", ECH: true}},
		{"no extensions", hello(1), sniff.Result{Protocol: "tls"}},
		{"no server_name", hello(1, ext(0x000a, []byte{0, 2, 0, 0x1d})), sniff.Result{Protocol: "tls"}},
		{"address as SNI", hello(1, sni("192.0.2.1")), sniff.Result{Protocol: "tls"}},
		{"invalid name", hello(1, sni("bad_name.test")), sniff.Result{Protocol: "tls"}},
		{"trailing dot", hello(1, sni("Chat.OpenAI.com.")), sniff.Result{Name: "chat.openai.com", Protocol: "tls"}},
		{"malformed server_name", malformed, sniff.Result{Protocol: "tls"}},
		{"not a ClientHello", hello(2, sni("a.test")), sniff.Result{Protocol: "tls"}},
		{"oversized hello", []byte{0x16, 3, 1, 0, 4, 1, 1, 0, 0}, sniff.Result{Protocol: "tls", Limited: true}},
		{"not TLS", []byte{0x16, 2, 0, 0, 1, 0}, sniff.Result{}},
	} {
		got, st := sniff.Parse(tc.input)
		if st != sniff.Done || got != tc.want {
			t.Errorf("%s: %+v %v, want %+v", tc.name, got, st, tc.want)
		}
	}
}

func TestHTTPHost(t *testing.T) {
	req := "GET /watch?v=x HTTP/1.1\r\nHost: WWW.YouTube.com:80\r\nAccept: */*\r\n\r\n"
	hostEnd := strings.Index(req, "Accept")
	for i := 1; i < len(req); i++ {
		got, st := sniff.Parse([]byte(req[:i]))
		if i < hostEnd && st != sniff.NeedMore {
			t.Fatalf("prefix %d: %+v %v", i, got, st)
		}
		if i >= hostEnd && (st != sniff.Done || got.Name != "www.youtube.com" || got.Protocol != "http") {
			t.Fatalf("prefix %d: %+v %v", i, got, st)
		}
	}
	for _, tc := range []struct {
		input string
		want  sniff.Result
	}{
		{"POST /v1 HTTP/1.1\r\nhost:api.openai.com\r\n", sniff.Result{Name: "api.openai.com", Protocol: "http"}},
		{"GET / HTTP/1.0\r\n\r\n", sniff.Result{Protocol: "http"}},
		{"GET / HTTP/1.1\r\nHost: 192.0.2.7:8080\r\n\r\n", sniff.Result{Protocol: "http"}},
		{"GET / HTTP/1.1\r\nHost: [2001:db8::1]:80\r\n\r\n", sniff.Result{Protocol: "http"}},
		{"SSH-2.0-OpenSSH_9.6\r\n", sniff.Result{}},
		{"\x00\x01binary", sniff.Result{}},
	} {
		got, st := sniff.Parse([]byte(tc.input))
		if st != sniff.Done || got != tc.want {
			t.Errorf("%q: %+v %v, want %+v", tc.input, got, st, tc.want)
		}
	}
	if _, st := sniff.Parse(nil); st != sniff.NeedMore {
		t.Fatal("empty input is a beginning")
	}
	long := []byte("GET / HTTP/1.1\r\nX-Pad: " + strings.Repeat("a", sniff.MaxPrefix) + "\r\n")
	if got, st := sniff.Parse(long); st != sniff.Done || got.Name != "" || !got.Limited {
		t.Fatalf("over the limit: %+v %v", got, st)
	}
}
