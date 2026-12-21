"""Generate a second test from the unchanged control. Same synthetic tunnel."""
from pathlib import Path
p=Path(__file__).parent
s=(p/'lock_ab_test.go').read_text()
pair=[
('a := c.UpdatePowerMode(mode + ":nofree:base=32")','a := c.UpdatePowerMode(mode + ":free:base=32")'),
('update("WIFI|wlan0|R1#D1", 1, true)\n\tpower("power_save")','''// Only the pre-lock sample time is virtual. Preserve the production 60s
    // downshift cooldown and model 172 seconds elapsed before screen-off.
    c.nowFn = func() time.Time { return time.Now().Add(-172*time.Second) }
    power("power_save")
    c.nowFn = nil'''),
('if kind == "idle" && (s.PowerMode', 'if kind == "idle" && (m.ForcedFreeOsCount!=2||m.NetworkSwitches!=0||s.PowerMode'),
('"forced_gc": m.NumForcedGC,','"forced_gc": m.NumForcedGC, "forced_free":m.ForcedFreeOsCount,')]
for a,b in pair:
 assert s.count(a)==1
 s=s.replace(a,b)
(p/'lock_free_test.go').write_text(s)
n=s.replace('a := c.UpdatePowerMode(mode + ":free:base=32")','a := c.UpdatePowerMode(mode + ":nofree:base=32")').replace('m.ForcedFreeOsCount!=2','m.ForcedFreeOsCount!=0')
assert n!=s and 'm.ForcedFreeOsCount!=0' in n
(p/'lock_stationary_test.go').write_text(n)
