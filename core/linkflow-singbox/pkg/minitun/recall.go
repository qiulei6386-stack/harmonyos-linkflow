//go:build singbox

package minitun

import (
	"net/netip"
	"sync"
	"time"

	"linkflow.local/mini-box/sniff"
)

// Recall remembers what datagram flows named, for some minutes after they ended. A QUIC connection names its
// server only in its first packets. When it goes on after a minute of silence, or on another network, nothing
// in its packets says where it belongs, and their address alone could send them through another exit. An entry
// holds for exactly the client's and the server's address and port, so it speaks for that connection and for
// no other. There is no timer: an entry that is over goes when it is looked up or when room is needed. The
// zero value is ready for use. A nil Recall remembers nothing.
type Recall struct {
	mu    sync.Mutex
	flows map[flowID]recalled
}

const (
	recallTime  = 5 * time.Minute
	recallLimit = flowLimit
)

type flowID struct{ client, server netip.AddrPort }

type recalled struct {
	request sniff.Result
	until   time.Time // on the wall clock, which goes on while the device sleeps
}

// find returns what the flow named before; no name when that is not known.
func (r *Recall) find(id flowID) sniff.Result {
	if r == nil {
		return sniff.Result{}
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	e, ok := r.flows[id]
	if !ok {
		return sniff.Result{}
	}
	if !time.Now().Round(0).Before(e.until) {
		delete(r.flows, id)
		return sniff.Result{}
	}
	return e.request
}

// keep notes what a flow that is ending had named. A connection that named nothing takes the place of an
// earlier one from the same port.
func (r *Recall) keep(id flowID, request sniff.Result) {
	if r == nil {
		return
	}
	r.mu.Lock()
	defer r.mu.Unlock()
	if request.Name == "" {
		delete(r.flows, id)
		return
	}
	if _, known := r.flows[id]; !known && len(r.flows) >= recallLimit {
		var first flowID
		var end time.Time
		for k, e := range r.flows {
			if end.IsZero() || e.until.Before(end) {
				first, end = k, e.until
			}
		}
		delete(r.flows, first)
	}
	if r.flows == nil {
		r.flows = make(map[flowID]recalled)
	}
	r.flows[id] = recalled{request, time.Now().Round(0).Add(recallTime)}
}
