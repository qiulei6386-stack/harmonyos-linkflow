module linkflow.local/core

go 1.26.0

require linkflow.local/mini-box v0.0.0

replace linkflow.local/mini-box => ../mini-box

require (
	github.com/sagernet/sing v0.9.7-0.20261206004712-46da6330808e
	github.com/sagernet/sing-box v1.14.9
	github.com/sagernet/sing-tun v0.9.7-0.20261210153310-9920e8469dfc
	github.com/sagernet/sing-vmess v0.2.9-0.20261130040717-f97239c0f17e
	golang.org/x/sys v0.38.0
)
