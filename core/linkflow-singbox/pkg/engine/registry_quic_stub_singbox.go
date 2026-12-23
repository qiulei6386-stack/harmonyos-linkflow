//go:build singbox && !with_quic

package engine

import (
	"context"

	"github.com/sagernet/sing-box/adapter"
	"github.com/sagernet/sing-box/adapter/outbound"
	C "github.com/sagernet/sing-box/constant"
	"github.com/sagernet/sing-box/log"
	"github.com/sagernet/sing-box/option"
)

// A build without QUIC says so, instead of calling the types unknown.
func registerQUICOutbounds(out *outbound.Registry) {
	outbound.Register[option.Hysteria2OutboundOptions](out, C.TypeHysteria2, func(context.Context, adapter.Router, log.ContextLogger, string, option.Hysteria2OutboundOptions) (adapter.Outbound, error) {
		return nil, C.ErrQUICNotIncluded
	})
	outbound.Register[option.TUICOutboundOptions](out, C.TypeTUIC, func(context.Context, adapter.Router, log.ContextLogger, string, option.TUICOutboundOptions) (adapter.Outbound, error) {
		return nil, C.ErrQUICNotIncluded
	})
}
