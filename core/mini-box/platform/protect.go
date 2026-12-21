package platform

import (
	"context"
	"errors"
	"fmt"
	"net"
	"net/netip"
	"sync"
	"sync/atomic"
	"syscall"
)

// DialFunc has the signature of the engine's outbound dial (minibox.DialFunc) and of the dial argument
// of the proxy adapters (trojan.New, socks5.New). Dialer.DialContext is one.
type DialFunc = func(ctx context.Context, network, address string) (net.Conn, error)

// SocketProtector keeps one engine socket out of the tunnel before it connects. fd is the raw socket
// (a descriptor on Unix-like hosts, a SOCKET handle on Windows); network is "tcp4", "tcp6", "udp4" or
// "udp6". Android and HarmonyOS call their VPN protect API; Windows binds the socket to the current
// physical interface.
type SocketProtector interface {
	ProtectSocket(network string, fd uintptr) error
}

// ProtectorFunc adapts a function to SocketProtector.
type ProtectorFunc func(network string, fd uintptr) error

// ProtectSocket calls f.
func (f ProtectorFunc) ProtectSocket(network string, fd uintptr) error { return f(network, fd) }

var (
	// ErrProtectorRequired: this host does not exclude the engine by itself and no protector was given.
	ErrProtectorRequired = errors.New("platform: this host must keep engine sockets out of the tunnel")
	// ErrProtectFailed: a socket could not be protected. It was closed without connecting, and the
	// dialer stopped, together with the session it belongs to.
	ErrProtectFailed = errors.New("platform: socket could not be kept out of the tunnel")
	// ErrDialerStopped: the dialer's session closed; nothing is dialed any more.
	ErrDialerStopped = errors.New("platform: dialer stopped")
	// ErrDialerInUse: a dialer serves one session only.
	ErrDialerInUse = errors.New("platform: dialer already belongs to a session")
	// ErrNoResolver: a name was to be dialed on a host that needs protected resolvers, and none is set.
	ErrNoResolver = errors.New("platform: no protected resolver for a name")
	// ErrDialerConfig: invalid dialer options.
	ErrDialerConfig = errors.New("platform: invalid dialer options")
)

// DialerOptions tune NewDialer. The zero value is valid.
type DialerOptions struct {
	// Timeouts and the like. Its own control hook still runs, before the protection. Leave its Resolver
	// nil: names go through Resolvers. TCP keep-alive probes stay off unless KeepAlive is positive or
	// KeepAliveConfig is enabled: an idle tunnel sends nothing of its own.
	Base *net.Dialer

	// Literal DNS servers reachable on the physical network. A dial to a name (a direct flow to a
	// domain) resolves it on demand through them, over protected sockets. Where the host does not
	// exclude the engine by itself and this is empty, names are refused instead of being handed to the
	// system resolver, whose sockets cannot be protected from here.
	Resolvers []netip.AddrPort
}

// Dialer is the dial path for one engine's outbounds on one host: use DialContext as the engine's
// direct outbound and as the dial function of the proxy adapters. Where the OS does not exclude the
// engine by itself, every socket (name lookups included) is protected before it connects. A socket
// that cannot be protected is closed unused and stops the dialer for good: nothing loops through the
// tunnel, nothing leaks past it, nothing is retried on an unprotected path. A Dialer serves one
// session; build a new one for the next session.
type Dialer struct {
	kind      Kind
	protector SocketProtector
	implicit  bool
	names     bool
	dialer    net.Dialer
	resolvers []string
	turn      atomic.Uint32

	mu      sync.Mutex
	failure error    // the first protection failure; nothing is dialed after it
	closed  bool     // the session closed
	session *Session // the session a protection failure stops
}

// NewDialer returns the dialer for the engine's outbounds on host p.
func NewDialer(p Profile, protector SocketProtector, opts DialerOptions) (*Dialer, error) {
	if err := requireProtector(p, protector); err != nil {
		return nil, err
	}
	d := &Dialer{kind: p.Kind, protector: protector, implicit: p.Protection == ProtectImplicit}
	if opts.Base != nil {
		d.dialer = *opts.Base
	}
	if d.dialer.Resolver != nil {
		return nil, fmt.Errorf("%w: use Resolvers instead of a base resolver", ErrDialerConfig)
	}
	if !d.dialer.KeepAliveConfig.Enable && d.dialer.KeepAlive <= 0 {
		d.dialer.KeepAlive = -1
	}
	for _, r := range opts.Resolvers {
		a := r.Addr()
		if !r.IsValid() || r.Port() == 0 || a.Zone() != "" || a.IsUnspecified() || a.IsMulticast() {
			return nil, fmt.Errorf("%w: a resolver must be a literal unicast address with a port", ErrDialerConfig)
		}
		d.resolvers = append(d.resolvers, r.String())
	}
	if !d.implicit {
		// A dialer with ControlContext ignores Control, so the protection always goes through
		// ControlContext and the earlier hook (whichever Go would have used) runs in front of it.
		prevCtx, prev := d.dialer.ControlContext, d.dialer.Control
		d.dialer.Control = nil
		d.dialer.ControlContext = func(ctx context.Context, network, address string, c syscall.RawConn) error {
			if prevCtx != nil {
				if err := prevCtx(ctx, network, address, c); err != nil {
					return err
				}
			} else if prev != nil {
				if err := prev(network, address, c); err != nil {
					return err
				}
			}
			return d.protect(network, c)
		}
	}
	if len(d.resolvers) > 0 {
		lookup := d.dialer // the same protection, and no resolver: resolver addresses are literal
		d.dialer.Resolver = &net.Resolver{
			PreferGo: true,
			Dial: func(ctx context.Context, network, _ string) (net.Conn, error) {
				if err := d.stopped(); err != nil {
					return nil, err
				}
				i := (d.turn.Add(1) - 1) % uint32(len(d.resolvers))
				return lookup.DialContext(ctx, network, d.resolvers[i])
			},
		}
	}
	d.names = d.implicit || len(d.resolvers) > 0
	return d, nil
}

// DialContext dials one engine socket on the physical network. A name is resolved only now, for this
// dial (see DialerOptions.Resolvers).
func (d *Dialer) DialContext(ctx context.Context, network, address string) (net.Conn, error) {
	if err := d.stopped(); err != nil {
		return nil, err
	}
	if !d.names {
		host, _, err := net.SplitHostPort(address)
		if err != nil {
			return nil, err
		}
		if _, err := netip.ParseAddr(host); err != nil {
			return nil, ErrNoResolver
		}
	}
	conn, err := d.dialer.DialContext(ctx, network, address)
	if err != nil {
		if stop := d.stopped(); stop != nil {
			return nil, stop
		}
		return nil, err
	}
	if err := d.stopped(); err != nil {
		// Stopped while this socket connected: it must not be handed out.
		conn.Close()
		return nil, err
	}
	return conn, nil
}

// Failure returns the first protection failure, with the host's detail, or nil.
func (d *Dialer) Failure() error {
	d.mu.Lock()
	defer d.mu.Unlock()
	return d.failure
}

func (d *Dialer) protect(network string, c syscall.RawConn) error {
	if err := d.stopped(); err != nil {
		return err
	}
	var failed error
	if err := c.Control(func(fd uintptr) { failed = d.protector.ProtectSocket(network, fd) }); err != nil {
		failed = err
	}
	if failed == nil {
		return nil
	}
	err := fmt.Errorf("%w: %v", ErrProtectFailed, failed)
	d.trip(err)
	return err
}

func (d *Dialer) stopped() error {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.failure != nil {
		return ErrProtectFailed
	}
	if d.closed {
		return ErrDialerStopped
	}
	return nil
}

// trip records the first protection failure and stops the session, outside the dialer's lock.
func (d *Dialer) trip(err error) {
	d.mu.Lock()
	if d.failure != nil {
		d.mu.Unlock()
		return
	}
	d.failure = err
	s := d.session
	d.mu.Unlock()
	if s != nil {
		s.protectionLost(err)
	}
}

func (d *Dialer) attach(s *Session) error {
	d.mu.Lock()
	defer d.mu.Unlock()
	if d.failure != nil {
		return d.failure
	}
	if d.session != nil || d.closed {
		return ErrDialerInUse
	}
	d.session = s
	return nil
}

func (d *Dialer) release() {
	d.mu.Lock()
	d.closed = true
	d.mu.Unlock()
}

func requireProtector(p Profile, protector SocketProtector) error {
	switch p.Protection {
	case ProtectImplicit:
		return nil
	case ProtectPerSocket, ProtectBindInterface:
		if protector == nil {
			return fmt.Errorf("%w (%s, %s)", ErrProtectorRequired, p.Kind, p.Protection)
		}
		return nil
	default:
		return fmt.Errorf("%w: unknown protection %q", ErrProtectorRequired, string(p.Protection))
	}
}
