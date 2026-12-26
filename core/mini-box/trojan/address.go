package trojan

import (
	"encoding/binary"
	"net"
	"net/netip"
	"strconv"
	"strings"
)

type target struct {
	ip   netip.Addr
	name string
	port uint16
}

func validIP(a netip.Addr) bool {
	if !a.IsValid() || a.Zone() != "" || a.IsUnspecified() || a.IsMulticast() || a.Is4In6() {
		return false
	}
	if a.Is4() {
		first := a.As4()[0]
		return first > 0 && first < 224
	}
	return true
}

func validName(s string) bool {
	s = strings.TrimSuffix(s, ".")
	if len(s) > 253 || strings.Trim(s, ".0123456789") == "" {
		return false
	}
	for part := range strings.SplitSeq(s, ".") {
		if len(part) == 0 || len(part) > 63 || part[0] == '-' || part[len(part)-1] == '-' {
			return false
		}
		for i := 0; i < len(part); i++ {
			c := part[i]
			if !(c >= 'a' && c <= 'z' || c >= 'A' && c <= 'Z' || c >= '0' && c <= '9' || c == '-') {
				return false
			}
		}
	}
	return true
}

func parseTarget(address string) (target, error) {
	host, p, err := net.SplitHostPort(address)
	if err != nil {
		return target{}, errTarget
	}
	port, err := strconv.ParseUint(p, 10, 16)
	if err != nil || port == 0 {
		return target{}, errTarget
	}
	dst := target{port: uint16(port)}
	// IPv4 starts with a digit and IPv6 requires brackets. Avoid building
	// a parse error on every ordinary domain destination.
	if len(host) > 0 && (host[0] >= '0' && host[0] <= '9' || address[0] == '[') {
		if ip, err := netip.ParseAddr(host); err == nil {
			if !validIP(ip) {
				return target{}, errTarget
			}
			dst.ip = ip
			return dst, nil
		}
	}
	if !validName(host) {
		return target{}, errTarget
	}
	dst.name = host
	return dst, nil
}

func (d target) appendTo(p []byte) []byte {
	switch {
	case d.ip.Is4():
		p = append(p, 1)
		p = append(p, d.ip.AsSlice()...)
	case d.ip.Is6():
		p = append(p, 4)
		p = append(p, d.ip.AsSlice()...)
	default:
		p = append(p, 3, byte(len(d.name)))
		p = append(p, d.name...)
	}
	return binary.BigEndian.AppendUint16(p, d.port)
}
