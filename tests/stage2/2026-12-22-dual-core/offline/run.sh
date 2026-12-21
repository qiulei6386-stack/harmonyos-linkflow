#!/bin/bash
set -eu
umask 077
cd "$(dirname "$0")"
case "${1:-vision}" in
  vision) bin=ab.test; span=300; raw=0; count=1 ;;
  stationary|free) bin="$1.test"; span=300; raw=0; count=1 ;;
  timer|quick) bin=ab.test; span=0; raw=0; count=1 ;;
  raw|eof) bin=raw.test; span=0; raw=1; count=20 ;;
  *) exit 1 ;;
esac
pattern='^TestOfflineDualEngineLockAB$'
if [ "$1" = eof ];then pattern='^TestOfflinePeerEOF$';fi
if [ "$1" = timer ];then pattern='^TestOfflineQuietNativeTimer$';fi
pids=()
for k in sing mini; do
 CORE_AB="$k" AB_RAW="$raw" AB_SPAN="$span" ./"$bin" -test.v -test.count "$count" -test.run "$pattern" -test.timeout 375s > "$1-$k.log" 2>&1 &
 pids+=("$!")
done
status=0
for p in "${pids[@]}";do wait "$p" || status=1;done
for k in sing mini;do
 if grep -q '^FAIL' "$1-$k.log";then head -6 "$1-$k.log"|cut -c1-170;else tail -3 "$1-$k.log";fi
done
exit "$status"
