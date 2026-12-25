package trojan

import (
	"context"
	"crypto/tls"
	"errors"
	"io"
	"net"
	"sync/atomic"
	"testing"
	"time"
)

type counted struct {
	net.Conn
	read *atomic.Int64
}

func (c counted) Read(p []byte) (int, error) {
	n, err := c.Conn.Read(p)
	c.read.Add(int64(n))
	return n, err
}

// sessionNode answers every connection with a dot and tells whether it took up an earlier session.
type sessionNode struct {
	config  *tls.Config
	resumed chan bool
	bytes   atomic.Int64 // from the node, of the last connection
}

func newSessionNode(t *testing.T) (*sessionNode, *client) {
	t.Helper()
	cert, pool := identity(t)
	n := &sessionNode{config: &tls.Config{Certificates: []tls.Certificate{cert}}, resumed: make(chan bool, 1)}
	c, err := newClient(testEndpoint, testName, "abc", func(context.Context, string, string) (net.Conn, error) {
		client, server := pair(t)
		n.bytes.Store(0)
		_ = server.SetDeadline(time.Now().Add(3 * time.Second))
		go func() {
			defer server.Close()
			s := tls.Server(server, n.config)
			if s.Handshake() != nil {
				return // the client did not like it
			}
			n.resumed <- s.ConnectionState().DidResume
			if expect(s, authLine+"\x01"+nameDst+"\r\n") == nil {
				_, _ = io.WriteString(s, ".")
			}
		}()
		return counted{client, &n.bytes}, nil
	})
	if err != nil {
		t.Fatal(err)
	}
	c.config.RootCAs = pool
	return n, c
}

// ask makes one connection and reports whether it took up an earlier session, and what the node sent.
func (n *sessionNode) ask(t *testing.T, c *client) (resumed bool, bytes int64) {
	t.Helper()
	conn, err := c.connect(t.Context(), "tcp", "api.example:443")
	if err != nil {
		t.Fatal(err)
	}
	defer conn.Close()
	if err := expect(conn, "."); err != nil {
		t.Fatal(err)
	}
	return <-n.resumed, n.bytes.Load()
}

func TestLaterConnectionsTakeUpTheSession(t *testing.T) {
	n, c := newSessionNode(t)
	resumed, first := n.ask(t, c)
	if resumed {
		t.Fatal("there was no session yet")
	}
	for range 3 {
		// This certificate is tiny. Those of public nodes with their chain and signature have about 4 KB.
		if resumed, later := n.ask(t, c); !resumed || first-later < 300 {
			t.Fatalf("resumed %v, %d bytes from the node, at first %d", resumed, later, first)
		}
	}
	// The node was restarted and knows nothing of it.
	n.config = &tls.Config{Certificates: n.config.Certificates}
	if resumed, _ := n.ask(t, c); resumed {
		t.Fatal("a session that the node does not know")
	}
	if resumed, _ := n.ask(t, c); !resumed {
		t.Fatal("the new session was not kept")
	}
}

// A node that does not do this, or has it switched off, is used as before.
func TestNodeWithoutSessions(t *testing.T) {
	n, c := newSessionNode(t)
	n.config.SessionTicketsDisabled = true
	for range 2 {
		if resumed, _ := n.ask(t, c); resumed {
			t.Fatal("the node has no sessions")
		}
	}
}

// The certificates of the first connection are looked at again whenever a session is taken up.
func TestSessionDoesNotReplaceTheCertificate(t *testing.T) {
	for name, change := range map[string]func(*testing.T, *client){
		"no longer valid": func(_ *testing.T, c *client) {
			c.config.Time = func() time.Time { return time.Now().Add(2 * time.Hour) }
		},
		"no longer trusted": func(t *testing.T, c *client) { _, c.config.RootCAs = identity(t) },
	} {
		t.Run(name, func(t *testing.T) {
			n, c := newSessionNode(t)
			n.ask(t, c)
			if resumed, _ := n.ask(t, c); !resumed {
				t.Fatal("no session to begin with")
			}
			change(t, c)
			if conn, err := c.connect(t.Context(), "tcp", "api.example:443"); !errors.Is(err, errTLS) {
				if err == nil {
					conn.Close()
				}
				t.Fatalf("got %v, want a refused certificate", err)
			}
		})
	}
}
