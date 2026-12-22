//go:build singbox

package minitun

import (
	"context"
	"errors"
	"io"
	"net"
	"net/netip"
	"slices"
	"sync"
	"time"

	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/adapters/gonet"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
	"github.com/sagernet/gvisor/pkg/tcpip/transport/tcp"
	"github.com/sagernet/gvisor/pkg/tcpip/transport/udp"
	"github.com/sagernet/gvisor/pkg/waiter"

	"linkflow.local/mini-box/sniff"
)

func (s *Stack) acceptTCP(req *tcp.ForwarderRequest) {
	if !s.acquire() {
		req.Complete(s.ctx.Err() == nil)
		return
	}
	defer s.release()
	id := req.ID()
	if id.LocalPort == 53 {
		req.Complete(true)
		return
	}

	// CreateEndpoint blocks until the client's final ACK. Wake that wait on
	// shutdown, including if cancellation won just before queue registration.
	var q waiter.Queue
	done := make(chan struct{})
	stop := context.AfterFunc(s.ctx, func() {
		for q.IsEmpty() {
			select {
			case <-done:
				return
			case <-time.After(time.Millisecond):
			}
		}
		q.Notify(waiter.WritableEvents)
	})
	ep, err := req.CreateEndpoint(&q)
	close(done)
	stop()
	req.Complete(err != nil && s.ctx.Err() == nil)
	if err != nil {
		return
	}
	s.forward("tcp", id, gonet.NewTCPConn(&q, ep))
}

// Use the synchronous UDP forwarder request directly. CreateEndpoint queues
// the initial datagram and registers the tuple before the next injection.
// No extra forwarder-owned packet clone needs to survive this callback.
func (s *Stack) acceptUDP(id stack.TransportEndpointID, pkt *stack.PacketBuffer) bool {
	if !s.acquire() {
		return true
	}
	var q waiter.Queue
	req := udp.NewForwarderRequest(s.ns, id, pkt)
	ep, err := req.CreateEndpoint(&q)
	if err != nil {
		s.release()
		return true
	}
	local := gonet.NewUDPConn(&q, ep)
	go func() {
		defer s.release()
		if id.LocalPort == 53 {
			s.serveDNS(local)
			return
		}
		s.forward("udp", id, local)
	}()
	return true
}

func (s *Stack) serveDNS(local net.Conn) {
	closeConn := sync.OnceFunc(func() {
		local.SetReadDeadline(time.Time{})
		local.Close()
	})
	defer closeConn()
	stop := context.AfterFunc(s.ctx, closeConn)
	defer stop()
	query := make([]byte, s.mtu)
	for s.ctx.Err() == nil {
		local.SetReadDeadline(time.Now().Add(10 * time.Second))
		n, err := local.Read(query)
		if err != nil {
			return
		}
		ctx, cancel := context.WithTimeout(s.ctx, 10*time.Second)
		reply, err := s.dns(ctx, query[:n])
		cancel()
		if err != nil || len(reply) == 0 {
			continue
		}
		if _, err = local.Write(reply); err != nil {
			return
		}
	}
}

func (s *Stack) forward(network string, id stack.TransportEndpointID, local net.Conn) {
	if s.ctx.Err() != nil {
		local.Close()
		return
	}
	addr := addrPort(id.LocalAddress, id.LocalPort)
	var first []byte  // of a stream
	var held [][]byte // of a datagram flow, one by one
	var request sniff.Result
	if s.flow != nil {
		// A stack can retire before this flow has an engine flow. Stop the
		// pending local read as well, without starting a per-flow worker.
		closeLocal := sync.OnceFunc(func() { local.Close() })
		stopRead := context.AfterFunc(s.ctx, closeLocal)
		var ready bool
		if network == "tcp" {
			first, request, ready = sniffStream(local)
		} else {
			who := flowID{client: addrPort(id.RemoteAddress, id.RemotePort), server: addr}
			held, request, ready = s.sniffDatagrams(local, who)
			if request.Protocol != "" {
				defer func() { s.recall.keep(who, request) }()
			}
		}
		if !stopRead() || !ready || s.ctx.Err() != nil {
			closeLocal()
			return
		}
	}
	ctx, cancel := context.WithTimeout(s.ctx, 15*time.Second)
	var remote net.Conn
	var err error
	switch {
	case s.flow == nil:
		remote, err = s.dial(ctx, network, addr.String())
	case !request.ECH:
		remote, err = s.flow(ctx, network, addr, request.Name)
	case s.outer != nil:
		remote, err = s.outer(ctx, network, addr, request.Name)
	default:
		remote, err = s.flow(ctx, network, addr, "")
	}
	cancel()
	if err != nil || remote == nil || s.ctx.Err() != nil {
		local.Close()
		if remote != nil {
			remote.Close()
		}
		return
	}
	shutdown := sync.OnceFunc(func() { local.Close(); remote.Close() })
	defer shutdown()
	stop := context.AfterFunc(s.ctx, shutdown)
	defer stop()
	if len(first) > 0 {
		// Replay exactly once. A blocked first write must not occupy an
		// admission slot indefinitely, or leave a deadline on a live stream.
		if remote.SetWriteDeadline(time.Now().Add(15*time.Second)) != nil {
			return
		}
		n, err := remote.Write(first)
		if err != nil || n != len(first) || remote.SetWriteDeadline(time.Time{}) != nil {
			return
		}
	}
	if network == "udp" {
		// One resettable inactivity deadline for both directions. A datagram
		// read on either side keeps even a one-way stream active.
		idle := time.AfterFunc(time.Minute, shutdown)
		defer idle.Stop()
		for _, b := range held {
			if n, err := remote.Write(b); err != nil || n != len(b) {
				return
			}
		}
		held = nil
		copyPacket := func(dst, src net.Conn, capacity int) {
			defer shutdown()
			b := make([]byte, capacity)
			for {
				n, err := src.Read(b)
				if err != nil {
					return
				}
				idle.Reset(time.Minute)
				written, err := dst.Write(b[:n])
				if err != nil || written != n {
					return
				}
			}
		}
		var other sync.WaitGroup
		// Raw TUN input is MTU-bounded. A remote UDP datagram may be larger.
		other.Go(func() { copyPacket(local, remote, 65535) })
		copyPacket(remote, local, s.mtu)
		other.Wait()
		return
	}

	// Some adapters can report a clean upload EOF but cannot forward a TCP
	// FIN through the protocol. A complete request can still get a reply.
	// Bound both waiting for it and writing it to a slow reader. No extra
	// worker or keepalive. Real CloseWrite errors still retire both sides.
	copyStream := func(dst, src net.Conn, uploading bool) {
		_, err := io.Copy(dst, src)
		if err == nil {
			if half, ok := dst.(interface{ CloseWrite() error }); ok {
				closeErr := half.CloseWrite()
				if closeErr == nil || (uploading && errors.Is(closeErr, errors.ErrUnsupported)) {
					until := time.Now().Add(30 * time.Second)
					if src.SetWriteDeadline(until) == nil && dst.SetReadDeadline(until) == nil {
						return
					}
				}
			}
		}
		shutdown()
	}
	var other sync.WaitGroup
	other.Go(func() { copyStream(local, remote, false) })
	copyStream(remote, local, true)
	other.Wait()
}

// sniffWait bounds how long a stream may stay silent, as a server-speaks-first protocol does, before
// it is dialed by its address alone.
const (
	sniffWait = 300 * time.Millisecond
	// Once the client has begun a recognizable prefix, allow fragmentation.
	// This absolute bound is never extended by subsequent segments.
	prefixLimit = 2 * time.Second
	// A flow's datagrams kept while its ClientHello is incomplete. The longest one that is read takes seven.
	heldLimit = 10
)

func addrPort(a tcpip.Address, port uint16) netip.AddrPort {
	ip, _ := netip.AddrFromSlice(a.AsSlice())
	return netip.AddrPortFrom(ip, port)
}

// sniffDatagrams reads a datagram flow's first packets for the name in a QUIC ClientHello and returns them one
// by one, for replay. Only the rest of a ClientHello is waited for, up to prefixLimit: a client sends its pieces
// back to back. Any other flow goes on with its first datagram, which was queued with the flow, and loses no
// time. A flow that does not begin with a whole ClientHello may be a connection that named its server before.
func (s *Stack) sniffDatagrams(local net.Conn, who flowID) (held [][]byte, request sniff.Result, ready bool) {
	if local.SetReadDeadline(time.Now().Add(prefixLimit)) != nil {
		return nil, sniff.Result{}, false
	}
	defer func() {
		if local.SetReadDeadline(time.Time{}) != nil {
			ready = false
		}
	}()
	var hello sniff.QUIC
	for state := sniff.NeedMore; state == sniff.NeedMore && len(held) < heldLimit; {
		b := make([]byte, s.mtu)
		n, err := local.Read(b)
		if err != nil {
			var timeout net.Error
			if len(held) == 0 || !errors.As(err, &timeout) || !timeout.Timeout() {
				return nil, sniff.Result{}, false
			}
			break
		}
		held = append(held, b[:n])
		if request, state = hello.Add(b[:n]); state == sniff.Done && request.Protocol != "" {
			return held, request, true
		}
	}
	if known := s.recall.find(who); known.Name != "" {
		request = known
	}
	return held, request, true
}

// sniffStream reads a stream's first client bytes for the name of the request (package sniff). The
// bytes are returned for replay; nothing beyond them is consumed.
func sniffStream(local net.Conn) (first []byte, request sniff.Result, ready bool) {
	start := time.Now()
	if local.SetReadDeadline(start.Add(sniffWait)) != nil {
		return nil, sniff.Result{}, false
	}
	defer func() {
		if local.SetReadDeadline(time.Time{}) != nil {
			ready = false
		}
	}()
	buf := make([]byte, 0, 2048)
	extended := false
	for len(buf) < sniff.MaxPrefix {
		if len(buf) == cap(buf) {
			buf = slices.Grow(buf, min(len(buf), sniff.MaxPrefix-len(buf)))
		}
		n, err := local.Read(buf[len(buf):min(cap(buf), sniff.MaxPrefix)])
		buf = buf[:len(buf)+n]
		if n == 0 || err != nil && err != io.EOF {
			// Only a genuinely silent server-first stream can use the original
			// address fallback. A partial request must not turn into a direct
			// dial because the second segment was late.
			var timeout net.Error
			return nil, sniff.Result{}, len(buf) == 0 && errors.As(err, &timeout) && timeout.Timeout()
		}
		if res, st := sniff.Parse(buf); st == sniff.Done {
			if res.Limited {
				return nil, sniff.Result{}, false
			}
			return buf, res, true
		}
		if err != nil {
			return nil, sniff.Result{}, false
		}
		if !extended {
			if local.SetReadDeadline(start.Add(prefixLimit)) != nil {
				return nil, sniff.Result{}, false
			}
			extended = true
		}
	}
	return nil, sniff.Result{}, false
}
