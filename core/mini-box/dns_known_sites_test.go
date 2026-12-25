//go:build go1.25

package minibox

import (
	"context"
	"errors"
	"net"
	"net/netip"
	"slices"
	"testing"
	"testing/synctest"
	"time"
)

// A site that is on no list and turned out to be domestic was asked for through the node again each time its answer
// expired and after every change of the network. While the node was down it did not open at all.

const (
	siteA     = 1
	siteAAAA  = 28
	siteHTTPS = 65
)

var (
	siteFromNode = netip.MustParseAddr("114.114.114.114")
	siteAtHome   = netip.MustParseAddr("114.5.6.7")
	siteAbroad   = netip.MustParseAddr("203.0.113.9")
)

// siteLookup asks as an application does and tells who was asked, in order, and the addresses.
func siteLookup(t *testing.T, e *Engine, r *domesticResolvers, name string, kind uint16) (asked []string, got []netip.Addr, err error) {
	t.Helper()
	before := len(r.askedNow())
	reply, err := e.ExchangeDNS(context.Background(), domesticQuery(name, kind))
	if err == nil {
		got = domesticAnswerAddrs(t, reply)
	}
	return r.askedNow()[before:], got, err
}

// inSiteEngine runs test with an engine that has resolved shop.example once, a domestic site on no list.
func inSiteEngine(t *testing.T, test func(t *testing.T, e *Engine, r *domesticResolvers)) {
	t.Helper()
	synctest.Test(t, func(t *testing.T) {
		e, r := domesticEngine(t, true)
		r.remote["shop.example"], r.direct["shop.example"] = siteFromNode, siteAtHome
		asked, got, err := siteLookup(t, e, r, "shop.example", siteA)
		if err != nil || !slices.Equal(asked, []string{"proxy:shop.example", "direct:shop.example"}) || !slices.Equal(got, []netip.Addr{siteAtHome}) {
			t.Fatalf("the first lookup asked %v and got %v, %v", asked, got, err)
		}
		test(t, e, r)
	})
}

func expired()                        { time.Sleep(2 * time.Minute) }
func nodeDown(e *Engine, cause error) { e.out.Proxy = failingDial(cause) }
func failingDial(cause error) DialFunc {
	return func(context.Context, string, string) (net.Conn, error) { return nil, cause }
}
func (r *domesticResolvers) set(f func()) { r.mu.Lock(); defer r.mu.Unlock(); f() }

func TestKnownDomesticSiteIsAskedForDirectly(t *testing.T) {
	for name, again := range map[string]func(e *Engine){
		"its answer expired":              func(*Engine) { expired() },
		"the network changed":             func(e *Engine) { _ = e.UpdateNetwork("cellular", true) },
		"the lookups were started over":   func(e *Engine) { e.ResetDNS() },
		"the node is down":                func(e *Engine) { expired(); nodeDown(e, errors.New("synthetic: no way to the node")) },
		"written with other letter cases": func(*Engine) { expired() },
	} {
		t.Run(name, func(t *testing.T) {
			inSiteEngine(t, func(t *testing.T, e *Engine, r *domesticResolvers) {
				again(e)
				moved := netip.MustParseAddr("114.9.9.9")
				r.set(func() { r.direct["shop.example"], r.direct["SHOP.example"] = moved, moved })
				site := "shop.example"
				if name == "written with other letter cases" {
					site = "SHOP.example"
				}
				asked, got, err := siteLookup(t, e, r, site, siteA)
				if err != nil || !slices.Equal(got, []netip.Addr{moved}) {
					t.Fatalf("got %v, %v, want what the domestic resolver says now", got, err)
				}
				if !slices.Equal(asked, []string{"direct:" + site}) {
					t.Fatalf("asked %v", asked)
				}
				if via := exitOf(t, e, r, moved.String()); via != "direct" {
					t.Fatalf("a flow to the site went %s", via)
				}
			})
		})
	}
}

// A browser asks for the record of the service (HTTPS) next to the addresses. Most domestic sites have none. One that does
// not fit a domestic site is left out, and only the addresses tell where a site is. Before, the node was asked then, but many
// sites have other servers abroad, and the keys in their record are of no use at home (dns_from_home.go).
func TestServiceRecordOfAKnownDomesticSite(t *testing.T) {
	hint := func(a netip.Addr) []byte {
		v := a.As4()
		return dcRecord(siteHTTPS, 60, append([]byte{0, 1, 0, 0, 4, 0, 4}, v[:]...))
	}
	alias := dcRecord(5, 60, []byte{3, 'c', 'd', 'n', 0xc0, 12})
	for _, c := range []struct {
		name    string
		records [][]byte
		fits    bool
	}{
		{"none", nil, true},
		{"an alias only", [][]byte{alias}, true},
		{"one without addresses", [][]byte{dnService(60)}, true},
		{"one with a domestic address", [][]byte{hint(siteAtHome)}, true},
		{"one with an address abroad", [][]byte{hint(siteAbroad)}, false},
		{"one with both", [][]byte{hint(siteAtHome), hint(siteAbroad)}, false},
	} {
		t.Run(c.name, func(t *testing.T) {
			inSiteEngine(t, func(t *testing.T, e *Engine, r *domesticResolvers) {
				r.respond = func(via string, q []byte) []byte {
					if via == "direct" {
						return dcReply(q, 0, false, c.records...)
					}
					return dcReply(q, 0, false, dnService(77))
				}
				want := []string{"direct:shop.example"}
				before := len(r.askedNow())
				reply, err := e.ExchangeDNS(t.Context(), domesticQuery("shop.example", siteHTTPS))
				if asked := r.askedNow()[before:]; err != nil || !slices.Equal(asked, want) {
					t.Fatalf("asked %v, %v, want %v", asked, err, want)
				}
				if delivered := reply[7] != 0; delivered != (c.fits && len(c.records) != 0) {
					t.Fatalf("got %x", reply)
				}
				r.respond = nil
				expired()
				if asked, _, err := siteLookup(t, e, r, "shop.example", siteA); err != nil || !slices.Equal(asked, want) {
					t.Fatalf("then asked %v, %v, want %v", asked, err, want)
				}
			})
		})
	}
}

func TestKnownDomesticSiteOverIPv6(t *testing.T) {
	inSiteEngine(t, func(t *testing.T, e *Engine, r *domesticResolvers) {
		home, abroad := netip.MustParseAddr("2400:3200::8"), netip.MustParseAddr("2001:db8::8")
		for _, c := range []struct {
			name string
			says []netip.Addr
			want []string
		}{
			{"none", nil, []string{"direct:shop.example"}},
			{"a domestic one", []netip.Addr{home}, []string{"direct:shop.example"}},
			{"one abroad", []netip.Addr{abroad}, []string{"direct:shop.example", "proxy:shop.example"}},
		} {
			r.respond = func(_ string, q []byte) []byte { return domesticReply(q, 0, c.says...) }
			expired()
			if asked, _, err := siteLookup(t, e, r, "shop.example", siteAAAA); err != nil || !slices.Equal(asked, c.want) {
				t.Fatalf("%s: asked %v, %v, want %v", c.name, asked, err, c.want)
			}
		}
	})
}

// A refusal is no answer about an address. The node is asked, and the site is unknown only if there is no such name. The
// record of the service is not asked for anywhere else, and there is none then.
func TestKnownDomesticSiteThatIsRefused(t *testing.T) {
	inSiteEngine(t, func(t *testing.T, e *Engine, r *domesticResolvers) {
		for _, kind := range []uint16{siteAAAA, siteHTTPS} {
			for _, code := range []byte{5, 3} {
				r.respond = func(via string, q []byte) []byte {
					if via == "direct" {
						return domesticReply(q, code)
					}
					return domesticReply(q, 0)
				}
				expired()
				want, stays := []string{"direct:shop.example", "proxy:shop.example"}, code != 3
				if kind == siteHTTPS {
					want, stays = want[:1], true
				}
				before := len(r.askedNow())
				reply, err := e.ExchangeDNS(t.Context(), domesticQuery("shop.example", kind))
				if asked := r.askedNow()[before:]; err != nil || reply[3]&0x0f != 0 || reply[7] != 0 || !slices.Equal(asked, want) {
					t.Fatalf("kind %d, code %d: asked %v and got %x, %v", kind, code, asked, reply, err)
				}
				if known := e.sites.Known("shop.example", time.Now()); known != stays {
					t.Fatalf("kind %d, code %d: known %v", kind, code, known)
				}
				e.sites.Add("shop.example", time.Now())
			}
		}
	})
}

// As soon as the domestic resolver says anything else, the site is asked for in full, and is unknown again.
func TestSiteThatIsNoLongerDomestic(t *testing.T) {
	for name, says := range map[string]func(q []byte) []byte{
		"it moved abroad":           func(q []byte) []byte { return domesticReply(q, 0, siteAbroad) },
		"one of its addresses did":  func(q []byte) []byte { return domesticReply(q, 0, siteAtHome, siteAbroad) },
		"a private address":         func(q []byte) []byte { return domesticReply(q, 0, netip.MustParseAddr("10.1.2.3")) },
		"no address":                func(q []byte) []byte { return domesticReply(q, 0) },
		"no such name":              func(q []byte) []byte { return domesticReply(q, 3) },
		"an alias of a chosen site": func(q []byte) []byte { return requeryCNAME(q, "chatgpt.com", siteAtHome) },
	} {
		t.Run(name, func(t *testing.T) {
			inSiteEngine(t, func(t *testing.T, e *Engine, r *domesticResolvers) {
				expired()
				r.respond = func(via string, q []byte) []byte {
					if via == "direct" {
						return says(q)
					}
					return domesticReply(q, 0, siteAbroad)
				}
				asked, got, err := siteLookup(t, e, r, "shop.example", siteA)
				if err != nil || !slices.Equal(got, []netip.Addr{siteAbroad}) || !slices.Equal(asked, []string{"direct:shop.example", "proxy:shop.example"}) {
					t.Fatalf("asked %v and got %v, %v", asked, got, err)
				}
				expired()
				if asked, _, err = siteLookup(t, e, r, "shop.example", siteA); err != nil || !slices.Equal(asked, []string{"proxy:shop.example"}) {
					t.Fatalf("then asked %v, %v", asked, err)
				}
			})
		})
	}
}

// The node still knows a domestic address for it: its answer is used as before, and the domestic resolver, which has just
// been asked, is not asked once more. Without an answer from there the site stays known.
func TestKnownDomesticSiteWithoutTheDomesticResolver(t *testing.T) {
	for name, c := range map[string]struct {
		fail  func(r *domesticResolvers)
		stays bool
	}{
		"unreachable":             {func(r *domesticResolvers) { r.directDown = true }, true},
		"silent":                  {func(r *domesticResolvers) { r.directHang = true }, true},
		"failing":                 {func(r *domesticResolvers) { delete(r.direct, "shop.example") }, true},
		"with an address abroad":  {func(r *domesticResolvers) { r.direct["shop.example"] = siteAbroad }, false},
		"silent, and works again": {func(r *domesticResolvers) { r.directHang = true }, true},
	} {
		t.Run(name, func(t *testing.T) {
			inSiteEngine(t, func(t *testing.T, e *Engine, r *domesticResolvers) {
				expired()
				r.set(func() { c.fail(r) })
				begin := time.Now()
				asked, got, err := siteLookup(t, e, r, "shop.example", siteA)
				took := time.Since(begin)
				if err != nil || !slices.Equal(got, []netip.Addr{siteFromNode}) || took > domesticRequeryTimeout {
					t.Fatalf("got %v, %v after %v", got, err, took)
				}
				if n := len(asked); n == 0 || asked[n-1] != "proxy:shop.example" {
					t.Fatalf("asked %v, want the node last", asked)
				}
				r.set(func() { r.directDown, r.directHang, r.direct["shop.example"] = false, false, siteAtHome })
				expired()
				want := []string{"direct:shop.example"}
				if !c.stays {
					want = []string{"proxy:shop.example", "direct:shop.example"}
				}
				if asked, _, err = siteLookup(t, e, r, "shop.example", siteA); err != nil || !slices.Equal(asked, want) {
					t.Fatalf("then asked %v, %v, want %v", asked, err, want)
				}
			})
		})
	}
}

// Whatever a list decides, and whatever is abroad, is never asked for anywhere else than before.
func TestOnlyUnlistedDomesticSitesBecomeKnown(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		e, r := domesticEngine(t, true)
		r.remote["chatgpt.com"], r.direct["chatgpt.com"] = siteFromNode, siteAtHome // a chosen service on a domestic address
		r.remote["news.example"], r.direct["news.example"] = siteAbroad, siteAtHome // abroad, whatever is said at home
		r.remote["split.example"], r.direct["split.example"] = siteFromNode, siteAbroad
		r.direct["www.bilibili.com"] = siteAtHome
		for round := range 3 {
			for name, want := range map[string][]string{
				"chatgpt.com":      {"proxy:chatgpt.com"},
				"news.example":     {"proxy:news.example"},
				"split.example":    {"proxy:split.example", "direct:split.example"},
				"www.bilibili.com": {"direct:www.bilibili.com"},
			} {
				if asked, _, err := siteLookup(t, e, r, name, siteA); err != nil || !slices.Equal(asked, want) {
					t.Fatalf("round %d: %s asked %v, %v, want %v", round, name, asked, err, want)
				}
			}
			expired()
		}
	})
}

// Other kinds of records say nothing about where a site is.
func TestOtherRecordsOfAKnownDomesticSite(t *testing.T) {
	inSiteEngine(t, func(t *testing.T, e *Engine, r *domesticResolvers) {
		r.respond = func(_ string, q []byte) []byte { return dcReply(q, 0, false) }
		if asked, _, err := siteLookup(t, e, r, "shop.example", 16); err != nil || !slices.Equal(asked, []string{"proxy:shop.example"}) {
			t.Fatalf("asked %v, %v", asked, err)
		}
	})
}

// The core that takes the place of another has the same rules and goes on with what that one knew; any other starts afresh.
func TestKnownDomesticSitesPassToTheNextEngine(t *testing.T) {
	synctest.Test(t, func(t *testing.T) {
		kept := new(Addresses)
		for i, c := range []struct {
			addresses *Addresses
			want      []string
		}{
			{kept, []string{"proxy:shop.example", "direct:shop.example"}},
			{kept, []string{"direct:shop.example"}},
			{nil, []string{"proxy:shop.example", "direct:shop.example"}},
			{new(Addresses), []string{"proxy:shop.example", "direct:shop.example"}},
		} {
			e, r := domesticEngineAfter(t, true, c.addresses)
			r.remote["shop.example"], r.direct["shop.example"] = siteFromNode, siteAtHome
			if asked, _, err := siteLookup(t, e, r, "shop.example", siteA); err != nil || !slices.Equal(asked, c.want) {
				t.Fatalf("engine %d asked %v, %v, want %v", i, asked, err, c.want)
			}
			_ = e.Close()
		}
	})
}
