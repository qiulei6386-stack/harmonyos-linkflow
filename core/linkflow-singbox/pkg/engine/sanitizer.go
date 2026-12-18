package engine

import "regexp"

var (
	rePrivateKey = regexp.MustCompile(`(?is)-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----.*?-----END [A-Z0-9 ]*PRIVATE KEY-----`)
	reAuthHeader = regexp.MustCompile(`(?i)\b(Bearer|Basic)\s+[A-Za-z0-9\-._~+/]+=*`)
	reUserInfo   = regexp.MustCompile(`([a-zA-Z][a-zA-Z0-9+.-]*://)([^/@\s:]+):([^/@\s]+)@`)
	reQueryParam = regexp.MustCompile(`(?i)([?&](?:token|access_token|auth|secret|password|passwd|pwd|key|api_key|apikey|uuid|privateKey|psk|session|sig|signature)=)([^&\s"']+)`)
	reKVSecret   = regexp.MustCompile(`(?i)(["']?(?:password|passwd|pwd|secret|token|access_token|refresh_token|privateKey|private_key|apiKey|api_key|psk|credential|subscriptionUrl|subscription_url|uuid)["']?\s*[:=]\s*)(?:"[^"]*"|'[^']*'|[^\s,;}\]]+)`)
	reProxyURI   = regexp.MustCompile(`(?i)\b(vless|vmess|trojan|ss|ssr|hysteria2|hy2|tuic)://[^\s"'<>]+`)
)

func RedactText(input string) string {
	if input == "" {
		return ""
	}
	out := rePrivateKey.ReplaceAllString(input, "[REDACTED_PRIVATE_KEY]")
	out = reAuthHeader.ReplaceAllString(out, "$1 [REDACTED]")
	out = reUserInfo.ReplaceAllString(out, "${1}[REDACTED]:[REDACTED]@")
	out = reQueryParam.ReplaceAllString(out, "${1}[REDACTED]")
	out = reKVSecret.ReplaceAllString(out, `${1}"[REDACTED]"`)
	out = reProxyURI.ReplaceAllString(out, "${1}://[REDACTED]")
	return out
}
