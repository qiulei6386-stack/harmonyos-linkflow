package engine

import (
	"encoding/json"
	"strings"
	"testing"
)

// Routing decision counts travel from RuntimeTrafficStats into the metrics JSON the app reads, and only
// for an engine that reports them: every other engine's JSON stays exactly as it was.
func TestMetricsCarryRoutingDecisionsOnlyWhenReported(t *testing.T) {
	b := &fakeBackend{linked: true}
	c := NewController(b)
	c.mu.Lock()
	c.instance, c.running = &fakeInstance{owner: b}, true
	c.mu.Unlock()

	raw, err := json.Marshal(c.Metrics())
	if err != nil {
		t.Fatal(err)
	}
	if strings.Contains(string(raw), "routingDecisions") {
		t.Fatalf("an engine without routing decisions gained the field: %s", raw)
	}

	want := RoutingDecisionCounts{Named: 4, DNSKept: 2, Undetermined: 1, RefusedQUIC: 3}
	b.mu.Lock()
	reported := want
	b.stats.Routing = &reported
	b.mu.Unlock()
	m := c.Metrics()
	if m.RoutingDecisions == nil || *m.RoutingDecisions != want {
		t.Fatalf("metrics %+v", m.RoutingDecisions)
	}
	raw, err = json.Marshal(m)
	if err != nil {
		t.Fatal(err)
	}
	if !strings.Contains(string(raw), `"routingDecisions":{"named":4,"dnsKept":2,"undetermined":1,"refusedQuic":3}`) {
		t.Fatalf("metrics JSON %s", raw)
	}

	// Without a running instance nothing is reported.
	c.mu.Lock()
	c.instance, c.running = nil, false
	c.mu.Unlock()
	if m := c.Metrics(); m.RoutingDecisions != nil {
		t.Fatalf("stopped engine reported %+v", m.RoutingDecisions)
	}
}
