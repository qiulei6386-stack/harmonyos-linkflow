//go:build singbox

package minitun

import (
	"bytes"
	"context"
	"errors"
	"io"
	"net"
	"net/netip"
	"slices"
	"sync"
	"sync/atomic"
	"time"

	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
	"github.com/sagernet/gvisor/pkg/tcpip/transport/tcp"
	"github.com/sagernet/gvisor/pkg/tcpip/transport/udp"
	"github.com/sagernet/gvisor/pkg/waiter"

	minibox "linkflow.local/mini-box"
	"linkflow.local/mini-box/sniff"
)

func (s *Stack) acceptTCP(req *tcp.ForwarderRequest) {
	if !s.acquire() {
		req.Complete(s.ctx.Err() == nil)
		return
	}
	defer s.release()
	id := req.ID()

	// CreateEndpoint blocks until the client's final ACK. Wake that wait on
	// shutdown, including if cancellation won just before queue registration.
	var q waiter.Queue
	var done atomic.Bool
	stop := context.AfterFunc(s.ctx, func() {
		for q.IsEmpty() {
			if done.Load() {
				return
			}
			time.Sleep(time.Millisecond)
		}
		q.Notify(waiter.WritableEvents)
	})
	ep, err := req.CreateEndpoint(&q)
	done.Store(true)
	stop()
	req.Complete(err != nil && s.ctx.Err() == nil)
	if err != nil {
		return
	}
	if local := newStream(&q, ep); id.LocalPort == 53 {
		s.serveLookups(local)
	} else {
		s.forward("tcp", id, local)
	}
}

// Use the synchronous UDP forwarder request directly. CreateEndpoint queues
// the initial datagram and registers the tuple before the next injection.
// No extra forwarder-owned packet clone needs to survive this callback.
func (s *Stack) acceptUDP(id stack.TransportEndpointID, pkt *stack.PacketBuffer) bool {
	if id.LocalPort == 53 {
		if l, ok := receivedLookup(id, pkt); ok {
			s.Resume(l)
		}
		return true
	}
	if !s.enter(&s.flows, datagramLimit) {
		return true
	}
	var q waiter.Queue
	req := udp.NewForwarderRequest(s.ns, id, pkt)
	ep, err := req.CreateEndpoint(&q)
	if err != nil {
		s.leave(&s.flows)
		return true
	}
	local := newPackets(&q, ep, id, s.wire)
	go func() {
		defer s.leave(&s.flows)
		s.forward("udp", id, local)
	}()
	return true
}

// A short stream can use the same scratch for its request prefix and its
// reply. Hold at most one spare per stack, regardless of peak concurrency.
// An untrusted peer waiting on a prefix never forces a full-size allocation.
type streamScratch [quietBuffer]byte

func (s *Stack) recycleStream(buf *streamScratch) {
	if buf != nil {
		clear(buf[:])
		s.spare.CompareAndSwap(nil, buf)
	}
}

func (s *Stack) forward(network string, id stack.TransportEndpointID, local net.Conn) {
	if s.ctx.Err() != nil {
		abort(local)
		return
	}
	addr := addrPort(id.LocalAddress, id.LocalPort)
	var buf *streamScratch
	if network == "tcp" {
		buf = s.spare.Swap(nil)
		defer func() { s.recycleStream(buf) }()
	}
	var first []byte  // of a stream
	var held [][]byte // of a datagram flow, one by one
	var request sniff.Result
	idle := datagramIdle
	if s.flow != nil {
		var ready bool
		if network == "tcp" {
			first, request, ready = sniffStream(s.ctx, local, buf)
			if !ready {
				return
			}
		} else {
			drop := sync.OnceFunc(func() { abort(local) })
			stopRead := context.AfterFunc(s.ctx, drop)
			who := flowID{client: addrPort(id.RemoteAddress, id.RemotePort), server: addr}
			held, request, ready = sniffDatagrams(local)
			// Only a QUIC Initial on this flow justifies the shorter timeout.
			// A remembered name can outlive reuse of the same UDP ports.
			if addr.Port() == 443 && request.Protocol == "quic" {
				idle = quicIdle
			}
			if ready && request.Protocol == "" {
				request = s.recall.find(who)
			}
			if request.Protocol != "" {
				defer func() { s.recall.keep(who, request) }()
			}
			if !stopRead() || !ready || s.ctx.Err() != nil {
				drop()
				return
			}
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
		if network == "udp" && errors.Is(err, minibox.ErrBlocked) {
			s.refuse(id)
		}
		abort(local)
		if remote != nil {
			remote.Close()
		}
		return
	}
	if network == "udp" {
		carryDatagrams(s.ctx, local, remote, idle, held)
		return
	}
	r := newRelay(local, remote)
	defer r.end()
	stop := context.AfterFunc(s.ctx, r.end)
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
	// The prefix write has completed. No worker uses these bytes after run.
	if buf == nil {
		// A concurrent short flow may have returned its spare during dial.
		buf = s.spare.Swap(nil)
		if buf == nil {
			buf = new(streamScratch)
		}
	}
	r.run(buf[:])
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
// time. An incomplete ClientHello leaves the caller to look up any earlier name.
func sniffDatagrams(local net.Conn) (held [][]byte, request sniff.Result, ready bool) {
	if local.SetReadDeadline(time.Now().Add(prefixLimit)) != nil {
		return nil, sniff.Result{}, false
	}
	defer func() {
		if local.SetReadDeadline(time.Time{}) != nil {
			ready = false
		}
	}()
	var hello sniff.QUIC
	b := datagrams.Get().(*[datagramBuffer]byte)
	defer datagrams.Put(b)
	for state := sniff.NeedMore; state == sniff.NeedMore && len(held) < heldLimit; {
		n, err := local.Read(b[:])
		if err != nil {
			var timeout net.Error
			if len(held) == 0 || !errors.As(err, &timeout) || !timeout.Timeout() {
				return nil, sniff.Result{}, false
			}
			break
		}
		if n == len(b) {
			continue // as in carryDatagrams
		}
		held = append(held, bytes.Clone(b[:n]))
		if request, state = hello.Add(held[len(held)-1]); state == sniff.Done && request.Protocol != "" {
			return held, request, true
		}
	}
	return held, sniff.Result{}, true
}

// sniffStream reads a stream's first client bytes for the name of the request (package sniff). The
// bytes are returned for replay; nothing beyond them is consumed.
func sniffStream(ctx context.Context, local net.Conn, scratch *streamScratch) (first []byte, request sniff.Result, ready bool) {
	start := time.Now()
	var buf []byte
	if scratch != nil {
		buf = scratch[:0:2048]
	} else {
		buf = make([]byte, 0, 2048)
	}
	// A connection accepted with its first data already queued has no wait
	// to cancel. Fall back to the same bounded read on a partial prefix.
	if c, ok := local.(*stream); ok {
		n, failed := c.readQueued(buf[:cap(buf)])
		if failed || ctx.Err() != nil {
			abort(local)
			return nil, sniff.Result{}, false
		}
		if n > 0 {
			buf = buf[:n]
			if res, st := sniff.Parse(buf); st == sniff.Done {
				if res.Limited || ctx.Err() != nil {
					abort(local)
					return nil, sniff.Result{}, false
				}
				return buf, res, true
			}
		}
	}
	// The stack may retire before this flow has an engine connection.
	drop := sync.OnceFunc(func() { abort(local) })
	stopRead := context.AfterFunc(ctx, drop)
	first, request, ready = readPrefix(local, buf, start)
	if !stopRead() || !ready || ctx.Err() != nil {
		drop()
		return nil, sniff.Result{}, false
	}
	return
}

func readPrefix(local net.Conn, buf []byte, start time.Time) (first []byte, request sniff.Result, ready bool) {
	extended := len(buf) != 0
	limit := sniffWait
	if extended {
		limit = prefixLimit
	}
	if local.SetReadDeadline(start.Add(limit)) != nil {
		return nil, sniff.Result{}, false
	}
	defer func() {
		if local.SetReadDeadline(time.Time{}) != nil {
			ready = false
		}
	}()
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
