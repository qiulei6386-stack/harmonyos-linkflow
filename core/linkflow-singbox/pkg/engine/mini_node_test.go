package engine

import (
	"fmt"
	"strings"
	"testing"
)

const testSS2022Key16 = "AAECAwQFBgcICQoLDA0ODw=="
const testSS2022Key32 = "AAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8="

func miniNodeDocument(fields string) string {
	return `{"linkflow_core":"mini-box","policy":"global_proxy","server_port":443,` + fields +
		`,"dns_ip":"192.0.2.2","local_dns_ip":"192.0.2.3","bypass_private":true,"inbounds":[{"type":"tun","mtu":1400,"address":["10.88.0.2/24"]}]}`
}

func TestMiniParsesNamedServersShadowsocksAndVMess(t *testing.T) {
	uuid := testVLESSUUID
	for name, tc := range map[string]struct{ fields, server string }{
		"trojan by name":   {`"protocol":"trojan","server":"Edge.Example.test","server_name":"tls.example.test","password":"fixture"`, "edge.example.test:443"},
		"shadowsocks":      {`"protocol":"shadowsocks","server":"203.0.113.7","method":"aes-256-gcm","password":"fixture"`, "203.0.113.7:443"},
		"shadowsocks name": {`"protocol":"shadowsocks","server":"ss.example.test","method":"chacha20-ietf-poly1305","password":"p:w"`, "ss.example.test:443"},
		"ss 2022":          {`"protocol":"shadowsocks","server":"ss.example.test","method":"2022-blake3-aes-128-gcm","password":"` + testSS2022Key16 + ":" + testSS2022Key16 + `"`, "ss.example.test:443"},
		"ss 2022 chacha":   {`"protocol":"shadowsocks","server":"ss.example.test","method":"2022-blake3-chacha20-poly1305","password":"` + testSS2022Key32 + `"`, "ss.example.test:443"},
		"vmess":            {`"protocol":"vmess","server":"203.0.113.7","uuid":"` + uuid + `","security":"auto"`, "203.0.113.7:443"},
		"vmess tls": {`"protocol":"vmess","server":"vm.example.test","uuid":"` + uuid + `","security":"none","tls":true,"server_name":"tls.example.test"`,
			"vm.example.test:443"},
		"trojan plus browser": {`"protocol":"trojan","server":"203.0.113.7","server_name":"tls.example.test","password":"fixture","utls_fingerprint":"chrome","alpn":"h2,http/1.1"`, "203.0.113.7:443"},
		"trojan plus websocket": {`"protocol":"trojan","server":"ws.example.test","server_name":"tls.example.test","password":"fixture","ws_path":"/a%20b?x=1","ws_host":"front.example.test:8443","ws_early_data":2048,"ws_early_data_header":"Sec-WebSocket-Protocol"`,
			"ws.example.test:443"},
		"vmess websocket": {`"protocol":"vmess","server":"203.0.113.7","uuid":"` + uuid + `","security":"auto","ws_path":"/"`, "203.0.113.7:443"},
		"vmess websocket browser": {`"protocol":"vmess","server":"203.0.113.7","uuid":"` + uuid + `","security":"none","tls":true,"server_name":"tls.example.test","utls_fingerprint":"firefox","ws_path":"/ws"`,
			"203.0.113.7:443"},
		"vless tls":                 {`"protocol":"vless","server":"vl.example.test","server_name":"tls.example.test","uuid":"` + uuid + `","flow":"","tls":true`, "vl.example.test:443"},
		"vless tls browser":         {`"protocol":"vless","server":"203.0.113.7","server_name":"tls.example.test","uuid":"` + uuid + `","tls":true,"utls_fingerprint":"chrome","alpn":"h2,http/1.1"`, "203.0.113.7:443"},
		"vless tls vision":          {`"protocol":"vless","server":"203.0.113.7","server_name":"tls.example.test","uuid":"` + uuid + `","tls":true,"flow":"xtls-rprx-vision"`, "203.0.113.7:443"},
		"vless websocket":           {`"protocol":"vless","server":"203.0.113.7","server_name":"tls.example.test","uuid":"` + uuid + `","tls":true,"ws_path":"/ws","ws_early_data":2048,"ws_early_data_header":"Sec-WebSocket-Protocol"`, "203.0.113.7:443"},
		"vless grpc":                {`"protocol":"vless","server":"203.0.113.7","server_name":"tls.example.test","uuid":"` + uuid + `","tls":true,"grpc":true,"grpc_service_name":"a.B_c-1"`, "203.0.113.7:443"},
		"vless grpc without a name": {`"protocol":"vless","server":"203.0.113.7","server_name":"tls.example.test","uuid":"` + uuid + `","tls":true,"grpc":true`, "203.0.113.7:443"},
		"vless grpc in REALITY":     {`"protocol":"vless","server":"203.0.113.7","server_name":"tls.example.test","uuid":"` + uuid + `","reality_public_key":"` + testVLESSKey() + `","utls_fingerprint":"chrome","grpc":true,"grpc_service_name":"svc"`, "203.0.113.7:443"},
	} {
		spec, ok := parseMini(miniNodeDocument(tc.fields))
		if !ok {
			t.Errorf("%s: refused", name)
			continue
		}
		// A plain Trojan node keeps mini-box's own client.
		if (spec.Trojan != miniTrojanOptions{}) != strings.HasPrefix(name, "trojan plus") {
			t.Errorf("%s: %+v", name, spec.Trojan.WS)
		}
		if got := (miniServer{Host: spec.Host, Endpoint: spec.Endpoint}).String(); got != tc.server {
			t.Errorf("%s: server %q", name, got)
		}
	}
	// Another exit takes the same nodes, under its tag.
	exit := `{"tag":"proxy-x1","protocol":"shadowsocks","server":"x1.example.test","server_port":8388,"method":"aes-128-gcm","password":"synthetic-x1"}`
	spec, ok := parseMini(exitsDocument("overseas_proxy", exitsPlan, "["+exit+"]"))
	if !ok || len(spec.Exits) != 1 || spec.Exits[0].Shadowsocks.Server.String() != "x1.example.test:8388" || !spec.Exits[0].Shadowsocks.valid() {
		t.Fatalf("exit refused: %v %+v", ok, spec.Exits)
	}
}

func TestMiniRefusesWhatItCannotRunSafely(t *testing.T) {
	uuid := testVLESSUUID
	ss := func(method, password string) string {
		return fmt.Sprintf(`"protocol":"shadowsocks","server":"203.0.113.7","method":%q,"password":%q`, method, password)
	}
	vm := func(rest string) string {
		return `"protocol":"vmess","server":"203.0.113.7","uuid":"` + uuid + `",` + rest
	}
	hy := func(rest string) string {
		return `"protocol":"hysteria2","server":"203.0.113.7","server_name":"t.example.test","password":"fixture",` + rest
	}
	an := func(rest string) string {
		return `"protocol":"anytls","server":"203.0.113.7","server_name":"t.example.test","password":"fixture",` + rest
	}
	tu := func(rest string) string {
		return `"protocol":"tuic","server":"203.0.113.7","server_name":"t.example.test","uuid":"` + uuid +
			`","congestion_control":"bbr","udp_relay_mode":"native",` + rest
	}
	tr := func(rest string) string {
		return `"protocol":"trojan","server":"203.0.113.7","server_name":"t.example.test","password":"fixture",` + rest
	}
	vl := func(rest string) string {
		return `"protocol":"vless","server":"203.0.113.7","server_name":"t.example.test","uuid":"` + uuid + `",` + rest
	}
	reality := `"reality_public_key":"` + testVLESSKey() + `","reality_short_id":"01","utls_fingerprint":"chrome"`
	// Only Trojan, VMess and VLESS over plain TLS run inside a WebSocket.
	for _, fields := range []string{ss("aes-256-gcm", "fixture"), hy(`"up_mbps":1`), an(`"alpn":"h2"`), tu(`"alpn":"h3"`),
		`"protocol":"vless","server":"203.0.113.7","server_name":"t.example.test","uuid":"` + uuid +
			`","reality_public_key":"AQIDBAUGBwgJCgsMDQ4PEBESExQVFhcYGRobHB0eHyA","reality_short_id":"01","utls_fingerprint":"chrome"`} {
		if _, ok := parseMini(miniNodeDocument(fields)); !ok {
			t.Errorf("invalid fixture: %s", fields)
		}
		if _, ok := parseMini(miniNodeDocument(fields + `,"ws_path":"/"`)); ok {
			t.Errorf("accepted inside a WebSocket: %s", fields)
		}
	}
	for name, fields := range map[string]string{
		"trojan unknown browser":      tr(`"utls_fingerprint":"golang"`),
		"trojan with an empty ALPN":   tr(`"alpn":"h2,"`),
		"trojan browser to address":   strings.Replace(tr(`"utls_fingerprint":"chrome"`), "t.example.test", "203.0.113.7", 1),
		"trojan with a transport":     tr(`"transport":"grpc"`),
		"trojan without checks":       tr(`"utls_fingerprint":"chrome","insecure":true`),
		"websocket and an ALPN list":  tr(`"ws_path":"/","alpn":"http/1.1"`),
		"websocket path, no slash":    tr(`"ws_path":"ws"`),
		"websocket path, a space":     tr(`"ws_path":"/a b"`),
		"websocket path, bad escape":  tr(`"ws_path":"/%zz"`),
		"websocket path, cut escape":  tr(`"ws_path":"/%2"`),
		"websocket path, too long":    tr(`"ws_path":"/` + strings.Repeat("a", 1024) + `"`),
		"websocket host with a path":  tr(`"ws_path":"/","ws_host":"front.example.test/x"`),
		"websocket host, two lines":   tr(`"ws_path":"/","ws_host":"front.example.test\r\nX: y"`),
		"websocket host, no path":     tr(`"ws_host":"front.example.test"`),
		"websocket early, no header":  tr(`"ws_path":"/","ws_early_data":64`),
		"websocket header, no early":  tr(`"ws_path":"/","ws_early_data_header":"X-Early"`),
		"websocket early, negative":   tr(`"ws_path":"/","ws_early_data":-1,"ws_early_data_header":"X-Early"`),
		"websocket early, too much":   tr(`"ws_path":"/","ws_early_data":65536,"ws_early_data_header":"X-Early"`),
		"websocket early, bad header": tr(`"ws_path":"/","ws_early_data":64,"ws_early_data_header":"X Early"`),
		"vmess ALPN without TLS":      vm(`"security":"auto","alpn":"h2"`),
		"vmess none in a websocket":   vm(`"security":"none","ws_path":"/"`),
		"vless in the clear":          vl(`"flow":""`),
		"vless in a clear websocket":  vl(`"ws_path":"/"`),
		"vless in clear grpc":         vl(`"grpc":true`),
		"vless that lost its key":     vl(`"reality_short_id":"01","utls_fingerprint":"chrome"`),
		"vless tls that lost its key": vl(`"tls":true,"reality_short_id":"01","utls_fingerprint":"chrome"`),
		"vless tls and REALITY":       vl(`"tls":true,` + reality),
		"vless REALITY and ALPN":      vl(reality + `,"alpn":"h2"`),
		"vless vision in a websocket": vl(`"tls":true,"flow":"xtls-rprx-vision","ws_path":"/"`),
		"vless vision in grpc":        vl(`"tls":true,"flow":"xtls-rprx-vision","grpc":true`),
		"vless REALITY vision grpc":   vl(reality + `,"flow":"xtls-rprx-vision","grpc":true`),
		"vless websocket and grpc":    vl(`"tls":true,"ws_path":"/","grpc":true`),
		"vless grpc and an ALPN list": vl(`"tls":true,"alpn":"h2","grpc":true`),
		"vless grpc name, no grpc":    vl(`"tls":true,"grpc_service_name":"svc"`),
		"vless grpc name, a slash":    vl(`"tls":true,"grpc":true,"grpc_service_name":"a/b"`),
		"vless grpc name, an escape":  vl(`"tls":true,"grpc":true,"grpc_service_name":"a%2Fb"`),
		"vless grpc name, a space":    vl(`"tls":true,"grpc":true,"grpc_service_name":"a b"`),
		"vless grpc name, two lines":  vl(`"tls":true,"grpc":true,"grpc_service_name":"a\r\nb"`),
		"vless grpc name, too long":   vl(`"tls":true,"grpc":true,"grpc_service_name":"` + strings.Repeat("a", 256) + `"`),
		"vless unknown browser":       vl(`"tls":true,"utls_fingerprint":"golang"`),
		"vless another flow":          vl(`"tls":true,"flow":"xtls-rprx-direct"`),
		"vless tls to an address":     strings.Replace(vl(`"tls":true`), "t.example.test", "203.0.113.7", 1),
		"vless tls without a name":    strings.Replace(vl(`"tls":true`), `"server_name":"t.example.test",`, "", 1),
		"vless tls without checks":    vl(`"tls":true,"insecure":true`),
		"vless tls with a password":   vl(`"tls":true,"password":"fixture"`),
		"trojan in grpc":              tr(`"grpc":true,"grpc_service_name":"svc"`),
		"vmess in grpc":               vm(`"security":"auto","tls":true,"server_name":"tls.example.test","grpc":true`),
		"anytls in grpc":              an(`"grpc":true`),
		"stream cipher":               ss("aes-256-cfb", "fixture"),
		"rc4":                         ss("rc4-md5", "fixture"),
		"no cipher":                   ss("none", "fixture"),
		"cipher in upper case":        ss("AES-256-GCM", "fixture"),
		"no password":                 ss("aes-256-gcm", ""),
		"padded password":             ss("aes-256-gcm", " fixture"),
		"2022 with a password":        ss("2022-blake3-aes-256-gcm", "fixture"),
		"2022 with a short key":       ss("2022-blake3-aes-256-gcm", testSS2022Key16),
		"2022 chacha with a relay":    ss("2022-blake3-chacha20-poly1305", testSS2022Key32+":"+testSS2022Key32),
		"2022 with an empty key":      ss("2022-blake3-aes-128-gcm", testSS2022Key16+":"),
		"shadowsocks plugin":          ss("aes-256-gcm", "fixture") + `,"plugin":"obfs-local"`,
		"shadowsocks with TLS":        ss("aes-256-gcm", "fixture") + `,"tls":true`,
		"shadowsocks with a TLS name": ss("aes-256-gcm", "fixture") + `,"server_name":"tls.example.test"`,
		"shadowsocks with a UUID":     ss("aes-256-gcm", "fixture") + `,"uuid":"` + uuid + `"`,
		"vmess legacy cipher":         vm(`"security":"aes-128-cfb"`),
		"vmess in the clear":          vm(`"security":"none"`),
		"vmess zero without TLS":      vm(`"security":"zero"`),
		"vmess without a cipher":      vm(`"security":""`),
		"vmess legacy header":         vm(`"security":"auto","alter_id":64`),
		"vmess TLS without a name":    vm(`"security":"auto","tls":true`),
		"vmess name without TLS":      vm(`"security":"auto","server_name":"tls.example.test"`),
		"vmess TLS to an address":     vm(`"security":"auto","tls":true,"server_name":"203.0.113.7"`),
		"vmess with a transport":      vm(`"security":"auto","transport":"ws"`),
		"vmess with a password":       vm(`"security":"auto","password":"fixture"`),
		"vmess with a fingerprint":    vm(`"security":"auto","utls_fingerprint":"chrome"`),
		"vmess with a nil UUID":       strings.Replace(vm(`"security":"auto"`), uuid, "00000000-0000-0000-0000-000000000000", 1),
		"trojan with a cipher":        `"protocol":"trojan","server":"203.0.113.7","server_name":"t.example.test","password":"fixture","method":"aes-256-gcm"`,
		"trojan with TLS off or on":   `"protocol":"trojan","server":"203.0.113.7","server_name":"t.example.test","password":"fixture","tls":true`,
		"trojan without a name":       `"protocol":"trojan","server":"203.0.113.7","password":"fixture"`,
		"unknown protocol":            `"protocol":"wireguard","server":"203.0.113.7","server_name":"t.example.test","password":"fixture"`,
		"anytls without a name":       `"protocol":"anytls","server":"203.0.113.7","password":"fixture"`,
		"anytls padded password":      `"protocol":"anytls","server":"203.0.113.7","server_name":"t.example.test","password":" fixture"`,
		"anytls without checks":       an(`"insecure":true`),
		"anytls unknown browser":      an(`"utls_fingerprint":"golang"`),
		"anytls browser upper case":   an(`"utls_fingerprint":"Chrome"`),
		"anytls with an empty ALPN":   an(`"alpn":"h2,"`),
		"anytls with a UUID":          an(`"uuid":"` + uuid + `"`),
		"anytls with REALITY":         an(`"reality_short_id":"01"`),
		"hysteria2 without a name":    `"protocol":"hysteria2","server":"203.0.113.7","password":"fixture"`,
		"hysteria2 without checks":    hy(`"insecure":true`),
		"hysteria2 port hopping":      hy(`"server_ports":"2000-3000"`),
		"hysteria2 with a UUID":       hy(`"uuid":"` + uuid + `"`),
		"hysteria2 with a relay mode": hy(`"udp_relay_mode":"native"`),
		"hysteria2 negative speed":    hy(`"up_mbps":-1`),
		"tuic with 0-RTT":             tu(`"alpn":"h3","zero_rtt_handshake":true`),
		"tuic without an ALPN":        tu(`"password":"fixture"`),
		"tuic with an empty ALPN":     tu(`"alpn":"h3,"`),
		"tuic with obfuscation":       tu(`"alpn":"h3","obfs_password":"fixture"`),
		"no protocol":                 `"server":"203.0.113.7","server_name":"t.example.test","password":"fixture"`,
	} {
		if _, ok := parseMini(miniNodeDocument(fields)); ok {
			t.Errorf("%s: accepted", name)
		}
	}
	for _, server := range []string{"", "localhost", "node", "1.2.3", "node.123", "-a.test", "a..test", "a_b.test", "node.example.test.", "[::1]", "127.0.0.1",
		"0.0.0.0", "http://node.example.test", strings.Repeat("a", 64) + ".test"} {
		if _, ok := parseMiniServer(server, 443); ok {
			t.Errorf("server %q accepted", server)
		}
	}
	if _, ok := parseMiniServer("node.example.test", 0); ok {
		t.Error("port 0 accepted")
	}
}
