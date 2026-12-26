from pathlib import Path
import sys
p=Path(sys.argv[1])
s=p.read_text()
def once(a, b):
    global s
    assert s.count(a)==1, a
    s=s.replace(a,b)
once('"protocol":"trojan","policy":"global_proxy"', '"protocol":"trojan","policy":"overseas_proxy","routing":{"policy":"overseas_proxy","fallback":"proxy","rules":[{"action":"proxy","domains":["www.example.com"]},{"action":"direct","domains":["direct.example"]}]}')
once('tell("ready")\n\tn.openDoor', '''tell("ready")
	t.Cleanup(func() { t.Logf("named-routes %s", tell("named-routes")) })
	n.openDoor''')
once('case "cpu": // that this process', '''case "named-routes":
			c.mu.Lock()
			m, ok := c.instance.(*miniInstance)
			c.mu.Unlock()
			if !ok || !m.named {
				t.Fatal("named stack was not used")
			}
			answer = fmt.Sprintf("%d %d %d %d", m.routeNamed.Load(), m.routeKept.Load(), m.routeUndetermined.Load(), m.routeRefused.Load())
		case "cpu": // that this process''')
p.write_text(s)
