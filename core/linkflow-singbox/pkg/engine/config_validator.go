package engine

import (
	"encoding/json"
	"fmt"
	"strings"
)

type rawConfigDoc struct {
	DNS          *rawDNSBlock     `json:"dns"`
	Inbounds     []map[string]any `json:"inbounds"`
	Outbounds    []map[string]any `json:"outbounds"`
	Route        *rawRouteBlock   `json:"route"`
	Experimental map[string]any   `json:"experimental"`
}

type rawDNSBlock struct {
	Servers []map[string]any `json:"servers"`
}

type rawRouteBlock struct {
	AutoDetectInterface   *bool            `json:"auto_detect_interface"`
	Rules                 []map[string]any `json:"rules"`
	DefaultDomainResolver any              `json:"default_domain_resolver"`
}

type ConfigValidationReport struct {
	Valid    bool     `json:"valid"`
	Errors   []string `json:"errors"`
	Warnings []string `json:"warnings"`
}

func ValidateSingBoxConfig(configJSON string) ConfigValidationReport {
	trimmed := strings.TrimSpace(configJSON)
	report := ConfigValidationReport{
		Valid:    false,
		Errors:   []string{},
		Warnings: []string{},
	}
	if trimmed == "" {
		report.Errors = append(report.Errors, "Config JSON is empty")
		return report
	}

	var doc rawConfigDoc
	if err := json.Unmarshal([]byte(trimmed), &doc); err != nil {
		report.Errors = append(report.Errors, fmt.Sprintf("Invalid JSON syntax: %s", RedactText(err.Error())))
		return report
	}

	tunCount := 0
	for _, inb := range doc.Inbounds {
		typ, _ := inb["type"].(string)
		if typ == "tun" {
			tunCount++
			if autoRoute, ok := inb["auto_route"].(bool); ok && autoRoute {
				report.Errors = append(report.Errors, "TUN inbound must keep auto_route=false on HarmonyOS (OS VpnConnection manages routes)")
			}
			if mtuFloat, ok := inb["mtu"].(float64); ok {
				mtu := int(mtuFloat)
				if mtu < 576 || mtu > 1500 {
					report.Errors = append(report.Errors, fmt.Sprintf("TUN mtu=%d out of safe HarmonyOS range [576, 1500]", mtu))
				}
			}
		}
	}
	if tunCount == 0 {
		report.Errors = append(report.Errors, "Config must declare at least one 'tun' inbound")
	}

	if len(doc.Outbounds) == 0 {
		report.Errors = append(report.Errors, "Config must declare at least one outbound")
	}

	if doc.DNS == nil || len(doc.DNS.Servers) == 0 {
		report.Errors = append(report.Errors, "Config must configure dns.servers to handle in-TUN DNS resolution cleanly")
	}

	if doc.Route == nil {
		report.Errors = append(report.Errors, "Config must declare route block with DNS hijack rule")
	} else {
		hasHijackDNS := false
		for _, r := range doc.Route.Rules {
			action, _ := r["action"].(string)
			proto, _ := r["protocol"].(string)
			if action == "hijack-dns" || proto == "dns" {
				hasHijackDNS = true
			}
		}
		if !hasHijackDNS {
			report.Errors = append(report.Errors, "route.rules must contain a 'hijack-dns' rule to avoid DNS loopbacks")
		}
		if doc.Route.AutoDetectInterface != nil && !*doc.Route.AutoDetectInterface {
			report.Warnings = append(report.Warnings, "auto_detect_interface=false disables sing-box per-socket AutoDetectInterfaceControl; outbound dials will skip OH_NetConn_BindSocket and offline dial abort protection")
		}
	}

	// Disallow binding experimental clash API publicly on 0.0.0.0 on mobile device
	if doc.Experimental != nil {
		if clash, ok := doc.Experimental["clash_api"].(map[string]any); ok {
			if listen, _ := clash["external_controller"].(string); strings.HasPrefix(listen, "0.0.0.0:") {
				report.Errors = append(report.Errors, "experimental.clash_api.external_controller must not bind 0.0.0.0 on mobile")
			}
		}
	}

	report.Valid = len(report.Errors) == 0
	return report
}
