#!/bin/bash
# Go 1.25+ is required for virtual clocks. Use a scratch copy, never the checkout itself.
set -eu
umask 077
here="$(cd "$(dirname "$0")" && pwd -P)"
repo="$(cd "${1:?path to a trusted checkout required}" && pwd -P)"
d="$(mktemp -d "${TMPDIR:-/tmp}/mini-replay.XXXXXXXX")"
printf 'Replay output %s\n' "$d"
cp -R "$repo/core/mini-box" "$d/core"
cp "$here"/*_offline_test.go "$d/core/"
cd "$d/core"
export GOTOOLCHAIN=local GOWORK=off GOPROXY=off GOFLAGS=-mod=readonly GOTELEMETRY=off
go test -race -count=10 -run '^TestOffline(Shared|ExitLifetimePublic|ResetUnbatchedDNS)' -v . > "$d/replay.log" 2>&1 || {
  grep -E '^[[:space:]]*--- FAIL' "$d/replay.log" | sort | uniq -c
  exit 1
}
grep -c '^--- PASS:' "$d/replay.log"
cp "$here"/lease_sim_test.go "$here"/soft_reset_stress_test.go .
go test -race -count=1 -run '^TestLeaseProgramConsistency$' -v .
go test -race -count=20 -run '^TestHostSoftDNSStress$' -v . > "$d/stress.log" 2>&1 || {
  tail -20 "$d/stress.log"
  exit 1
}
grep -c '^[[:space:]]*--- PASS: TestHostSoftDNSStress/' "$d/stress.log"
