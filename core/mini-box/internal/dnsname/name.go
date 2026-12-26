// Package dnsname shares the ASCII hostname rules of the sniffer and the router.
package dnsname

import "strings"

// Normalize accepts ASCII host names (including IDNA A-labels), with an optional
// root dot. Validate before folding case so Unicode cannot become an ASCII alias.
func Normalize(s string) (string, bool) {
	s = strings.TrimSuffix(s, ".")
	if len(s) == 0 || len(s) > 253 {
		return "", false
	}
	// DNS and sniffed names are usually already lowercase. Validate the
	// labels and detect whether case folding is needed in one pass.
	start := 0
	numeric, upper := true, false
	for i := 0; i < len(s); i++ {
		c := s[i]
		switch {
		case c >= 'a' && c <= 'z':
			numeric = false
		case c == '.':
			if i == start || i-start > 63 || s[i-1] == '-' {
				return "", false
			}
			start = i + 1
		case c >= '0' && c <= '9':
		case c >= 'A' && c <= 'Z':
			numeric, upper = false, true
		case c == '-' && i != start:
			numeric = false
		default:
			return "", false
		}
	}
	if numeric || len(s) == start || len(s)-start > 63 || s[len(s)-1] == '-' {
		return "", false
	}
	if upper {
		return strings.ToLower(s), true
	}
	return s, true
}
