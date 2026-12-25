module linkflow.local/core

go 1.26.0

require linkflow.local/mini-box v0.0.0

replace linkflow.local/mini-box => ../mini-box

require (
	github.com/anytls/sing-anytls v0.0.11
	github.com/sagernet/quic-go v0.61.0-sing-box-mod.16 // the version sing-box itself requires
	github.com/sagernet/sing v0.9.7-0.20261206004712-46da6330808e
	github.com/sagernet/sing-box v1.14.9
	github.com/sagernet/sing-quic v0.7.2-0.20261207120018-a512d1004402
	github.com/sagernet/sing-shadowsocks v0.2.9-0.20260929204512-65740e0f0e3e // tests only: the server half
	github.com/sagernet/sing-shadowsocks2 v0.2.2-0.20261130040933-46f0d2cda3d6
	github.com/sagernet/sing-tun v0.9.7-0.20261210153310-9920e8469dfc
	github.com/sagernet/sing-vmess v0.2.9-0.20261130040717-f97239c0f17e
	golang.org/x/net v0.58.0 // the version sing-box itself requires
	golang.org/x/sys v0.38.0
)
