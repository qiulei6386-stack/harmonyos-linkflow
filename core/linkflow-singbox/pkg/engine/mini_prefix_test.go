//go:build singbox

package engine

import (
	"context"
	"testing"
)

func TestMiniPrefixNeverDefersFailover(t *testing.T) {
	ctx, cancel := context.WithCancel(context.Background())
	defer cancel()
	m := &miniInstance{links: &miniNodeLinks{}}
	if m.prefixContext(ctx, "tcp", "") != ctx || m.prefixContext(ctx, "udp", "site.example") != ctx {
		t.Fatal("unexpected marker for a silent stream or datagram")
	}
	single := m.prefixContext(ctx, "tcp", "site.example")
	if single == ctx || single.Done() != ctx.Done() {
		t.Fatal("missing marker or cancellation")
	}
	m.links.nodes = new(nodeFailover)
	if m.prefixContext(ctx, "tcp", "site.example") != ctx {
		t.Fatal("a node could be accepted before writing its header")
	}
}
