//go:build singbox

package minitun

import (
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
	// quicIdle is the same for QUIC, whose clients give up a connection themselves after this time, without a word. If one
	// goes on nevertheless, its next packet begins a new flow of the same name (Recall), and its server notes that it comes
	// from another address, as QUIC has it. Meanwhile the flow holds its connection to the node, and one over QUIC is kept
	// alive for it.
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
func (e *events) ready() {
	for e.ep.Readiness(waiter.ReadableEvents) == 0 {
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

func waitFor(local net.Conn) {
	if c, ok := local.(interface{ ready() }); ok {
		c.ready()
	}
}

// relay carries one connection both ways until both sides have finished, one of them fails or the stack ends.
type relay struct {
	local, remote net.Conn
	whole         atomic.Bool                // the application has got all of the reply, or will
	quiet         atomic.Pointer[time.Timer] // once a side has finished
	end           func()                     // of both sides, at once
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

func (r *relay) run() {
	var other sync.WaitGroup
	other.Go(func() {
		err := r.download()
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
	if t := r.quiet.Load(); t != nil {
		t.Stop()
	}
	r.end()
}

func closeWrite(c net.Conn) error {
	if half, ok := c.(interface{ CloseWrite() error }); ok {
		return half.CloseWrite()
	}
	return errors.ErrUnsupported
}

func (r *relay) half() {
	if t := time.AfterFunc(halfTime, r.end); !r.quiet.CompareAndSwap(nil, t) {
		t.Stop()
	}
}

func (r *relay) moved() {
	if t := r.quiet.Load(); t != nil {
		t.Reset(halfTime)
	}
}

// errPassing is a side that does not take what the other one sent, whatever its own words are.
var errPassing = errors.New("minitun: not passed on")

// pass carries what one read gives. io.EOF is only ever the end of from.
func (r *relay) pass(to, from net.Conn, b []byte) (int, error) {
	n, err := from.Read(b)
	if n > 0 {
		r.moved()
		if written, werr := to.Write(b[:n]); werr != nil || written != n {
			return n, errPassing
		}
		r.moved()
	}
	return n, err
}

func (r *relay) upload() error {
	for {
		waitFor(r.local)
		b := chunks.Get().(*[32 << 10]byte)
		_, err := r.pass(r.remote, r.local, b[:])
		chunks.Put(b)
		if err != nil {
			return err
		}
	}
}

// download cannot wait for the node's bytes without a buffer. It does with a small one, and takes a large one for the rest
// if that is filled. Each large read is followed by a small one: the read that waits is never the large one, unless the
// small one took just all there was.
func (r *relay) download() error {
	small := make([]byte, quietBuffer)
	for {
		n, err := r.pass(r.local, r.remote, small)
		if err != nil {
			return err
		}
		if n < len(small) {
			continue
		}
		b := chunks.Get().(*[32 << 10]byte)
		_, err = r.pass(r.local, r.remote, b[:])
		chunks.Put(b)
		if err != nil {
			return err
		}
	}
}

// carryDatagrams carries a datagram flow to that port until nothing has come from either side for datagramIdle, one of them
// fails or the stack ends. held are the first datagrams, already read.
func carryDatagrams(ctx context.Context, local, remote net.Conn, port uint16, held [][]byte) {
	end := sync.OnceFunc(func() { local.Close(); remote.Close() })
	defer end()
	stop := context.AfterFunc(ctx, end)
	defer stop()
	// One inactivity deadline for both directions. A datagram read on either side keeps even a one-way stream active.
	limit := datagramIdle
	if port == 443 {
		limit = quicIdle
	}
	idle := time.AfterFunc(limit, end)
	defer idle.Stop()
	pass := func(to, from net.Conn, b []byte) bool {
		n, err := from.Read(b)
		if err != nil {
			return false
		}
		idle.Reset(limit)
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
