#!/bin/bash
set -euo pipefail
umask 077
export LINKFLOW_COUNT_TLS=1
root=$PWD;side=$1;rounds=$2;tickets=$3;what=$4
mkdir out
unset LINKFLOW_DUEL_PROFILE LINKFLOW_DUEL_ONLY LINKFLOW_RIVALS LINKFLOW_RADIO_NODE
sides=(before after)
for v in before after;do
  if [[ "$side" == "$v" || "$side" == both ]];then (cd "$v";sha256sum -c diag.sha >&2;mkdir tmp);fi
done
for flag in off on;do
  if [[ "$tickets" != both && "$tickets" != "$flag" ]];then continue;fi
  unset LINKFLOW_NODE_TICKETS
  if [[ "$flag" = on ]];then export LINKFLOW_NODE_TICKETS=1;fi
  for phase in stats profile;do
    if [[ "$what" != both && "$what" != "$phase" ]];then continue;fi
    limit=$rounds
    if [[ "$phase" = profile ]];then limit=1;fi
    for ((r=0;r<limit;r++));do
      for i in 0 1;do
        v=${sides[$(((i+r)%2))]}
        if [[ "$side" != both && "$side" != "$v" ]];then continue;fi
        cd "$root/$v/core/linkflow-singbox/pkg/engine"
        export TMPDIR=$root/$v/tmp
        path="$root/out/$v-$flag-$phase-$r"
        unset LF_ALLOC_PROFILE LINKFLOW_MEMORY_RATE
        if [[ "$phase" = profile ]];then export LF_ALLOC_PROFILE="$path" LINKFLOW_MEMORY_RATE=4096;fi
        timeout 90 unshare -Urn "$root/$v/diag.test" -test.run '^TestNamedAllocDiag$' -test.v -test.timeout 85s >"$path.log" 2>&1 || { tail -10 "$path.log" >&2;exit 1; }
        grep -q '^PASS$' "$path.log"
        grep -Eq 'named-routes 421 0 0 0$' "$path.log"
        echo "$v $flag $phase $r" >&2
        grep 'diagnostic requests=' "$path.log" >&2
      done
    done
  done
done
cd "$root/out";tar -czf - *|base64 -w 0
