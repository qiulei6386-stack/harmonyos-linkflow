package minibox

import (
	"bytes"
	"context"
)

// The table belongs to one engine with one immutable routing policy. It holds
// only outstanding requests. It is emptied on network change, never by polling.
type dnsPending struct {
	done    chan struct{}
	cancel  context.CancelFunc
	waiters int
	reply   []byte
	err     error
}

func (e *Engine) batchDNS(ctx context.Context, q []byte, epoch uint64,
	run func(context.Context, []byte) ([]byte, error)) ([]byte, error) {
	// Keep the fast path for uncommonly large packets and bound transient memory.
	if len(q) > 1232 {
		return run(ctx, q)
	}
	// All bytes except the transaction ID participate, including case, flags
	// and EDNS options. Question() has already checked the header.
	key := string(q[2:])
	e.mu.Lock()
	if epoch != e.state.Generation {
		e.mu.Unlock()
		return nil, ErrChanged
	}
	p := e.dnsBatch[key]
	if p == nil {
		if len(e.dnsBatch) >= 128 {
			e.mu.Unlock()
			return run(ctx, q)
		}
		if e.dnsBatch == nil {
			e.dnsBatch = make(map[string]*dnsPending)
		}
		// One caller leaving must not invalidate anyone else's outstanding query.
		// dnswire still enforces its five second deadline for the whole exchange.
		shared, cancel := context.WithCancel(context.WithoutCancel(ctx))
		p = &dnsPending{done: make(chan struct{}), cancel: cancel}
		e.dnsBatch[key] = p
		packet := bytes.Clone(q)
		go func() {
			reply, err := run(shared, packet)
			cancel()
			e.mu.Lock()
			if e.dnsBatch[key] == p {
				delete(e.dnsBatch, key)
			}
			p.reply, p.err = reply, err
			close(p.done)
			e.mu.Unlock()
		}()
	}
	p.waiters++
	e.mu.Unlock()
	select {
	case <-ctx.Done():
	case <-p.done:
	}
	e.mu.Lock()
	p.waiters--
	if p.waiters == 0 && e.dnsBatch[key] == p {
		delete(e.dnsBatch, key)
		p.cancel()
	}
	stale := epoch != e.state.Generation
	e.mu.Unlock()
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	if stale {
		return nil, ErrChanged
	}
	if p.err != nil {
		return nil, p.err
	}
	reply := bytes.Clone(p.reply)
	copy(reply, q[:2])
	return reply, nil
}
