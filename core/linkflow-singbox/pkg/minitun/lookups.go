//go:build singbox

package minitun

import (
	"bytes"
	"context"
	"encoding/binary"
	"io"
	"net"
	"slices"
	"time"

	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/checksum"
	"github.com/sagernet/gvisor/pkg/tcpip/header"
	"github.com/sagernet/gvisor/pkg/tcpip/network/ipv4"
	"github.com/sagernet/gvisor/pkg/tcpip/network/ipv6"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"

	"linkflow.local/mini-box/dnswire"
)

// Lookup is what an application asked over UDP. Nobody tells the application that a lookup failed: it waits, and asks again
// after some seconds. A stack ends with its network, so whoever makes the next one can hand it the lookups that failed.
type Lookup struct {
	id    stack.TransportEndpointID // the application's socket, and whom it asked
	query []byte
	asked time.Time
}

const lookupTime = 10 * time.Second // from the question on, over however many networks

func (l Lookup) over() bool { return time.Since(l.asked) >= lookupTime }

// ReadLookup reads a packet that no stack has taken.
func ReadLookup(packet []byte) (Lookup, bool) {
	var transport tcpip.TransportProtocolNumber
	l := Lookup{asked: time.Now()}
	var body []byte
	switch validate(packet) {
	case ipv4.ProtocolNumber:
		h := header.IPv4(packet)
		transport, body, l.id.RemoteAddress, l.id.LocalAddress = h.TransportProtocol(), h.Payload(), h.SourceAddress(), h.DestinationAddress()
	case ipv6.ProtocolNumber:
		h := header.IPv6(packet)
		transport, body, l.id.RemoteAddress, l.id.LocalAddress = h.TransportProtocol(), h.Payload(), h.SourceAddress(), h.DestinationAddress()
	}
	if transport != header.UDPProtocolNumber {
		return Lookup{}, false
	}
	h := header.UDP(body)
	l.id.RemotePort, l.id.LocalPort = h.SourcePort(), h.DestinationPort()
	l.query = append(l.query, h.Payload()...) // the caller uses its buffer again
	return l, l.id.LocalPort == 53
}

// Opening is the first packet of a connection that found no network. Nobody answers it, and the kernel sends it again after a
// second, and later ever more rarely. Whoever makes the stack of the next network can hand it on at once.
type Opening struct {
	flow   flowID
	packet []byte
	came   time.Time
}

const openingTime = 2 * time.Minute // after which a kernel gives up

// ReadOpening reads a packet that no stack has taken.
func ReadOpening(packet []byte) (Opening, bool) {
	network := validate(packet)
	if network == 0 {
		return Opening{}, false
	}
	var h header.Network = header.IPv4(packet)
	if network == ipv6.ProtocolNumber {
		h = header.IPv6(packet)
	}
	if h.TransportProtocol() != header.TCPProtocolNumber {
		return Opening{}, false
	}
	t := header.TCP(h.Payload())
	return Opening{flowID{addrPort(h.SourceAddress(), t.SourcePort()), addrPort(h.DestinationAddress(), t.DestinationPort())},
		bytes.Clone(packet), time.Now()}, t.Flags()&(header.TCPFlagSyn|header.TCPFlagAck|header.TCPFlagRst|header.TCPFlagFin) == header.TCPFlagSyn
}

// Same reports whether both open the same connection.
func (o Opening) Same(as Opening) bool { return o.flow == as.flow }

// Open takes in the first packet of a connection. An application that has given up meanwhile turns the answer down, and
// nothing is dialed for it.
func (s *Stack) Open(o Opening) {
	if time.Since(o.came) < openingTime {
		_ = s.Inject(o.packet)
	}
}

// receivedLookup reads one that came through the stack, perhaps in pieces that nobody has checked.
func receivedLookup(id stack.TransportEndpointID, pkt *stack.PacketBuffer) (Lookup, bool) {
	network := pkt.Network()
	_, valid := header.UDPValid(header.UDP(pkt.TransportHeader().Slice()), pkt.Data().Checksum, uint16(pkt.Data().Size()),
		pkt.NetworkProtocolNumber, network.SourceAddress(), network.DestinationAddress(), pkt.RXChecksumValidated)
	return Lookup{id: id, query: pkt.Data().AsRange().ToSlice(), asked: time.Now()}, valid
}

// OnFailure has failed told of every lookup that gets no answer and of what DNS said, also of those the end of the stack
// leaves without one. It has to be set before the first packet.
func (s *Stack) OnFailure(failed func(Lookup, error)) { s.failed = failed }

// Resume asks for a lookup, for the first time or again. None waits for another, and none takes the place of a connection:
// it holds a place only until it is answered.
func (s *Stack) Resume(l Lookup) {
	if l.over() || !s.enter(&s.lookups, flowLimit) {
		return
	}
	go func() {
		defer s.leave(&s.lookups)
		if err := s.answer(l); err != nil && s.failed != nil {
			s.failed(l, err)
		}
	}()
}

func (s *Stack) answer(l Lookup) error {
	reply, err := s.lookUp(l.query, l.asked)
	if err == nil {
		s.wire.send(udpPacket(nil, l.id.LocalAddress, l.id.RemoteAddress, l.id.LocalPort, l.id.RemotePort,
			dnswire.Fit(l.query, reply, s.mtu-header.IPv6MinimumSize-header.UDPMinimumSize)))
	}
	return err
}

func (s *Stack) lookUp(query []byte, asked time.Time) ([]byte, error) {
	ctx, cancel := context.WithDeadline(s.ctx, asked.Add(lookupTime))
	defer cancel()
	reply, err := s.dns(ctx, query)
	if err == nil && len(reply) == 0 {
		err = io.ErrUnexpectedEOF
	}
	return reply, err
}

// serveLookups answers over TCP, where an application asks again for what did not fit into a datagram.
func (s *Stack) serveLookups(local net.Conn) {
	defer abort(local)
	stop := context.AfterFunc(s.ctx, func() { abort(local) })
	defer stop()
	for {
		_ = local.SetDeadline(time.Now().Add(lookupTime))
		size := make([]byte, 2)
		if _, err := io.ReadFull(local, size); err != nil {
			if err == io.EOF {
				local.Close()
			}
			return
		}
		query := make([]byte, binary.BigEndian.Uint16(size))
		if _, err := io.ReadFull(local, query); err != nil {
			return
		}
		reply, err := s.lookUp(query, time.Now())
		if err != nil {
			return
		}
		if _, err = local.Write(append(binary.BigEndian.AppendUint16(nil, uint16(len(reply))), reply...)); err != nil {
			return
		}
	}
}

// ipHeader is the length of the IP header of a packet from that address.
func ipHeader(from tcpip.Address) int {
	if from.Len() == header.IPv4AddressSize {
		return header.IPv4MinimumSize
	}
	return header.IPv6MinimumSize
}

// ipPacket makes a packet without its transport part, in the place of old if there is room, and tells where that part goes.
func ipPacket(old []byte, from, to tcpip.Address, transport tcpip.TransportProtocolNumber, size int) (packet, body []byte) {
	start := ipHeader(from)
	packet = slices.Grow(old[:0], start+size)[:start+size]
	if start == header.IPv4MinimumSize {
		h := header.IPv4(packet)
		h.Encode(&header.IPv4Fields{TotalLength: uint16(len(packet)), TTL: 64, Protocol: uint8(transport), SrcAddr: from, DstAddr: to})
		h.SetChecksum(^h.CalculateChecksum())
	} else {
		header.IPv6(packet).Encode(&header.IPv6Fields{PayloadLength: uint16(size), TransportProtocol: transport, HopLimit: 64, SrcAddr: from, DstAddr: to})
	}
	return packet, packet[start:]
}

func udpPacket(old []byte, from, to tcpip.Address, source, target uint16, payload []byte) []byte {
	size := header.UDPMinimumSize + len(payload)
	packet, body := ipPacket(old, from, to, header.UDPProtocolNumber, size)
	h := header.UDP(body)
	h.Encode(&header.UDPFields{SrcPort: source, DstPort: target, Length: uint16(size)})
	copy(h.Payload(), payload)
	if sum := ^checksum.Checksum(h, header.PseudoHeaderChecksum(header.UDPProtocolNumber, from, to, uint16(size))); sum != 0 {
		h.SetChecksum(sum)
	} else {
		h.SetChecksum(0xffff) // 0 stands for none
	}
	return packet
}

// refuse tells an application that nobody takes its datagrams there, as a host does on which that port is closed. It is for
// what a rule keeps back, which would be kept back the next time too: a browser goes over to TCP at once instead of
// waiting for an answer.
func (s *Stack) refuse(id stack.TransportEndpointID) {
	about := udpPacket(nil, id.RemoteAddress, id.LocalAddress, id.RemotePort, id.LocalPort, nil)
	if id.LocalAddress.Len() == header.IPv4AddressSize {
		packet, body := ipPacket(nil, id.LocalAddress, id.RemoteAddress, header.ICMPv4ProtocolNumber, header.ICMPv4MinimumSize+len(about))
		h := header.ICMPv4(body)
		h.SetType(header.ICMPv4DstUnreachable)
		h.SetCode(header.ICMPv4PortUnreachable)
		copy(h.Payload(), about)
		h.SetChecksum(^checksum.Checksum(h, 0))
		s.wire.send(packet)
		return
	}
	packet, body := ipPacket(nil, id.LocalAddress, id.RemoteAddress, header.ICMPv6ProtocolNumber, header.ICMPv6DstUnreachableMinimumSize+len(about))
	h := header.ICMPv6(body)
	h.SetType(header.ICMPv6DstUnreachable)
	h.SetCode(header.ICMPv6PortUnreachable)
	copy(body[header.ICMPv6DstUnreachableMinimumSize:], about)
	h.SetChecksum(header.ICMPv6Checksum(header.ICMPv6ChecksumParams{Header: h, Src: id.LocalAddress, Dst: id.RemoteAddress}))
	s.wire.send(packet)
}
