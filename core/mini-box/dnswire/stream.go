package dnswire

import (
	"context"
	"errors"
	"io"
	"math/rand/v2"
	"net"
	"os"
	"sync"
	"time"
)

// ErrEnded reports that a shared connection ended before it answered. It says nothing about the name: the query can
// be asked again on another connection.
var ErrEnded = errors.New("DNS connection ended")

// A resolver that has not said anything for this long, while a query waits on a connection that was used before, is
// taken for gone: the device slept, or a NAT forgot the connection. A new connection is not judged this way, so a name
// that takes long to resolve is asked a second time at most.
const streamPatience = 1500 * time.Millisecond

// How long a stream goes on reading after a query could not be written. As a rule its reader finds the end at once.
const streamDrain = 100 * time.Millisecond

// Stream shares one TCP or TLS connection to a resolver among queries (RFC 7766): they are sent without waiting for
// each other and answered in any order. It ends itself after idle without a query, when the resolver closes it, or
// when it stops answering. It never sends anything of its own.
type Stream struct {
	conn  net.Conn
	ended func(refused bool)
	now   func() time.Time
	turn  chan struct{} // held while a query is written; waiting for it can be given up

	mu       sync.Mutex
	idle     time.Duration
	over     bool
	lasted   bool // see Lasted
	draining bool
	next     uint16
	waiting  map[uint16]*streamQuery
	answered uint64
	rested   time.Time // the wall clock when the last query was done: Go's monotonic clock stops in a sleeping device
	timer    *time.Timer
}

type streamQuery struct {
	match func(reply []byte) (truncated, valid bool)
	done  chan struct{}
	reply []byte
	err   error
}

// NewStream takes over conn. ended is called once, from its own goroutine, when the stream takes no more queries;
// refused says that the resolver closed it after its first answer although there was more to do, as one that answers a
// single query per connection does.
func NewStream(conn net.Conn, idle time.Duration, ended func(refused bool)) *Stream {
	s := &Stream{conn: conn, idle: idle, ended: ended, now: time.Now, turn: make(chan struct{}, 1),
		next: uint16(rand.Uint32()), waiting: map[uint16]*streamQuery{}}
	s.mu.Lock()
	s.restLocked()
	s.mu.Unlock()
	go s.read()
	return s
}

// Exchange sends query and waits for its answer, with the checks Exchange and ExchangeTCP make. ctx must have a
// deadline.
func (s *Stream) Exchange(ctx context.Context, query []byte) ([]byte, error) {
	question, err := parseQuery(query)
	if err != nil {
		return nil, err
	}
	if err := ctx.Err(); err != nil {
		return nil, err
	}
	q := &streamQuery{done: make(chan struct{})}
	id, before, err := s.join(q, func(reply []byte, id uint16) (bool, bool) { return matchReply(reply, id, question) })
	if err != nil {
		return nil, err
	}
	frame := make([]byte, 2+len(query))
	be.PutUint16(frame, uint16(len(query)))
	copy(frame[2:], query)
	be.PutUint16(frame[2:], id)

	deadline, _ := ctx.Deadline()
	limit := deadline
	var timer *time.Timer
	var silent <-chan time.Time
	if before > 0 {
		timer = time.NewTimer(streamPatience)
		defer timer.Stop()
		silent = timer.C
		if soon := time.Now().Add(streamPatience); limit.IsZero() || soon.Before(limit) {
			limit = soon
		}
	}
	turn := s.turn
	for {
		select {
		case turn <- struct{}{}:
			turn = nil // written once
			// Queue admission can win the select even after cancellation.
			// Until a frame is actually started, abandon only this query.
			if err := streamBudgetErr(ctx, limit); err != nil {
				<-s.turn
				s.forget(id, q)
				return nil, err
			}
			err := s.conn.SetWriteDeadline(limit)
			if canceled := streamBudgetErr(ctx, limit); canceled != nil {
				<-s.turn
				s.forget(id, q)
				return nil, canceled
			}
			if err == nil {
				_, err = s.conn.Write(frame)
			}
			<-s.turn
			if timer != nil {
				// The queue and write still share their original bound. Only
				// after sending the query can we judge resolver silence. Reuse
				// the same timer and never extend the caller's total budget.
				if err != nil || !deadline.IsZero() && time.Until(deadline) <= streamPatience {
					timer.Stop()
					silent = nil
				} else {
					timer.Reset(streamPatience)
				}
			}
			if errors.Is(err, os.ErrDeadlineExceeded) {
				s.end(false)
			} else if err != nil {
				// A resolver that answers one query for each connection has closed this one. Its answer may have
				// arrived without being looked at yet, so the reader ends the stream.
				time.AfterFunc(streamDrain, func() { s.end(true) })
			}
		case <-q.done:
			if q.err != nil {
				return nil, q.err
			}
			be.PutUint16(q.reply, be.Uint16(query))
			return q.reply, nil
		case <-ctx.Done():
			s.forget(id, q)
			return nil, ctx.Err()
		case <-silent:
			if err := streamBudgetErr(ctx, deadline); err != nil {
				s.forget(id, q)
				return nil, err
			}
			if turn != nil {
				// Time waiting for the writer is not resolver silence.
				s.forget(id, q)
				return nil, ErrEnded
			}
			silent = nil
			s.mu.Lock()
			if s.answered == before {
				s.endLocked(false)
			}
			s.mu.Unlock()
		}
	}
}

// A deadline can pass before its cancellation callback is scheduled.
// An internal reuse limit instead asks for a retry on another connection.
func streamBudgetErr(ctx context.Context, limit time.Time) error {
	if err := ctx.Err(); err != nil {
		return err
	}
	if !limit.IsZero() && !time.Now().Before(limit) {
		if deadline, ok := ctx.Deadline(); ok && !deadline.After(limit) {
			return context.DeadlineExceeded
		}
		return ErrEnded
	}
	return nil
}

// join registers q under an ID of its own and returns it with the number of answers the stream has read so far.
func (s *Stream) join(q *streamQuery, match func([]byte, uint16) (bool, bool)) (uint16, uint64, error) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if !s.over && len(s.waiting) == 0 {
		if rest := s.now().Round(0).Sub(s.rested); rest < 0 || rest >= s.idle {
			s.endLocked(false) // its time was up while the device slept
		}
	}
	if s.over || s.draining || len(s.waiting) >= 1<<15 {
		return 0, 0, ErrEnded
	}
	if s.timer != nil {
		s.timer.Stop()
		s.timer = nil
	}
	for {
		s.next++
		if _, taken := s.waiting[s.next]; !taken {
			break
		}
	}
	id := s.next
	q.match = func(reply []byte) (bool, bool) { return match(reply, id) }
	s.waiting[id] = q
	return id, s.answered, nil
}

// Over reports whether the stream takes no more queries.
func (s *Stream) Over() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.over || s.draining
}

// Lasted tells of a stream that has ended whether the resolver takes more than one query on a connection: it answered
// several, or did not close it after the only one.
func (s *Stream) Lasted() bool {
	s.mu.Lock()
	defer s.mu.Unlock()
	return s.lasted
}

// RetireUnanswered stops assigning new work to a silent resolver. Queries
// already in flight keep their individual deadlines and can still finish.
func (s *Stream) RetireUnanswered() {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.over || s.answered != 0 {
		return
	}
	s.draining = true
	if len(s.waiting) == 0 {
		s.endLocked(false)
	}
}

// forget drops a query nobody waits for. An answer that comes later matches nothing.
func (s *Stream) forget(id uint16, q *streamQuery) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.waiting[id] == q { // the 16-bit ID may have been issued again
		delete(s.waiting, id)
		s.restLocked()
	}
}

// KeepIdle changes for how long the stream waits for a next query, also if it is waiting already.
func (s *Stream) KeepIdle(idle time.Duration) {
	s.mu.Lock()
	defer s.mu.Unlock()
	if s.over || s.idle == idle {
		return
	}
	s.idle = idle
	if s.timer == nil {
		return // it is in use
	}
	s.timer.Stop()
	if left := idle - s.now().Round(0).Sub(s.rested); left > 0 {
		s.waitLocked(left)
	} else {
		s.endLocked(false)
	}
}

// restLocked starts the time after which an unused stream ends. It is the only timer while no query waits.
func (s *Stream) restLocked() {
	if s.over || len(s.waiting) != 0 {
		return
	}
	if s.draining {
		s.endLocked(false)
		return
	}
	s.rested = s.now().Round(0)
	s.waitLocked(s.idle)
}

func (s *Stream) waitLocked(d time.Duration) {
	var timer *time.Timer
	timer = time.AfterFunc(d, func() {
		s.mu.Lock()
		defer s.mu.Unlock()
		if s.timer == timer {
			s.endLocked(false)
		}
	})
	s.timer = timer
}

func (s *Stream) end(refused bool) {
	s.mu.Lock()
	defer s.mu.Unlock()
	s.endLocked(refused)
}

// endLocked ends the stream. closed: the resolver did.
func (s *Stream) endLocked(closed bool) {
	if s.over {
		return
	}
	s.over = true
	s.lasted = s.answered > 1 || s.answered == 1 && !closed
	if s.timer != nil {
		s.timer.Stop()
		s.timer = nil
	}
	refused := closed && s.answered == 1 && len(s.waiting) > 0
	for id, q := range s.waiting {
		delete(s.waiting, id)
		q.err = ErrEnded
		close(q.done)
	}
	go func() {
		_ = s.conn.Close() // may wait to say goodbye on a dead path; nobody waits for it
		if s.ended != nil {
			s.ended(refused)
		}
	}()
}

func (s *Stream) read() {
	for {
		var size [2]byte
		if _, err := io.ReadFull(s.conn, size[:]); err != nil {
			s.end(!errors.Is(err, net.ErrClosed)) // closed on this side: nothing the resolver did
			return
		}
		n := int(be.Uint16(size[:]))
		if n < headerSize {
			s.end(false)
			return
		}
		reply := make([]byte, n)
		if _, err := io.ReadFull(s.conn, reply); err != nil {
			s.end(!errors.Is(err, net.ErrClosed))
			return
		}
		s.mu.Lock()
		s.answered++
		id := be.Uint16(reply)
		if q := s.waiting[id]; q != nil {
			delete(s.waiting, id)
			if truncated, valid := q.match(reply); truncated || !valid {
				q.err = errReply
			} else {
				q.reply = reply
			}
			close(q.done)
			s.restLocked()
		}
		s.mu.Unlock()
	}
}
