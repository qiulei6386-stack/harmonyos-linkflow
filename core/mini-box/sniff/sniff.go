// Package sniff reads the name a client put in its first bytes: the server_name of a TLS or QUIC ClientHello or
// the HTTP/1.x Host header. It only parses what the caller hands it. It never reads from a connection,
// resolves a name or guesses one from an address.
package sniff

import (
	"bytes"
	"strings"
)

// MaxPrefix bounds what a caller buffers while waiting for a name.
const MaxPrefix = 8192

// Status tells the caller whether more bytes could still produce a name.
type Status int

const (
	// Done: the result is final. It may have no name.
	Done Status = iota
	// NeedMore: the bytes so far are a valid beginning; read more (up to MaxPrefix) and parse again.
	NeedMore
)

// Result is what the first bytes say.
type Result struct {
	Name     string // lower-case host name, no port, no trailing dot; "" when the bytes name none
	Protocol string // "tls", "http", "quic" or ""
	// The ClientHello carries encrypted_client_hello. Browsers add a meaningless one for every server, and then
	// Name is the real name. In a real one Name is a public name that stands for the server the client wants.
	// The two are made to look alike: nothing here can tell them apart.
	ECH bool
	// Limited means the name could not be determined within MaxPrefix.
	// This is distinct from a complete request carrying no name.
	Limited bool
}

const (
	recordHandshake      = 0x16
	recordHeader         = 5
	maxRecord            = 1 << 14
	handshakeClientHello = 1
	extServerName        = 0
	extECH               = 0xfe0d
)

// Parse looks at the first bytes a client sent on a stream.
func Parse(b []byte) (Result, Status) {
	if len(b) > MaxPrefix {
		b = b[:MaxPrefix]
	}
	if len(b) == 0 {
		return Result{}, NeedMore
	}
	if b[0] == recordHandshake {
		return parseTLS(b)
	}
	return parseHTTP(b)
}

func parseTLS(b []byte) (Result, Status) {
	r := Result{Protocol: "tls"}
	if len(b) >= 2 && b[1] != 3 {
		return Result{}, Done
	}
	var msg []byte
	more := true // the handshake may go on in bytes not received yet
	for rest := b; len(rest) > 0; {
		if len(rest) < recordHeader {
			break
		}
		if rest[0] != recordHandshake || rest[1] != 3 {
			// Another record type (such as ChangeCipherSpec) ends the ClientHello's records.
			more = false
			break
		}
		n := int(rest[3])<<8 | int(rest[4])
		if n == 0 || n > maxRecord {
			return r, Done
		}
		// Borrow the first fragment. Cap its slice so appending the next
		// fragment always uses separate storage, never the replay buffer.
		end := min(recordHeader+n, len(rest))
		fragment := rest[recordHeader:end:end]
		if len(msg) == 0 {
			msg = fragment
		} else {
			msg = append(msg, fragment...)
		}
		if end < recordHeader+n {
			break
		}
		rest = rest[end:]
	}
	if len(msg) > 0 && msg[0] != handshakeClientHello {
		return r, Done
	}
	if len(msg) >= 4 {
		size := int(msg[1])<<16 | int(msg[2])<<8 | int(msg[3])
		if recordHeader+4+size > MaxPrefix {
			r.Limited = true
			return r, Done
		}
		if len(msg) >= 4+size {
			return parseHello(msg[4 : 4+size])
		}
	}
	if !more || len(b) >= MaxPrefix {
		r.Limited = more && len(b) >= MaxPrefix
		return r, Done
	}
	return r, NeedMore
}

func parseHello(h reader) (Result, Status) {
	r := Result{Protocol: "tls"}
	// Version (2) and random (32), session id, cipher suites, compression methods.
	if !h.skip(34) || !h.skipVector(1) || !h.skipVector(2) || !h.skipVector(1) {
		return r, Done
	}
	if h.empty() {
		return r, Done // no extensions, so no server_name
	}
	exts, ok := h.vector(2)
	if !ok {
		return r, Done
	}
	for !exts.empty() {
		typ, ok := exts.u16()
		if !ok {
			return Result{Protocol: "tls"}, Done
		}
		data, ok := exts.vector(2)
		if !ok {
			return Result{Protocol: "tls"}, Done
		}
		switch typ {
		case extServerName:
			name, ok := serverName(data)
			if !ok {
				return Result{Protocol: "tls"}, Done
			}
			r.Name = name
		case extECH:
			r.ECH = true
		}
	}
	return r, Done
}

// serverName returns the host_name entry of a server_name extension ("" when it has none or an
// invalid one); ok is false for a malformed extension.
func serverName(d reader) (string, bool) {
	list, ok := d.vector(2)
	if !ok || !d.empty() {
		return "", false
	}
	for !list.empty() {
		typ := list[0]
		list = list[1:]
		name, ok := list.vector(2)
		if !ok {
			return "", false
		}
		if typ == 0 {
			return hostName(string(name)), true
		}
	}
	return "", true
}

var methods = []string{"GET ", "POST ", "HEAD ", "PUT ", "DELETE ", "OPTIONS ", "PATCH ", "CONNECT ", "TRACE "}

func parseHTTP(b []byte) (Result, Status) {
	method := false
	for _, m := range methods {
		if len(b) < len(m) {
			if strings.HasPrefix(m, string(b)) {
				return Result{}, NeedMore
			}
			continue
		}
		if string(b[:len(m)]) == m {
			method = true
			break
		}
	}
	if !method {
		return Result{}, Done
	}
	r := Result{Protocol: "http"}
	end := bytes.Index(b, []byte("\r\n\r\n"))
	lines := b
	if end >= 0 {
		lines = b[:end+2]
	} else if last := bytes.LastIndex(b, []byte("\r\n")); last >= 0 {
		lines = b[:last+2] // only complete lines
	} else {
		return needMoreHTTP(b, r)
	}
	first := bytes.Index(lines, []byte("\r\n"))
	for line := range bytes.SplitSeq(lines[first+2:], []byte("\r\n")) {
		key, value, ok := bytes.Cut(line, []byte(":"))
		if ok && bytes.EqualFold(bytes.TrimSpace(key), []byte("host")) {
			r.Name = hostName(stripPort(string(bytes.TrimSpace(value))))
			return r, Done
		}
	}
	if end >= 0 {
		return r, Done // the request has no Host header
	}
	return needMoreHTTP(b, r)
}

func needMoreHTTP(b []byte, r Result) (Result, Status) {
	if len(b) >= MaxPrefix {
		r.Limited = true
		return r, Done
	}
	return r, NeedMore
}

func stripPort(h string) string {
	switch strings.Count(h, ":") {
	case 0:
		return h
	case 1:
		host, _, _ := strings.Cut(h, ":")
		return host
	default:
		return "" // an IPv6 literal, never a name
	}
}

// Hostname returns s as a lower-case host name without a trailing dot, or "" when it is not one.
func Hostname(s string) string { return hostName(s) }

// hostName accepts what package policy accepts as a name: ASCII letters, digits and hyphens in labels
// of 1 to 63 bytes, not all digits, not an address.
func hostName(s string) string {
	s = strings.TrimSuffix(s, ".")
	if len(s) == 0 || len(s) > 253 {
		return ""
	}
	// The label scan below rejects every colon (IPv6), and its numeric
	// check rejects all dotted decimal addresses. No second parser is needed.
	numeric := true
	for label := range strings.SplitSeq(s, ".") {
		if len(label) == 0 || len(label) > 63 || label[0] == '-' || label[len(label)-1] == '-' {
			return ""
		}
		for i := 0; i < len(label); i++ {
			c := label[i]
			switch {
			case c >= '0' && c <= '9':
			case c >= 'a' && c <= 'z', c >= 'A' && c <= 'Z', c == '-':
				numeric = false
			default:
				return ""
			}
		}
	}
	if numeric {
		return ""
	}
	return strings.ToLower(s)
}

type reader []byte

func (r *reader) empty() bool { return len(*r) == 0 }

func (r *reader) skip(n int) bool {
	if len(*r) < n {
		return false
	}
	*r = (*r)[n:]
	return true
}

func (r *reader) u16() (int, bool) {
	if len(*r) < 2 {
		return 0, false
	}
	v := int((*r)[0])<<8 | int((*r)[1])
	*r = (*r)[2:]
	return v, true
}

func (r *reader) vector(lenBytes int) (reader, bool) {
	if len(*r) < lenBytes {
		return nil, false
	}
	n := 0
	for i := 0; i < lenBytes; i++ {
		n = n<<8 | int((*r)[i])
	}
	if len(*r) < lenBytes+n {
		return nil, false
	}
	v := (*r)[lenBytes : lenBytes+n]
	*r = (*r)[lenBytes+n:]
	return v, true
}

func (r *reader) skipVector(lenBytes int) bool {
	_, ok := r.vector(lenBytes)
	return ok
}
