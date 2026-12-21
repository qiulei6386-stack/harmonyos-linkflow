//go:build singbox

package engine

import "linkflow.local/mini-box/policy"

// policyRules is the checked plan as mini-box policy rules, in order. The fallback is policy.Action(r.Fallback).
func (r miniRouting) policyRules() []policy.Rule {
	rules := make([]policy.Rule, 0, len(r.Rules))
	for _, route := range r.Rules {
		rules = append(rules, policy.Rule{Action: policy.Action(route.Action), Outbound: route.Outbound, Domains: route.Domains,
			Suffixes: route.Suffixes, CIDRs: route.CIDRs})
	}
	return rules
}
