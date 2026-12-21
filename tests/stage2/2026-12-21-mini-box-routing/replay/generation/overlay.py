from pathlib import Path
import json, sys
src, out = map(Path, sys.argv[1:])
# Go overlays only. Yield at two existing lock-free points to model a descheduled caller.
overlays = {str(src / 'zz_independent_dns_test.go'):str(out / 'independent_test.go')}
for name, marker, phase in [('dns.go', 's := e.Stats()', 'snapshot'), ('dns_batch.go', 'copy(reply, q[:2])', 'delivery')]:
    text = (src / name).read_text()
    if text.count(marker) != 1:
        raise RuntimeError(f'Adapt the {phase} pause anchor in {name}, got {text.count(marker)} occurrences')
    text = text.replace(marker, marker+'\n\tif pause, ok := ctx.Value("dns-independent-'+phase+'").(func()); ok { pause() }')
    (out / name).write_text(text)
    overlays[str(src / name)] = str(out / name)
(out / 'overlay.json').write_text(json.dumps({'Replace':overlays}))
path=out/'dns.go'
text=path.read_text()
markers=['if hit, _, ok := e.answers.lookup(', 'if hit, ok := e.answers.lookup(', 'if reply := e.answers.get(']
anchor=next((m for m in markers if text.count(m)==1),None)
assert anchor, 'review cache lookup pause anchor'
text=text.replace(anchor, 'if pause, ok := ctx.Value("dns-independent-cachewait").(func()); ok { pause() }\n\t'+anchor,1)
path.write_text(text)
