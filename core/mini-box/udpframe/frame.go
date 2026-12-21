// Package udpframe parses and builds individual UDP datagrams on a raw IP TUN.
// It performs no I/O, reassembly, or IP extension processing.
package udpframe

import (
	"encoding/binary"
	"errors"
	"net/netip"
)

const (
	ipv4Len     = 20
	ipv6Len     = 40
	udpLen      = 8
	udpProtocol = 17
)

// Datagram carries two unicast endpoints. Parse borrows Payload from the input
// packet, so copy it before retaining it across TUN buffer reuse.
type Datagram struct {
	Source, Destination netip.AddrPort
	Payload             []byte
}

var (
	ErrLength      = errors.New("udpframe: inconsistent IP or UDP length")
	ErrEndpoint    = errors.New("udpframe: invalid UDP endpoint")
	ErrChecksum    = errors.New("udpframe: invalid checksum")
	ErrFragment    = errors.New("udpframe: fragmented IP packet")
	ErrUnsupported = errors.New("udpframe: expected plain IPv4 or IPv6 carrying UDP")
)

func validEndpoint(a netip.AddrPort) bool {
	ip := a.Addr()
	if a.Port() == 0 || !ip.IsValid() || ip.Zone() != "" || ip.Is4In6() || ip.IsUnspecified() || ip.IsMulticast() {
		return false
	}
	if ip.Is4() {
		first := ip.As4()[0]
		// No "this network", reserved ranges, or limited broadcast addresses.
		return first > 0 && first < 224
	}
	return true
}

// Parse accepts exactly one raw IP packet, with neither TUN metadata nor padding.
// IPv4 options, fragments, IPv6 extension headers and jumbograms are unsupported.
func Parse(packet []byte) (Datagram, error) {
	if len(packet) < 1 {
		return Datagram{}, ErrLength
	}
	var src, dst netip.Addr
	var udp []byte
	switch packet[0] >> 4 {
	case 4:
		if len(packet) < ipv4Len+udpLen || int(binary.BigEndian.Uint16(packet[2:])) != len(packet) {
			return Datagram{}, ErrLength
		}
		if packet[0]&0xf != 5 || packet[9] != udpProtocol || packet[8] == 0 {
			return Datagram{}, ErrUnsupported
		}
		// Only DF is allowed; reject the reserved flag, MF and nonzero offsets.
		if binary.BigEndian.Uint16(packet[6:])&^0x4000 != 0 {
			return Datagram{}, ErrFragment
		}
		if checksum(packet[:ipv4Len], 0) != 0 {
			return Datagram{}, ErrChecksum
		}
		src = netip.AddrFrom4([4]byte(packet[12:16]))
		dst = netip.AddrFrom4([4]byte(packet[16:20]))
		udp = packet[ipv4Len:]
	case 6:
		if len(packet) < ipv6Len+udpLen || int(binary.BigEndian.Uint16(packet[4:])) != len(packet)-ipv6Len {
			return Datagram{}, ErrLength
		}
		if packet[6] == 44 {
			return Datagram{}, ErrFragment
		}
		if packet[6] != udpProtocol || packet[7] == 0 {
			return Datagram{}, ErrUnsupported
		}
		src = netip.AddrFrom16([16]byte(packet[8:24]))
		dst = netip.AddrFrom16([16]byte(packet[24:40]))
		udp = packet[ipv6Len:]
	default:
		return Datagram{}, ErrUnsupported
	}
	if int(binary.BigEndian.Uint16(udp[4:])) != len(udp) {
		return Datagram{}, ErrLength
	}
	d := Datagram{
		Source:      netip.AddrPortFrom(src, binary.BigEndian.Uint16(udp)),
		Destination: netip.AddrPortFrom(dst, binary.BigEndian.Uint16(udp[2:])),
		Payload:     udp[udpLen:len(udp):len(udp)],
	}
	if !validEndpoint(d.Source) || !validEndpoint(d.Destination) {
		return Datagram{}, ErrEndpoint
	}
	if binary.BigEndian.Uint16(udp[6:]) == 0 {
		if src.Is6() {
			return Datagram{}, ErrChecksum
		}
	} else if udpChecksum(packet, udp) != 0 {
		return Datagram{}, ErrChecksum
	}
	return d, nil
}

// Reply returns a fresh raw IP packet with reversed endpoints. The caller owns
// MTU enforcement. This function emits a single unfragmented packet.
func (d Datagram) Reply(payload []byte) ([]byte, error) {
	src, dst := d.Destination, d.Source
	if !validEndpoint(src) || !validEndpoint(dst) || src.Addr().BitLen() != dst.Addr().BitLen() {
		return nil, ErrEndpoint
	}
	header, maxPayload := ipv6Len, 65535-udpLen
	if src.Addr().Is4() {
		header, maxPayload = ipv4Len, 65535-ipv4Len-udpLen
	}
	if len(payload) > maxPayload {
		return nil, ErrLength
	}
	packet := make([]byte, header+udpLen+len(payload))
	udp := packet[header:]
	if header == ipv4Len {
		packet[0], packet[6], packet[8], packet[9] = 0x45, 0x40, 64, udpProtocol
		binary.BigEndian.PutUint16(packet[2:], uint16(len(packet)))
		copy(packet[12:16], src.Addr().AsSlice())
		copy(packet[16:20], dst.Addr().AsSlice())
		binary.BigEndian.PutUint16(packet[10:], checksum(packet[:ipv4Len], 0))
	} else {
		packet[0], packet[6], packet[7] = 0x60, udpProtocol, 64
		binary.BigEndian.PutUint16(packet[4:], uint16(len(udp)))
		copy(packet[8:24], src.Addr().AsSlice())
		copy(packet[24:40], dst.Addr().AsSlice())
	}
	binary.BigEndian.PutUint16(udp, src.Port())
	binary.BigEndian.PutUint16(udp[2:], dst.Port())
	binary.BigEndian.PutUint16(udp[4:], uint16(len(udp)))
	copy(udp[udpLen:], payload)
	sum := udpChecksum(packet, udp)
	if sum == 0 {
		sum = 0xffff // A zero wire value would mean no checksum.
	}
	binary.BigEndian.PutUint16(udp[6:], sum)
	return packet, nil
}

// Both pseudo-headers sum to the address words plus UDP length and protocol.
// The remaining words in the IPv6 pseudo-header are zero for ordinary UDP.
func udpChecksum(packet, udp []byte) uint16 {
	addresses := packet[12:ipv4Len]
	if packet[0]>>4 == 6 {
		addresses = packet[8:ipv6Len]
	}
	return checksum(udp, sumWords(addresses, udpProtocol+uint32(len(udp))))
}

func sumWords(data []byte, sum uint32) uint32 {
	for len(data) >= 2 {
		sum += uint32(binary.BigEndian.Uint16(data))
		data = data[2:]
	}
	if len(data) == 1 {
		sum += uint32(data[0]) << 8
	}
	return sum
}

func checksum(data []byte, sum uint32) uint16 {
	sum = sumWords(data, sum)
	for sum>>16 != 0 {
		sum = (sum & 0xffff) + (sum >> 16)
	}
	return ^uint16(sum)
}
