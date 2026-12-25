package engine

import (
	"encoding/json"
	"fmt"
	"slices"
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
	Rules   []map[string]any `json:"rules"`
	Final   string           `json:"final"`
}

type rawRouteBlock struct {
	AutoDetectInterface   *bool            `json:"auto_detect_interface"`
	Rules                 []map[string]any `json:"rules"`
	RuleSet               []map[string]any `json:"rule_set"`
	Final                 string           `json:"final"`
	DefaultDomainResolver any              `json:"default_domain_resolver"`
}

type ConfigValidationReport struct {
	Valid    bool     `json:"valid"`
	Errors   []string `json:"errors"`
	Warnings []string `json:"warnings"`
}

func extractRuleSetTags(raw any) []string {
	switch v := raw.(type) {
	case string:
		if strings.TrimSpace(v) != "" {
			return []string{strings.TrimSpace(v)}
		}
	case []any:
		out := make([]string, 0, len(v))
		for _, item := range v {
			if s, ok := item.(string); ok && strings.TrimSpace(s) != "" {
				out = append(out, strings.TrimSpace(s))
			}
		}
		return out
	}
	return nil
}

// failoverErrors tells what is wrong with an exit that has backups. Only nodes may stand in for a node: a request never goes
// out without one because the node has failed. And something has to be able to tell that a node works.
func failoverErrors(doc rawConfigDoc) (errs []string) {
	kinds := map[string]string{}
	for _, o := range doc.Outbounds {
		tag, _ := o["tag"].(string)
		kinds[tag], _ = o["type"].(string)
	}
	for _, o := range doc.Outbounds {
		if o["type"] != failoverType {
			continue
		}
		exit, _ := o["tag"].(string)
		nodes, _ := o["outbounds"].([]any)
		if len(nodes) < 2 || len(nodes) > maxFailoverNodes {
			errs = append(errs, fmt.Sprintf("failover '%s' has %d nodes, needs 2 to %d", exit, len(nodes), maxFailoverNodes))
		}
		seen := map[string]bool{}
		for _, node := range nodes {
			tag, _ := node.(string)
			switch kind := kinds[tag]; {
			case seen[tag]:
				errs = append(errs, fmt.Sprintf("failover '%s' names '%s' twice", exit, tag))
			case tag == "" || kind == "":
				errs = append(errs, fmt.Sprintf("failover '%s' references undeclared outbound '%s'", exit, tag))
			case slices.Contains([]string{"direct", "block", "dns", "selector", "urltest", failoverType}, kind):
				errs = append(errs, fmt.Sprintf("failover '%s' cannot use '%s' of type %s", exit, tag, kind))
			}
			seen[tag] = true
		}
		if doc.DNS == nil || !slices.ContainsFunc(doc.DNS.Servers, func(s map[string]any) bool {
			return s["detour"] == exit && (s["type"] == "tls" || s["type"] == "https")
		}) {
			errs = append(errs, fmt.Sprintf("failover '%s' needs a DNS server of type tls or https behind it", exit))
		}
	}
	return errs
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

	outboundTags := map[string]bool{}
	if len(doc.Outbounds) == 0 {
		report.Errors = append(report.Errors, "Config must declare at least one outbound")
	} else {
		for _, ob := range doc.Outbounds {
			if tag, ok := ob["tag"].(string); ok && tag != "" {
				outboundTags[tag] = true
			}
		}
	}

	report.Errors = append(report.Errors, failoverErrors(doc)...)

	dnsServerTags := map[string]bool{}
	if doc.DNS == nil || len(doc.DNS.Servers) == 0 {
		report.Errors = append(report.Errors, "Config must configure dns.servers to handle in-TUN DNS resolution cleanly")
	} else {
		for _, srv := range doc.DNS.Servers {
			if tag, ok := srv["tag"].(string); ok && tag != "" {
				dnsServerTags[tag] = true
			}
			if detour, _ := srv["detour"].(string); detour != "" && !outboundTags[detour] {
				report.Errors = append(report.Errors, fmt.Sprintf("dns.servers detour '%s' references undeclared outbound", detour))
			}
		}
		if doc.DNS.Final != "" && !dnsServerTags[doc.DNS.Final] {
			report.Errors = append(report.Errors, fmt.Sprintf("dns.final '%s' references undeclared DNS server", doc.DNS.Final))
		}
	}

	ruleSetTags := map[string]bool{}
	ipOnlyRuleSets := map[string]bool{}
	if doc.Route == nil {
		report.Errors = append(report.Errors, "Config must declare route block with DNS hijack rule")
	} else {
		if doc.Route.Final != "" && !outboundTags[doc.Route.Final] {
			report.Errors = append(report.Errors, fmt.Sprintf("route.final '%s' references undeclared outbound", doc.Route.Final))
		}
		for _, rs := range doc.Route.RuleSet {
			tag, _ := rs["tag"].(string)
			rsType, _ := rs["type"].(string)
			if strings.TrimSpace(tag) == "" {
				report.Errors = append(report.Errors, "route.rule_set entry missing tag")
				continue
			}
			ruleSetTags[tag] = true
			if rsType == "local" {
				path, _ := rs["path"].(string)
				if strings.TrimSpace(path) == "" {
					report.Errors = append(report.Errors, fmt.Sprintf("local rule_set '%s' missing file path", tag))
				}
			}
			if rsType == "remote" {
				report.Warnings = append(report.Warnings, fmt.Sprintf("remote rule_set '%s' triggers background downloads; prefer local offline rule-sets on mobile", tag))
			}
			if strings.Contains(tag, "-ip") {
				ipOnlyRuleSets[tag] = true
			}
		}

		hasHijackDNS := false
		for _, r := range doc.Route.Rules {
			if _, hasGeo := r["geosite"]; hasGeo {
				report.Errors = append(report.Errors, "deprecated 'geosite' field is removed in sing-box 1.14+; use rule_set")
			}
			if _, hasGeoIP := r["geoip"]; hasGeoIP {
				report.Errors = append(report.Errors, "deprecated 'geoip' field is removed in sing-box 1.14+; use rule_set")
			}
			action, _ := r["action"].(string)
			proto, _ := r["protocol"].(string)
			if action == "hijack-dns" || proto == "dns" {
				hasHijackDNS = true
			}
			for _, ref := range extractRuleSetTags(r["rule_set"]) {
				if !ruleSetTags[ref] {
					report.Errors = append(report.Errors, fmt.Sprintf("route.rules references undeclared rule_set '%s'", ref))
				}
			}
			if ob, _ := r["outbound"].(string); ob != "" && !outboundTags[ob] {
				report.Errors = append(report.Errors, fmt.Sprintf("route.rules references undeclared outbound '%s'", ob))
			}
		}
		if !hasHijackDNS {
			report.Errors = append(report.Errors, "route.rules must contain a 'hijack-dns' rule to avoid DNS loopbacks")
		}
		if doc.Route.AutoDetectInterface != nil && !*doc.Route.AutoDetectInterface {
			report.Warnings = append(report.Warnings, "auto_detect_interface=false disables sing-box per-socket AutoDetectInterfaceControl; outbound dials will skip OH_NetConn_BindSocket and offline dial abort protection")
		}
	}

	// Validate sing-box v1.14.9 split DNS rules (no legacy geosite/geoip, evaluate before match_response/respond,
	// no IP-only rule_set without match_response=true)
	if doc.DNS != nil {
		seenEvaluate := false
		for _, dr := range doc.DNS.Rules {
			if _, hasGeo := dr["geosite"]; hasGeo {
				report.Errors = append(report.Errors, "deprecated 'geosite' in dns.rules is removed in sing-box 1.14+")
			}
			action, _ := dr["action"].(string)
			srv, _ := dr["server"].(string)
			if srv != "" && !dnsServerTags[srv] {
				report.Errors = append(report.Errors, fmt.Sprintf("dns.rules references undeclared server '%s'", srv))
			}
			matchRespEnabled := false
			if mrBool, ok := dr["match_response"].(bool); ok && mrBool {
				matchRespEnabled = true
			} else if mrStr, ok := dr["match_response"].(string); ok && strings.TrimSpace(mrStr) != "" {
				matchRespEnabled = true
			}
			if matchRespEnabled && !seenEvaluate {
				report.Errors = append(report.Errors, "dns.rules match_response requires a preceding action='evaluate' rule in sing-box 1.14+")
			}
			if action == "respond" && !seenEvaluate {
				report.Errors = append(report.Errors, "dns.rules action='respond' requires a preceding action='evaluate' rule in sing-box 1.14+")
			}
			if action == "evaluate" {
				if srv == "" {
					report.Errors = append(report.Errors, "dns.rules action='evaluate' requires a target server")
				}
				seenEvaluate = true
			}
			for _, ref := range extractRuleSetTags(dr["rule_set"]) {
				if !ruleSetTags[ref] {
					report.Errors = append(report.Errors, fmt.Sprintf("dns.rules references undeclared rule_set '%s'", ref))
				}
				if ipOnlyRuleSets[ref] && !matchRespEnabled {
					report.Errors = append(report.Errors, fmt.Sprintf("dns.rules must not reference IP-only rule_set '%s' without match_response in sing-box 1.14+", ref))
				}
			}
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
