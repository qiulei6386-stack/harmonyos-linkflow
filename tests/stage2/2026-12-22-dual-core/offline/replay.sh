#!/bin/bash
# Local dependencies must already be cached. No phone, source-tree writes or remote operations.
set -eu
umask 077
here="$(cd "$(dirname "$0")" && pwd -P)"
repo="$(cd "${1:?LinkFlow checkout required}" && pwd -P)"
upstream="$(cd "${2:?sing-box checkout required}" && pwd -P)"
cd "$here"
python3 -B source_check.py "$repo"
test "$(git -C "$upstream" rev-parse HEAD)" = 45705f2fd5aaece9b64ee55802b5ec04e658c6a0
test -z "$(git -C "$upstream" --no-optional-locks status --porcelain)"
scratch="$(mktemp -d "$here/replay.XXXXXXXX")"
cp build.sh run.sh free_variant.py offline.mod offline.sum lock_ab_test.go fault_ab_test.go power_replay.mjs summarize.py "$scratch/"
cd "$scratch"
printf 'Local output in %s\n' "$scratch"
export GOTOOLCHAIN=local GOTELEMETRY=off GOPROXY=off GOSUMDB=off GOFLAGS=-mod=readonly GOWORK=off
python3 -B free_variant.py
gofmt -w lock_free_test.go lock_stationary_test.go
for variant in vision free stationary raw; do
  bash build.sh "$repo" "$upstream" "$variant"
done
node --no-warnings power_replay.mjs "$repo" >replay.log 2>&1
pids=()
for variant in vision stationary free raw eof timer; do
  bash run.sh "$variant" > "$variant.out" 2>&1 &
  pids+=("$!")
done
status=0
for pid in "${pids[@]}"; do
  wait "$pid" || status=1
done
if [ "$status" -ne 0 ]; then
  echo 'At least one replay failed. Inspect local logs in the output directory.' >&2
  exit 1
fi
python3 -B summarize.py --collect
