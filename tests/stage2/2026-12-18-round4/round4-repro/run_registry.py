"""Run from the tested repository root with Go, Python 3 and a local race toolchain."""
import json
import os
from pathlib import Path
import shutil
import subprocess
import sys
from tempfile import TemporaryDirectory

BASE = Path(__file__).resolve().parent
CORE = Path.cwd() / 'core/linkflow-singbox'
ENGINE = CORE / 'pkg/engine'
if not (ENGINE / 'connection_tracker.go').is_file():
    sys.exit('Run from the LinkFlow repository root.')
if sys.argv[1:] not in ([], ['--linked']):
    sys.exit('Usage: python3 run_registry.py [--linked]')

linked = len(sys.argv) > 1
source = 'linked_tracker_test.go' if linked else 'sequence_boundary_test.go'
replacements = {str(ENGINE / source): str(BASE / source)}
env = dict(os.environ, GOPROXY='off', GOENV='off', GOTOOLCHAIN='local', GOTELEMETRY='off')
with TemporaryDirectory(prefix='linkflow-r4-') as scratch:
    work = Path(scratch)
    overlay = work / 'overlay.json'
    args = ['go', 'test', '-race', '-v', '-timeout=45s', '-overlay=' + str(overlay)]
    if linked:
        # Only the linked-wrapper fixture. The original controller tests need the stub build.
        for name in ('controller_test.go', 'connection_lifecycle_test.go'):
            replacements[str(ENGINE / name)] = ''
        src = Path(os.environ.get('LINKFLOW_LOCAL_MOD_DIR', CORE / 'build/ohos_work'))
        for name in ('go.mod', 'go.sum'):
            if not (src / name).is_file():
                sys.exit('Missing local linked module files. Build the pinned core first.')
            shutil.copyfile(src / name, work / name)
        args.extend(['-modfile=' + str(work / 'go.mod'), '-count=3',
                     '-tags=singbox,with_gvisor,with_quic,with_utls,with_wireguard,with_embedded_certificate',
                     '-run=^TestSupplementWrapperClosure$'])
    else:
        args.extend(['-count=5', '-run=^TestSupplement(InflightRegisterAtCutoff|OverlappingSweeps)$'])
    overlay.write_text(json.dumps({'Replace': replacements}))
    result = subprocess.run(args + ['./pkg/engine'], cwd=CORE, env=env, check=False)
sys.exit(result.returncode)
