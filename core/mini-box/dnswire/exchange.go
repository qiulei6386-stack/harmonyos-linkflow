package dnswire

import (
	"context"
	"errors"
	"io"
	"net"
	"time"
)

var errTransport = errors.New("DNS upstream I/O failed")

// Exchange sends query on a fresh connected UDP socket and retries over a
// fresh TCP connection on a matching truncated response. dial must honor ctx.
// Both attempts share a five-second limit and any earlier caller deadline.
// Neither packet contents nor potentially sensitive dial errors are reported.
func Exchange(ctx context.Context, query []byte, dial func(context.Context, string) (net.Conn, error)) ([]byte, error) {
	return exchange(ctx, query, dial, "udp", "tcp")
}

// ExchangeTCP uses only TCP, with the same validation and deadline as Exchange.
func ExchangeTCP(ctx context.Context, query []byte, dial func(context.Context, string) (net.Conn, error)) ([]byte, error) {
	return exchange(ctx, query, dial, "tcp")
}

func exchange(ctx context.Context, query []byte, dial func(context.Context, string) (net.Conn, error), networks ...string) ([]byte, error) {
	q, err := parseQuery(query)
	if err != nil {
		return nil, err
	}
	if dial == nil {
		return nil, errTransport
	}
	ctx, cancel := context.WithTimeout(ctx, 5*time.Second)
	defer cancel()
	for _, network := range networks {
		if err := ctx.Err(); err != nil {
			return nil, err
		}
		reply, err := attempt(ctx, query, network, dial)
		if ctx.Err() != nil {
			return nil, ctx.Err()
		}
		if err != nil {
			if errors.Is(err, context.DeadlineExceeded) {
				return nil, context.DeadlineExceeded
			}
			if errors.Is(err, context.Canceled) {
				return nil, context.Canceled
			}
			if errors.Is(err, errReply) {
				return nil, errReply
			}
			if deadline, _ := ctx.Deadline(); !time.Now().Before(deadline) {
				return nil, context.DeadlineExceeded
			}
			return nil, errTransport
		}
		truncated, valid := matchReply(reply, be.Uint16(query), q)
		if !valid {
			return nil, errReply
		}
		if !truncated {
			return reply, nil
		}
	}
	return nil, errReply
}

func attempt(ctx context.Context, query []byte, network string, dial func(context.Context, string) (net.Conn, error)) ([]byte, error) {
	conn, err := dial(ctx, network)
	if err != nil {
		if conn != nil {
			conn.Close()
		}
		return nil, err
	}
	if conn == nil {
		return nil, errTransport
	}
	// A deadline alone does not unblock Read on explicit cancellation.
	stop := context.AfterFunc(ctx, func() { conn.Close() })
	defer func() {
		if stop() {
			conn.Close()
		}
	}()
	deadline, _ := ctx.Deadline()
	if err := conn.SetDeadline(deadline); err != nil {
		return nil, err
	}
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	if network == "udp" {
		n, err := conn.Write(query)
		if err != nil {
			return nil, err
		}
		if n != len(query) {
			return nil, io.ErrShortWrite
		}
		buf := make([]byte, maxMessage+1)
		n, err = conn.Read(buf)
		if err != nil {
			return nil, err
		}
		return buf[:n], nil
	}
	frame := make([]byte, 2+len(query))
	be.PutUint16(frame, uint16(len(query)))
	copy(frame[2:], query)
	if n, err := conn.Write(frame); err != nil {
		return nil, err
	} else if n != len(frame) {
		return nil, io.ErrShortWrite
	}
	if _, err := io.ReadFull(conn, frame[:2]); err != nil {
		return nil, err
	}
	n := int(be.Uint16(frame))
	if n < headerSize {
		return nil, errReply
	}
	buf := make([]byte, n)
	_, err = io.ReadFull(conn, buf)
	return buf, err
}
