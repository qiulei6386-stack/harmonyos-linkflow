package minibox

import (
	"bytes"
	"context"
)

// The table belongs to one engine with one immutable routing policy. It holds
// only outstanding requests. It is emptied on a DNS reset or network change, never by polling.
type dnsPendingSet map[string]*dnsPending

func (batch dnsPendingSet) cancelAll() {
	for key, p := range batch {
		delete(batch, key)
		p.cancel()
	}
}

type dnsPending struct {
	done    chan struct{}
	cancel  context.CancelFunc
	waiters int
	reply   []byte
	err     error
}

func (e *Engine) batchDNS(ctx context.Context, q []byte, epoch uint64,
	run func(context.Context, []byte) ([]byte, error)) ([]byte, error) {
	return e.batchIn(ctx, q, epoch, &e.dnsBatch, run)
}

func (e *Engine) batchIn(ctx context.Context, q []byte, epoch uint64, pending *dnsPendingSet,
	run func(context.Context, []byte) ([]byte, error)) ([]byte, error) {
	// Keep the fast path for uncommonly large packets and bound transient memory.
	if len(q) > 1232 {
		return run(ctx, q)
	}
	// All bytes except the transaction ID participate, including case, flags
	// and EDNS options. Question() has already checked the header.
	key := string(q[2:])
	e.mu.Lock()
	if epoch != e.dnsEpoch {
		e.mu.Unlock()
		return nil, ErrChanged
	}
	batch := *pending
	p := batch[key]
	if p == nil {
		if len(batch) >= 128 {
			e.mu.Unlock()
			return run(ctx, q)
		}
		if batch == nil {
			batch = make(dnsPendingSet)
			*pending = batch
		}
		// One caller leaving must not invalidate anyone else's outstanding query.
		// dnswire still enforces its five second deadline for the whole exchange.
		shared, cancel := context.WithCancel(context.WithoutCancel(ctx))
		p = &dnsPending{done: make(chan struct{}), cancel: cancel}
		batch[key] = p
		packet := bytes.Clone(q)
		go func() {
			reply, err := run(shared, packet)
			cancel()
			e.mu.Lock()
			if batch[key] == p {
				delete(batch, key)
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
	if p.waiters == 0 && batch[key] == p {
		delete(batch, key)
		p.cancel()
	}
	stale := epoch != e.dnsEpoch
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
