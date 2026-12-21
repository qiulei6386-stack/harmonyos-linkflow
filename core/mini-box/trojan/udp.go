package trojan

import (
	"encoding/binary"
	"io"
	"net"
	"net/netip"
	"strings"
	"sync"
	"sync/atomic"
)

// Each TLS association carries one connected UDP flow. Serialize readers
// and writers independently so no goroutine can split another's datagram.
type datagram struct {
	*stream
	dst             target
	peer            netip.Addr
	readMu, writeMu sync.Mutex
	failed          atomic.Bool
}

func (d *datagram) abort() {
	if !d.failed.Swap(true) {
		d.raw.Close()
	}
}

func maxPayload(ip netip.Addr) int {
	if ip.Is4() {
		return 65535 - 20 - 8
	}
	return 65535 - 8
}

func (d *datagram) Write(p []byte) (int, error) {
	if len(p) > maxPayload(d.dst.ip) {
		return 0, errFrame
	}
	d.writeMu.Lock()
	defer d.writeMu.Unlock()
	if d.failed.Load() {
		return 0, net.ErrClosed
	}
	frame := d.dst.appendTo(make([]byte, 0, len(p)+len(d.dst.name)+24))
	frame = binary.BigEndian.AppendUint16(frame, uint16(len(p)))
	frame = append(frame, '\r', '\n')
	frame = append(frame, p...)
	n, err := d.stream.Write(frame)
	if err != nil || n != len(frame) {
		d.abort()
		if err == nil {
			err = io.ErrShortWrite
		}
		return 0, err
	}
	return len(p), nil
}

func (d *datagram) Read(p []byte) (int, error) {
	d.readMu.Lock()
	defer d.readMu.Unlock()
	if d.failed.Load() {
		return 0, net.ErrClosed
	}
	var kind [1]byte
	// Before a frame begins, a caller can extend a deadline and try again.
	if _, err := io.ReadFull(d.stream, kind[:]); err != nil {
		return 0, err
	}
	size, err := d.readHeader(kind[0])
	if err == nil {
		n := min(size, len(p))
		if _, err = io.ReadFull(d.stream, p[:n]); err == nil {
			if n == size {
				return n, nil
			}
			// Drain the complete datagram before reporting truncation.
			if _, err = io.CopyN(io.Discard, d.stream, int64(size-n)); err == nil {
				return n, io.ErrShortBuffer
			}
		}
	}
	// A partial or malformed frame has no reliable resynchronization point.
	d.abort()
	if err == io.EOF {
		err = io.ErrUnexpectedEOF
	}
	return 0, err
}

func (d *datagram) readHeader(kind byte) (int, error) {
	var buf [255]byte
	var ip netip.Addr
	switch kind {
	case 1, 4:
		size := 4
		if kind == 4 {
			size = 16
		}
		if _, err := io.ReadFull(d.stream, buf[:size]); err != nil {
			return 0, err
		}
		ip, _ = netip.AddrFromSlice(buf[:size])
		if !validIP(ip) || d.dst.ip.IsValid() && ip != d.dst.ip || d.peer.IsValid() && ip != d.peer {
			return 0, errFrame
		}
	case 3:
		if _, err := io.ReadFull(d.stream, buf[:1]); err != nil {
			return 0, err
		}
		host := buf[:int(buf[0])]
		if _, err := io.ReadFull(d.stream, host); err != nil {
			return 0, err
		}
		if !validName(string(host)) || !strings.EqualFold(string(host), d.dst.name) {
			return 0, errFrame
		}
	default:
		return 0, errFrame
	}
	if _, err := io.ReadFull(d.stream, buf[:6]); err != nil {
		return 0, err
	}
	size := int(binary.BigEndian.Uint16(buf[2:]))
	if binary.BigEndian.Uint16(buf[:]) != d.dst.port || size > maxPayload(ip) || buf[4] != '\r' || buf[5] != '\n' {
		return 0, errFrame
	}
	// A server may answer a domain request with its resolved IP address.
	// Pin that source for the lifetime of the connected flow.
	if ip.IsValid() {
		d.peer = ip
	}
	return size, nil
}
