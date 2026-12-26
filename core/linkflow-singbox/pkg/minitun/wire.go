//go:build singbox

package minitun

import (
	"sync"
	"sync/atomic"

	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/checksum"
	"github.com/sagernet/gvisor/pkg/tcpip/header"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
)

// wire is the TUN as the stack sees it. Whoever sends a packet writes it, and the others wait for their turn. There is no
// queue that a fast download could fill, which would lose packets and stop it until they are sent again, and nobody has to
// be woken only to write.
type wire struct {
	mtu     uint32
	network atomic.Pointer[stack.NetworkDispatcher]
	checked atomic.Bool // the sum of the packet that is coming in was found right

	mu     sync.Mutex
	emit   func([]byte) error // nil after a write has failed
	broken func(error)        // told of the write that failed
	packet []byte
}

// deliver hands one packet to the stack. One at a time.
func (w *wire) deliver(proto tcpip.NetworkProtocolNumber, pkt *stack.PacketBuffer, checked bool) {
	if network := w.network.Load(); network != nil {
		w.checked.Store(checked)
		(*network).DeliverNetworkPacket(proto, pkt)
	}
}

func (w *wire) WritePackets(pkts stack.PacketBufferList) (int, tcpip.Error) {
	w.mu.Lock()
	defer w.mu.Unlock()
	for i, pkt := range pkts.AsSlice() {
		w.packet = w.packet[:0]
		views, skip := pkt.AsViewList()
		for v := views.Front(); v != nil; v = v.Next() {
			b := v.AsSlice()
			n := min(skip, len(b))
			w.packet, skip = append(w.packet, b[n:]...), skip-n
		}
		if gso := pkt.GSOOptions; gso.NeedsCsum && !w.cut(w.packet, int(gso.L3HdrLen), int(gso.MSS)) || !gso.NeedsCsum && !w.write(w.packet) {
			return i, &tcpip.ErrClosedForSend{}
		}
	}
	return pkts.Len(), nil
}

// The stack hands over what it has to send on a connection in one piece, and leaves it to the wire to make packets of it
// and to sum them up, as it would to a network card. That costs much less than to have each packet go through the stack.
func (*wire) SupportedGSO() stack.SupportedGSO { return stack.HostGSOSupported }
func (*wire) GSOMaxSize() uint32               { return 1<<16 - 1 }

// cut writes a segment as packets with at most size bytes each. network is the length of the IP header. The stack never puts
// the end of a connection into a segment with bytes, so all packets have its flags.
func (w *wire) cut(segment []byte, network, size int) bool {
	h := header.TCP(segment[network:])
	// gVisor supplies the pseudo-header sum in the TCP checksum field
	// (CHECKSUM_PARTIAL). Without a split the IP header is final too.
	if len(h)-int(h.DataOffset()) <= size {
		h.SetChecksum(^checksum.Checksum(h, 0))
		return w.write(segment)
	}
	// Remove the original TCP length once, then add each packet's length
	// below. The addresses and protocol are the same for every packet.
	base := checksum.Combine(h.Checksum(), ^uint16(len(h)))
	var id uint16
	v4 := network == header.IPv4MinimumSize
	if v4 {
		id = header.IPv4(segment).ID()
	}
	sequence := h.SequenceNumber()
	var head [header.IPv6MinimumSize + header.TCPHeaderMaximumSize]byte
	start := copy(head[:], segment[:network+int(h.DataOffset())])
	for at := 0; ; at += size {
		// The headers go right before the bytes of this packet, over some that have been written already.
		end := min(start+at+size, len(segment))
		packet := segment[at:end]
		copy(packet, head[:start])
		if v4 {
			h := header.IPv4(packet)
			h.SetTotalLength(uint16(len(packet)))
			h.SetID(id)
			h.SetChecksum(0)
			h.SetChecksum(^h.CalculateChecksum())
			id++
		} else {
			header.IPv6(packet).SetPayloadLength(uint16(len(packet) - network))
		}
		h := header.TCP(packet[network:])
		h.SetSequenceNumber(sequence + uint32(at))
		h.SetChecksum(checksum.Combine(base, uint16(len(h))))
		h.SetChecksum(^checksum.Checksum(h, 0))
		if !w.write(packet) {
			return false
		}
		if end == len(segment) {
			return true
		}
	}
}

// datagram writes one to the application of id, unless it needs more than one packet.
func (w *wire) datagram(id stack.TransportEndpointID, payload []byte) bool {
	if ipHeader(id.LocalAddress)+header.UDPMinimumSize+len(payload) > int(w.mtu) {
		return false
	}
	w.mu.Lock()
	defer w.mu.Unlock()
	w.packet = udpPacket(w.packet, id.LocalAddress, id.RemoteAddress, id.LocalPort, id.RemotePort, payload)
	return w.write(w.packet)
}

// send writes a packet that the stack did not make.
func (w *wire) send(packet []byte) {
	w.mu.Lock()
	defer w.mu.Unlock()
	w.write(packet)
}

func (w *wire) write(packet []byte) bool {
	if w.emit == nil {
		return false
	}
	err := w.emit(packet)
	if err != nil {
		w.emit = nil
		w.broken(err)
	}
	return err == nil
}

// Capabilities is asked for each packet that comes in. The sum of one that is whole has been checked (validate), and need
// not be again. The pieces of a longer one have none of their own, so the stack checks what it puts together from them.
func (w *wire) Capabilities() stack.LinkEndpointCapabilities {
	if w.checked.Load() {
		return stack.CapabilityRXChecksumOffload
	}
	return 0
}

func (w *wire) Attach(network stack.NetworkDispatcher) {
	if network == nil {
		w.network.Store(nil)
	} else {
		w.network.Store(&network)
	}
}

func (w *wire) IsAttached() bool                      { return w.network.Load() != nil }
func (w *wire) MTU() uint32                           { return w.mtu }
func (*wire) SetMTU(uint32)                           {}
func (*wire) MaxHeaderLength() uint16                 { return 0 }
func (*wire) LinkAddress() tcpip.LinkAddress          { return "" }
func (*wire) SetLinkAddress(tcpip.LinkAddress)        {}
func (*wire) Wait()                                   {}
func (*wire) ARPHardwareType() header.ARPHardwareType { return header.ARPHardwareNone }
func (*wire) AddHeader(*stack.PacketBuffer)           {}
func (*wire) ParseHeader(*stack.PacketBuffer) bool    { return true }
func (*wire) Close()                                  {}
func (*wire) SetOnCloseAction(func())                 {}
