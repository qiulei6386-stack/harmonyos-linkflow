# Synthetic control. Delay dispatch of a single echo already read, not the endpoint.
from pathlib import Path
import json,sys
src=Path(sys.argv[1]).resolve()
out=Path(__file__).resolve().parent
s=src.read_text()
anchor='\t\t\tif expected := g.pending.Swap(nil);'
assert s.count(anchor)==1
s=s.replace(anchor,'''			if w.slot == 3 && w.phase.get() == "window" && g.id == 1 {
                w.event(g,"delayed-local-read",0)
                time.Sleep(5250 * time.Millisecond)
            }
'''+anchor)
(out/'paused.go').write_text(s)
# Leave the test wall clock long enough to observe a registered replacement.
second=src.with_name('core_radio_linux_test.go')
s=second.read_text()
assert s.count('22*time.Second')==1
(out/'window.go').write_text(s.replace('22*time.Second','29*time.Second'))
(out/'delay.json').write_text(json.dumps({'Replace':{str(src):str(out/'paused.go'),str(second):str(out/'window.go')}}))
