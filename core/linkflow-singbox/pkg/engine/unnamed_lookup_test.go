//go:build singbox

package engine

import (
	"bytes"
	"net/netip"
	"os"
	"syscall"
	"testing"
	"time"

	"github.com/sagernet/gvisor/pkg/tcpip/header"

	"linkflow.local/mini-box/sniff/snifftest"
)

// The tunnel names a public resolver as its own, and that one also speaks DNS over TLS. A system that is free to choose
// tries that first, names no server, and then asks nothing of the cores any more: chosen services got the addresses a
// domestic resolver gives for them. Such a connection is refused, and the client falls back to what the cores answer. A
// client that was told to use this server names it, and is left alone.
func TestUnnamedLookupStaysInTheTunnel(t *testing.T) {
	const resolver = "223.5.5.5"
	for _, core := range []string{"sing-box", "mini-box", "sing-box global"} {
		t.Run(core, func(t *testing.T) {
			miniTestProtector(t, func(int) int32 { return 0 })
			pair, err := syscall.Socketpair(syscall.AF_UNIX, syscall.SOCK_DGRAM, 0)
			if err != nil {
				t.Fatal(err)
			}
			t.Cleanup(func() { _ = syscall.Close(pair[0]) })
			if err = syscall.SetNonblock(pair[1], true); err != nil {
				t.Fatal(err)
			}
			peer := os.NewFile(uintptr(pair[1]), "synthetic-tun")
			t.Cleanup(func() { _ = peer.Close() })

			var left func() (routedDial, bool)
			var sent func() []byte
			if core != "mini-box" {
				doc := "smart routing with another exit"
				if core == "sing-box global" {
					doc = "trojan"
				}
				c := openRecordedOn(t, doc, pair[0])
				seen := 0
				left = func() (routedDial, bool) {
					c.rec.mu.Lock()
					defer c.rec.mu.Unlock()
					if len(c.rec.dials) == seen {
						return routedDial{}, false
					}
					seen++
					return c.rec.dials[seen-1], true
				}
				sent = func() []byte {
					c.rec.mu.Lock()
					defer c.rec.mu.Unlock()
					return bytes.Clone(c.rec.sent)
				}
			} else {
				dials := make(chan miniDial, 16)
				spec := routedMiniSpec(t, testPlan())
				spec.LocalDNS = netip.MustParseAddrPort(resolver + ":53")
				instance, err := startMiniInstance(StartParams{TunFd: pair[0]}, spec, miniFakeOutbounds(dials), nil)
				if err != nil {
					t.Fatal(err)
				}
				t.Cleanup(func() { _ = instance.Stop() })
				left = func() (routedDial, bool) {
					select {
					case d := <-dials:
						return routedDial{d.outbound, d.network, d.address}, true
					default:
						return routedDial{}, false
					}
				}
			}

			port := uint16(42000)
			for _, c := range []struct {
				what, to, server string
				split            bool // the ClientHello comes in two pieces
				refused          bool
			}{
				{"a system that tries encryption", resolver + ":853", "", false, true},
				{"the same in two pieces", resolver + ":853", "", true, true},
				{"a client that was told to", resolver + ":853", "dns.alidns.com", false, false},
				{"the same in two pieces", resolver + ":853", "dns.alidns.com", true, false},
				{"another service of the same server", resolver + ":443", "", false, false},
				{"another resolver", "119.29.29.29:853", "", false, false},
			} {
				port++
				to := netip.MustParseAddrPort(c.to)
				send := func(seq, ack uint32, flags header.TCPFlags, payload []byte) {
					t.Helper()
					if _, err := peer.Write(miniFlowPacket(to, port, seq, ack, flags, payload)); err != nil {
						t.Fatal(err)
					}
				}
				var before int
				if sent != nil {
					before = len(sent())
				}
				hello := snifftest.Record(snifftest.Hello(c.server, false, 0))
				send(1000, 0, header.TCPFlagSyn, nil)
				ack := awaitMiniSegment(t, peer, port, header.TCPFlagSyn|header.TCPFlagAck).SequenceNumber() + 1
				first := len(hello)
				if c.split {
					first = 20
				}
				send(1001, ack, header.TCPFlagAck|header.TCPFlagPsh, hello[:first])
				if c.split {
					time.Sleep(20 * time.Millisecond)
					send(1001+uint32(first), ack, header.TCPFlagAck|header.TCPFlagPsh, hello[first:])
				}
				if c.refused && core != "sing-box global" {
					begin := time.Now()
					ended := false
					for !ended {
						h := awaitMiniSegment(t, peer, port, 0)
						ended = h.Flags()&(header.TCPFlagFin|header.TCPFlagRst) != 0
					}
					if took := time.Since(begin); took > time.Second {
						t.Errorf("%s: the client waited %v", c.what, took)
					}
					if d, ok := left(); ok {
						t.Errorf("%s: left %+v", c.what, d)
					}
					continue
				}
				var d routedDial
				waitMini(t, c.what, func() (ok bool) { d, ok = left(); return ok })
				if d.address != c.to {
					t.Errorf("%s: left %+v", c.what, d)
				}
				if sent != nil {
					waitMini(t, "the whole ClientHello", func() bool { return len(sent()) >= before+len(hello) })
					if !bytes.Equal(sent()[before:], hello) {
						t.Errorf("%s: the ClientHello arrived changed", c.what)
					}
				}
			}
		})
	}
}
