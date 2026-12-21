// Package socks5 implements opt-in SOCKS5 CONNECT with no authentication.
// SOCKS5 itself provides no encryption. Use only a trusted proxy transport.
package socks5

import (
	"context"
	"errors"
	"io"
	"net"
	"net/netip"
	"strconv"
	"strings"
	"time"
)

var (
	errConfig    = errors.New("socks5: invalid endpoint or dialer")
	errTarget    = errors.New("socks5: invalid TCP target")
	errDial      = errors.New("socks5: connection failed")
	errHandshake = errors.New("socks5: CONNECT handshake failed")
)

const (
	ipv4   = 1
	domain = 3
	ipv6   = 4
)

// New returns a TCP dialer. dial must honor its context and provide a
// platform-protected connection to the literal proxy endpoint. Hostnames
// are sent to the proxy for resolution. There is no direct fallback.
func New(endpoint netip.AddrPort, dial func(context.Context, string, string) (net.Conn, error)) (func(context.Context, string, string) (net.Conn, error), error) {
	if dial == nil || !endpoint.IsValid() || endpoint.Port() == 0 || endpoint.Addr().Zone() != "" ||
		endpoint.Addr().IsUnspecified() || endpoint.Addr().IsMulticast() {
		return nil, errConfig
	}
	proxy := endpoint.String()
	return func(ctx context.Context, network, address string) (net.Conn, error) {
		req, err := request(network, address)
		if err != nil {
			return nil, err
		}
		ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
		defer cancel()
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		c, err := dial(ctx, "tcp", proxy)
		if err != nil || c == nil {
			if c != nil {
				c.Close()
			}
			return nil, failure(ctx, errDial)
		}

		// Cancellation must interrupt both reads and writes. Detach it and
		// clear the handshake deadline before handing the stream to the caller.
		stop := context.AfterFunc(ctx, func() { c.Close() })
		deadline, _ := ctx.Deadline()
		if err = c.SetDeadline(deadline); err == nil && ctx.Err() == nil {
			err = handshake(c, req)
		}
		if err == nil {
			err = c.SetDeadline(time.Time{})
		}
		if !stop() {
			return nil, ctx.Err()
		}
		if err != nil || ctx.Err() != nil {
			c.Close()
			return nil, failure(ctx, errHandshake)
		}
		return c, nil
	}, nil
}

// Do not expose targets or raw transport errors to loggers.
func failure(ctx context.Context, fallback error) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	if deadline, ok := ctx.Deadline(); ok && !time.Now().Before(deadline) {
		return context.DeadlineExceeded
	}
	return fallback
}

func request(network, address string) ([]byte, error) {
	if network != "tcp" && network != "tcp4" && network != "tcp6" {
		return nil, errTarget
	}
	host, raw, err := net.SplitHostPort(address)
	if err != nil || host == "" {
		return nil, errTarget
	}
	port, err := strconv.ParseUint(raw, 10, 16)
	if err != nil || port == 0 {
		return nil, errTarget
	}
	buf := []byte{5, 1, 0}
	if addr, err := netip.ParseAddr(host); err == nil {
		addr = addr.Unmap()
		if addr.Zone() != "" || addr.IsMulticast() || addr.IsUnspecified() ||
			network == "tcp4" && !addr.Is4() || network == "tcp6" && !addr.Is6() {
			return nil, errTarget
		}
		if addr.Is4() {
			buf = append(buf, ipv4)
		} else {
			buf = append(buf, ipv6)
		}
		buf = append(buf, addr.AsSlice()...)
	} else {
		// CONNECT by name cannot constrain the proxy's address family.
		if network != "tcp" || !validName(host) {
			return nil, errTarget
		}
		buf = append(buf, domain, byte(len(host)))
		buf = append(buf, host...)
	}
	return append(buf, byte(port>>8), byte(port)), nil
}

func validName(host string) bool {
	host = strings.TrimSuffix(host, ".")
	if len(host) > 253 || strings.Trim(host, ".0123456789") == "" {
		return false
	}
	for _, label := range strings.Split(host, ".") {
		if len(label) == 0 || len(label) > 63 || label[0] == '-' || label[len(label)-1] == '-' {
			return false
		}
		for _, c := range label {
			if !(c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '-') {
				return false
			}
		}
	}
	return true
}

func handshake(c net.Conn, req []byte) error {
	var buf [257]byte
	if n, err := c.Write([]byte{5, 1, 0}); err != nil || n != 3 {
		return errHandshake
	}
	if _, err := io.ReadFull(c, buf[:2]); err != nil || buf[0] != 5 || buf[1] != 0 {
		return errHandshake
	}
	if n, err := c.Write(req); err != nil || n != len(req) {
		return errHandshake
	}
	if _, err := io.ReadFull(c, buf[:4]); err != nil || buf[0] != 5 || buf[1] != 0 || buf[2] != 0 {
		return errHandshake
	}
	// Consume exactly BND.ADDR and BND.PORT, leaving any application data.
	var size int
	switch buf[3] {
	case ipv4:
		size = 4
	case ipv6:
		size = 16
	case domain:
		if _, err := io.ReadFull(c, buf[:1]); err != nil || buf[0] == 0 {
			return errHandshake
		}
		size = int(buf[0])
	default:
		return errHandshake
	}
	_, err := io.ReadFull(c, buf[:size+2])
	return err
}
