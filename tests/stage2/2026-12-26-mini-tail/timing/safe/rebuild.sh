# Build in a disposable directory. Inputs: clean source root and offline
# go.mod replacement with its .sum alongside (use absolute dependency paths
# except for ../mini-box). No source file in the input checkout is edited.
set -euo pipefail
umask 077
src=$(cd "$1";pwd)
mod=$(cd "$(dirname "$2")";pwd)/$(basename "$2")
files=$(cd "$(dirname "$0")";pwd)
out=$(mktemp -d ./trial-out.XXXXXXXX)
cd "$out"
root=$PWD
export GOTOOLCHAIN=local GOENV=off GOPROXY=off GOWORK=off GOSUMDB=off GOMAXPROCS=5
export GOCACHE="$root/cache" TMPDIR="$root/tmp" GOTMPDIR="$root/tmp"
eng=core/linkflow-singbox/pkg/engine
mkdir -p "variant/$eng" base trial cache tmp
cp -R "$src/core" base/
cp "$mod" trial.mod
cp "${mod%.mod}.sum" trial.sum
cp "$files"/{run.sh,s-guest.sh,verify.py,report.py} .
cp "base/$eng"/{backend_mini.go,core_duel_linux_test.go,memory_scenarios_linux_test.go} "variant/$eng/"
(cd variant; git apply --check "$files/overlay.patch"; git apply "$files/overlay.patch")
cp "variant/$eng/trial_budget.go" trial/budget.go
cp "$files/budget_test.go" trial/
(cd trial;go test -race -json -count=10 -timeout 90s budget.go budget_test.go >race.json;go vet budget.go budget_test.go)
python3 -B - <<'PY'
import json,pathlib
r=pathlib.Path.cwd()
eng=pathlib.Path('core/linkflow-singbox/pkg/engine')
files=sorted((r/'variant'/eng).glob('*.go'))
assert len(files)==4
(r/'overlay.json').write_text(json.dumps({'Replace':{str(r/'base'/eng/p.name):str(p) for p in files}}))
PY
tags=singbox,with_gvisor,with_quic,with_utls,with_embedded_certificate,linkflow_trial_budget
(
 cd base/core/linkflow-singbox
 CGO_ENABLED=0 GOOS=linux GOARCH=arm64 go test -c -trimpath -mod=readonly -modfile="$root/trial.mod" -overlay="$root/overlay.json" -tags "$tags" -o "$root/base/engine.test" ./pkg/engine
 cd "$root/base"
 shasum -a 256 engine.test "$eng/memory_scenarios_linux_test.go" "$eng/testdata/app_documents.json" >input.sha
)
echo "Built under $root"
