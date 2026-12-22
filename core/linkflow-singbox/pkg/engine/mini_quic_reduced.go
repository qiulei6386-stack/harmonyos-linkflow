//go:build !singbox || !with_quic

package engine

import "crypto/x509"

// Without the QUIC library Hysteria2 and TUIC nodes are refused before anything starts, like REALITY without
// uTLS. The formal build has it.
const miniQUICLinked = false

func newMiniHysteria2Outbound(miniHysteria2Options, miniVLESSDialFunc, *x509.CertPool) (*miniQUICOutbound, error) {
	return nil, errMiniQUICDial
}

func newMiniTUICOutbound(miniTUICOptions, miniVLESSDialFunc, *x509.CertPool) (*miniQUICOutbound, error) {
	return nil, errMiniQUICDial
}
