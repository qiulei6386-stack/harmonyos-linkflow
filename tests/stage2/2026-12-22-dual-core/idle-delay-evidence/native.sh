#!/bin/bash
set -eu
umask 077
here="$(cd "$(dirname "$0")" && pwd -P)"
repo="$(cd "${1:?LinkFlow checkout}" && pwd -P)"
upstream="$(cd "${2:?sing-box checkout}" && pwd -P)"
ab="$(cd "${3:?offline-ab scripts}" && pwd -P)"
python3 -B "$ab/source_check.py" "$repo"
scratch="$(mktemp -d "$here/control.XXXXXXXX")"
cp "$ab"/{build.sh,lock_ab_test.go,offline.mod,offline.sum} "$scratch/"
cp "$here/control_test.go" "$scratch/fault_ab_test.go"
cd "$scratch"
bash build.sh "$repo" "$upstream" raw
for n in mini sing;do
 CORE_AB="$n" ./raw.test -test.v -test.run '^Test(NaiveCommands|EarlyCommandCost)$' -test.count 10 -test.timeout 60s > "$n.log" 2>&1 || { tail -15 "$n.log";exit 1; }
 grep '^COST' "$n.log" |head -4
 tail -1 "$n.log"
done
