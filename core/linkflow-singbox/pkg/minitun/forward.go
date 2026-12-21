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
	ip, _ := netip.AddrFromSlice(id.LocalAddress.AsSlice())
	addr := netip.AddrPortFrom(ip, id.LocalPort)
	var first []byte
	name := ""
	if s.flow != nil && network == "tcp" {
		// A stack can retire before this stream has an engine flow. Stop the
		// pending local read as well, without starting a per-flow worker.
		closeLocal := sync.OnceFunc(func() { local.Close() })
		stopRead := context.AfterFunc(s.ctx, closeLocal)
		var ready bool
		first, name, ready = sniffStream(local)
		if !stopRead() || !ready || s.ctx.Err() != nil {
			closeLocal()
			return
		}
	}
	ctx, cancel := context.WithTimeout(s.ctx, 15*time.Second)
	var remote net.Conn
	var err error
	if s.flow != nil {
		remote, err = s.flow(ctx, network, addr, name)
	} else {
		remote, err = s.dial(ctx, network, addr.String())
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
)

// sniffStream reads a stream's first client bytes for the name of the request (package sniff). The
// bytes are returned for replay; nothing beyond them is consumed. An ECH ClientHello names only its
// outer server, so it yields no name.
func sniffStream(local net.Conn) (first []byte, name string, ready bool) {
	start := time.Now()
	if local.SetReadDeadline(start.Add(sniffWait)) != nil {
		return nil, "", false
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
			return nil, "", len(buf) == 0 && errors.As(err, &timeout) && timeout.Timeout()
		}
		if res, st := sniff.Parse(buf); st == sniff.Done {
			if res.Limited {
				return nil, "", false
			}
			if res.ECH {
				return buf, "", true
			}
			return buf, res.Name, true
		}
		if err != nil {
			return nil, "", false
		}
		if !extended {
			if local.SetReadDeadline(start.Add(prefixLimit)) != nil {
				return nil, "", false
			}
			extended = true
		}
	}
	return nil, "", false
}
