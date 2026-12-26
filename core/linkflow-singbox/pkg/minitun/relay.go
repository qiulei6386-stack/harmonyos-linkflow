//go:build singbox

package minitun

import (
	"bytes"
	"context"
	"errors"
	"io"
	"net"
	"sync"
	"sync/atomic"
	"time"

	"github.com/sagernet/gvisor/pkg/tcpip"
	"github.com/sagernet/gvisor/pkg/tcpip/adapters/gonet"
	"github.com/sagernet/gvisor/pkg/tcpip/stack"
	"github.com/sagernet/gvisor/pkg/waiter"
)

const (
	// halfTime is how long a connection of which one side has finished may go without a byte from the other. Some adapters
	// cannot tell the node that the application has finished, so nobody may ever end it.
	halfTime = 30 * time.Second
	// datagramIdle is how long a datagram flow may be silent in both directions.
	datagramIdle = time.Minute
	// quicIdle releases an identified QUIC flow on port 443 sooner so it
	// stops keeping the node alive. Recall can route a later packet by name.
	quicIdle = 30 * time.Second
	// datagramBuffer is what a datagram flow holds to wait for the node's next one. It has to be longer than each that is
	// to come through. No more than a few KB ever arrive over the internet.
	datagramBuffer = 16 << 10
	// quietBuffer is what a quiet connection holds to wait for the node's next bytes. A bit more than 4 KB, a usual size of
	// a server's writes, so that one of them does not fill it.
	quietBuffer = 4864
)

// Buffers for bytes on their way. A quiet connection has none of them.
var (
	chunks    = sync.Pool{New: func() any { return new([32 << 10]byte) }}
	datagrams = sync.Pool{New: func() any { return new([datagramBuffer]byte) }}
)

// events wait for what the application does next without holding a buffer meanwhile.
type events struct {
	ep    tcpip.Endpoint
	told  chan struct{}
	entry waiter.Entry
}

func (e *events) watch(q *waiter.Queue, ep tcpip.Endpoint) {
	e.ep, e.told = ep, make(chan struct{}, 1)
	e.entry.Init(waiter.ChannelNotifier(e.told), waiter.ReadableEvents)
	q.EventRegister(&e.entry)
}

// ready returns when there is something to read, be it the end.
func (e *events) ready() waiter.EventMask {
	for {
		if state := e.ep.Readiness(waiter.ReadableEvents | waiter.EventRdHUp); state != 0 {
			return state
		}
		<-e.told
	}
}

// The TCP endpoint reuses a LimitedReader. Its last Reader may otherwise
// pin a 32 KiB buffer for as long as the connection stays idle. The stack
// consumes the payload synchronously. Leave only an empty wrapper after
// each write, including a short write or an error. gonet still owns retries.
type streamEndpoint struct{ tcpip.Endpoint }
type streamPayload struct{ tcpip.Payloader }

func (e streamEndpoint) Write(p tcpip.Payloader, opts tcpip.WriteOptions) (int64, tcpip.Error) {
	src := &streamPayload{p}
	n, err := e.Endpoint.Write(src, opts)
	src.Payloader = nil
	return n, err
}

// stream is the stack's end of an application's connection.
type stream struct {
	*gonet.TCPConn
	events
}

func newStream(q *waiter.Queue, ep tcpip.Endpoint) *stream {
	c := &stream{TCPConn: gonet.NewTCPConn(q, streamEndpoint{ep})}
	c.watch(q, ep)
	return c
}

// readQueued performs one nonblocking read before the stream is shared or
// has any deadlines. Match gonet's receive-buffer accounting. No readiness
// check can race with a subsequent blocking read. Never use this in relay.
func (c *stream) readQueued(b []byte) (n int, failed bool) {
	dst := tcpip.SliceWriter(b)
	r, err := c.ep.Read(&dst, tcpip.ReadOptions{})
	if _, ok := err.(*tcpip.ErrWouldBlock); ok {
		return 0, false
	}
	if err != nil || r.Count <= 0 || r.Count > len(b) {
		return 0, true
	}
	c.ep.ModerateRecvBuf(r.Count)
	return r.Count, false
}

func (c *stream) Abort() { c.ep.Abort() }

// packets is the stack's end of an application's datagram flow.
type packets struct {
	*gonet.UDPConn
	events
	id   stack.TransportEndpointID
	wire *wire
}

func newPackets(q *waiter.Queue, ep tcpip.Endpoint, id stack.TransportEndpointID, w *wire) *packets {
	c := &packets{UDPConn: gonet.NewUDPConn(q, ep), id: id, wire: w}
	c.watch(q, ep)
	return c
}

// Write sends the application a datagram. One that fits into a packet does not go through the stack, which would take longer
// over it than the TUN itself.
func (c *packets) Write(b []byte) (int, error) {
	if c.wire.datagram(c.id, b) {
		return len(b), nil
	}
	return c.UDPConn.Write(b)
}

// abort ends an application's connection with an error. The application hears of it at once, also if it only waits, and
// does not take what it has got for the whole reply.
func abort(local net.Conn) {
	if c, ok := local.(interface{ Abort() }); ok {
		c.Abort()
		return
	}
	local.Close()
}

func waitFor(local net.Conn) waiter.EventMask {
	if c, ok := local.(interface{ ready() waiter.EventMask }); ok {
		return c.ready()
	}
	return 0
}

// relay carries one connection both ways until both sides have finished, one of them fails or the stack ends.
type relay struct {
	local, remote net.Conn
	reply         *bytes.Reader // owned only by download
	whole         atomic.Bool   // the application has got all of the reply, or will
	watching      atomic.Bool   // only one side has finished
	mu            sync.Mutex
	timer         *time.Timer
	due, armed    time.Time
	end           func() // of both sides, at once
}

func newRelay(local, remote net.Conn) *relay {
	r := &relay{local: local, remote: remote}
	r.end = sync.OnceFunc(func() {
		if r.whole.Load() {
			local.Close() // what a slow application has not read yet still reaches it
		} else {
			abort(local)
		}
		remote.Close()
	})
	return r
}

func (r *relay) run(small []byte) {
	var other sync.WaitGroup
	other.Go(func() {
		err := r.download(small)
		// A truncated protocol frame can also report ErrUnexpectedEOF. Only EOF is a clean end.
		if err != io.EOF || closeWrite(r.local) != nil {
			r.end()
			return
		}
		r.whole.Store(true)
		r.half()
	})
	if err := r.upload(); err != io.EOF {
		r.end()
	} else if err = closeWrite(r.remote); err != nil && !errors.Is(err, errors.ErrUnsupported) {
		r.end()
	} else {
		r.half()
	}
	other.Wait()
	r.stopWatch()
	r.end()
}

func closeWrite(c net.Conn) error {
	if half, ok := c.(interface{ CloseWrite() error }); ok {
		return half.CloseWrite()
	}
	return errors.ErrUnsupported
}

func (r *relay) half() {
	r.mu.Lock()
	defer r.mu.Unlock()
	if r.timer != nil {
		return
	}
	r.due = time.Now().Add(halfTime)
	r.armed = r.due
	r.timer = time.AfterFunc(halfTime, r.expire)
	r.watching.Store(true)
}

func (r *relay) stopWatch() {
	r.mu.Lock()
	defer r.mu.Unlock()
	r.watching.Store(false)
	if r.timer != nil {
		r.timer.Stop()
		r.timer = nil
	}
}

// Reset of an AfterFunc cannot revoke an already queued callback. Recheck
// the actual inactivity deadline before ending a half-closed transfer.
func (r *relay) expire() {
	r.mu.Lock()
	if !r.watching.Load() {
		r.mu.Unlock()
		return
	}
	if left := time.Until(r.due); left > 0 {
		if r.armed.Before(r.due) {
			r.armed = r.due
			r.timer.Reset(left)
		}
		r.mu.Unlock()
		return
	}
	r.watching.Store(false)
	r.mu.Unlock()
	r.end()
}

func (r *relay) moved() {
	if !r.watching.Load() {
		return
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if !r.watching.Load() {
		return
	}
	r.due = time.Now().Add(halfTime)
	// Both a read and its write count as progress. Avoid moving a timer
	// twice per chunk while the remaining direction streams continuously.
	if r.due.Sub(r.armed) >= halfTime/2 {
		r.armed = r.due
		r.timer.Reset(halfTime)
	}
}

// errPassing is a side that does not take what the other one sent, whatever its own words are.
var errPassing = errors.New("minitun: not passed on")

// send passes a reply to the local TCP endpoint. Only the relay's single
// download worker uses this reader. The relay sets no local write deadline.
// Other writers (including DNS) continue to use gonet for all writes.
// The endpoint consumes synchronously but may keep a reference to the last
// reader, so detach the bytes even on errors before returning to the pool.
func (r *relay) send(to net.Conn, b []byte) (int, error) {
	c, ok := to.(*stream)
	if !ok || c != r.local {
		return to.Write(b)
	}
	if r.reply == nil {
		r.reply = new(bytes.Reader)
	}
	r.reply.Reset(b)
	n, err := c.ep.Write(r.reply, tcpip.WriteOptions{})
	r.reply.Reset(nil)
	if n < 0 || n > int64(len(b)) {
		return 0, errPassing
	}
	if err != nil {
		if _, blocked := err.(*tcpip.ErrWouldBlock); !blocked {
			return int(n), errPassing
		}
	}
	if int(n) == len(b) {
		return len(b), nil
	}
	// Keep normal waiter registration, backpressure and abort handling.
	more, problem := c.TCPConn.Write(b[n:])
	return int(n) + more, problem
}

// pass carries what one read gives. io.EOF is only ever the end of from.
func (r *relay) pass(to, from net.Conn, b []byte) (int, error) {
	n, err := from.Read(b)
	if n > 0 {
		r.moved()
		if written, werr := r.send(to, b[:n]); werr != nil || written != n {
			return n, errPassing
		}
		r.moved()
	}
	return n, err
}

func (r *relay) upload() error {
	for drained := false; ; {
		state := waitFor(r.local)
		// After prefix replay a short request often has only FIN left.
		// Still read to distinguish EOF, RST and queued bytes. A final
		// tail larger than this probe drains through the normal path.
		if !drained && state&(waiter.EventRdHUp|waiter.EventHUp) != 0 {
			var tail [128]byte
			if _, err := r.pass(r.remote, r.local, tail[:]); err != nil {
				return err
			}
			drained = true
			continue
		}
		b := chunks.Get().(*[32 << 10]byte)
		_, err := r.pass(r.remote, r.local, b[:])
		chunks.Put(b)
		if err != nil {
			return err
		}
	}
}

// A TLS record may carry 16 KiB. Alternating small and large reads splits
// almost every full record into two writes to the local TCP stack. Stay on
// the larger buffer during a bulk reply. Never wait for space in the budget,
// or for more bytes to fill a buffer. A stalled transfer may hold one slot,
// so bound the total number of such readers across all stacks.
const (
	downloadSlots = 8
	downloadSize  = 16 << 10
)

type downloadBudget struct {
	active  atomic.Int32
	buffers sync.Pool
}

var bulkReplies downloadBudget

func (b *downloadBudget) take() *[downloadSize]byte {
	if b.active.Load() >= downloadSlots {
		return nil
	}
	if b.active.Add(1) > downloadSlots {
		b.active.Add(-1)
		return nil
	}
	if buf, ok := b.buffers.Get().(*[downloadSize]byte); ok {
		return buf
	}
	return new([downloadSize]byte)
}

func (b *downloadBudget) put(buf *[downloadSize]byte) {
	clear(buf[:])
	b.buffers.Put(buf)
	b.active.Add(-1)
}

func (r *relay) download(small []byte) error {
	return r.downloadWith(small, &bulkReplies)
}

func (r *relay) downloadWith(small []byte, budget *downloadBudget) error {
	for {
		n, err := r.pass(r.local, r.remote, small)
		if err != nil {
			return err
		}
		if n < len(small) {
			continue
		}
		b := budget.take()
		if b == nil {
			continue
		}
		for {
			n, err = r.pass(r.local, r.remote, b[:])
			if err != nil || n < len(small) {
				break
			}
		}
		budget.put(b)
		if err != nil {
			return err
		}
	}
}

// carryDatagrams carries a flow until neither side has sent anything for limit,
// one side fails or the stack ends. held are the first datagrams, already read.
func carryDatagrams(ctx context.Context, local, remote net.Conn, limit time.Duration, held [][]byte) {
	var idle udpIdle
	idle.start(limit, local, remote)
	end := idle.stop
	defer end()
	stop := context.AfterFunc(ctx, end)
	defer stop()
	pass := func(to, from net.Conn, b []byte) bool {
		n, err := from.Read(b)
		if err != nil || !idle.moved() {
			return false
		}
		if n == len(b) {
			return true // the rest of it is lost, and a part goes nowhere
		}
		written, err := to.Write(b[:n])
		return err == nil && written == n
	}
	for _, b := range held {
		if n, err := remote.Write(b); err != nil || n != len(b) {
			return
		}
	}
	var other sync.WaitGroup
	other.Go(func() {
		defer end()
		b := datagrams.Get().(*[datagramBuffer]byte)
		defer datagrams.Put(b)
		for pass(local, remote, b[:]) {
		}
	})
	for passed := true; passed; {
		waitFor(local)
		b := datagrams.Get().(*[datagramBuffer]byte)
		passed = pass(remote, local, b[:])
		datagrams.Put(b)
	}
	end()
	other.Wait()
}
