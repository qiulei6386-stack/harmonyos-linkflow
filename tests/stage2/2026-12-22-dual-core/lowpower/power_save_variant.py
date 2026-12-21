"""Run once in a separate copy of the offline-ab replay directory before building vision."""
from pathlib import Path
p = Path("fault_ab_test.go")
s = p.read_text()
for a, b in [
  ("// No UI sync or traffic. Exercise the real Go fallback when ArkTS did not\n// perform the faster (8s) follow-up after entering screen_off_active.","// No UI or traffic. Use the power_save command emitted under low-power preference."),
  ("screen_off_active:nofree:base=40", "power_save:nofree:base=32"),
  ("MemLimitMB: 40", "MemLimitMB: 32"),
  ('t.Fatal("screen_off_active")','t.Fatal("power_save")'),
  ('if !armed || delay != 20*time.Second', 'if armed || delay != 20*time.Second'),
  ('"native timer missing"', '"unexpected native timer or duration"'),
  ('for i, offset := range', 'for _, offset := range'),
]:
    assert s.count(a) == 1
    s=s.replace(a,b)
a=s.index("if i == 0 &&")
b=s.index('fmt.Printf("TIMER_RESULT',a)
s=s[:a]+'''if on || current != PowerModePowerSave || diff != 0 {
  t.Fatal("unexpected new native timer or automatic downshift on power_save")
}
''' + s[b:]
p.write_text(s)
