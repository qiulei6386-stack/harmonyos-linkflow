#!/bin/bash
set -eu
umask 077
A="$(cd "$(dirname "$0")" && pwd -P)"
B="$(cd "$1" && pwd -P)"
upstream="$(cd "$2" && pwd -P)"
tag="${3:-vision}"
cd "$B/core/linkflow-singbox"
export GOSUMDB=off GOPROXY=off GOTELEMETRY=off GOWORK=off GOTOOLCHAIN=local GOFLAGS=-mod=readonly
test "$(git -C "$upstream" rev-parse HEAD)" = 45705f2fd5aaece9b64ee55802b5ec04e658c6a0
mkdir -p "$A/local"
python3 -B - "$A" "$upstream" "$tag" <<'PY'
import sys, json, pathlib
a=pathlib.Path(sys.argv[1])
ref=pathlib.Path(sys.argv[2])
local=a/'local'
mod=(a/'offline.mod').read_text().rstrip()+"\n\nreplace github.com/sagernet/sing-box => "+json.dumps(str(ref))+"\n"
(local/'offline.mod').write_text(mod)
(local/'offline.sum').write_bytes((a/'offline.sum').read_bytes())
overlay={'stationary':'lock_stationary_test.go','free':'lock_free_test.go'}.get(sys.argv[3],'lock_ab_test.go')
(local/'overlay.json').write_text(json.dumps({"Replace":{str(pathlib.Path.cwd()/"pkg/engine/offline_ab_test.go"): str(a/overlay),str(pathlib.Path.cwd()/'pkg/engine/offline_eof_test.go'):str(a/'fault_ab_test.go')}}))
PY
opts=()
case "$tag" in
  vision) bin=ab.test ;;
  stationary|free) bin="$tag.test" ;;
  raw) bin=raw.test; opts=(-race) ;;
  *) exit 1 ;;
esac
go test -c -o "$A/$bin" -overlay="$A/local/overlay.json" -buildvcs=false "${opts[@]+"${opts[@]}"}" -modfile="$A/local/offline.mod" -tags 'singbox,with_gvisor,with_embedded_certificate,with_utls' ./pkg/engine
