//go:build singbox

package engine

import (
	"net"

	"github.com/sagernet/sing-vmess/vless"
	M "github.com/sagernet/sing/common/metadata"
)

// miniVLESSXUDP opens the XUDP session of one UDP destination on a secured REALITY stream with sing-vmess's
// client, as sing-box's VLESS outbound does when a document names no packet encoding (the App's documents
// name none): the request goes out with the first datagram, and Vision, when the node uses it, wraps the
// session as it wraps a TCP stream. miniVLESSDatagram (mini_vless.go) gives it mini-box's connected-flow
// lifecycle.
//
// API used, to confirm on the Mac against the sing-vmess version go.singbox.mod pins (the one sing-box
// v1.14.9 calls for the same purpose): (*vless.Client).DialEarlyXUDPPacketConn(conn, destination), whose
// result is a net.Conn bound to the destination and also reports each datagram's source through ReadFrom.
// If the name or the result type differs in that release, adjust it here only.
func miniVLESSXUDP(client *vless.Client) func(net.Conn, string) (net.Conn, error) {
	return func(conn net.Conn, target string) (net.Conn, error) {
		return client.DialEarlyXUDPPacketConn(conn, M.ParseSocksaddr(target))
	}
}
