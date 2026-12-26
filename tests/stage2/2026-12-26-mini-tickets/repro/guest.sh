#!/bin/bash
set -euo pipefail
umask 077
export LINKFLOW_COUNT_TLS=1
root=$PWD
rounds=$1
eng=core/linkflow-singbox/pkg/engine
mkdir -p logs
for v in before after;do
  (cd "$v"; sha256sum -c input.sha >&2; mkdir tmp)
done
unset LINKFLOW_RADIO_NODE LINKFLOW_NODE_TICKETS LINKFLOW_DUEL_PROFILE LINKFLOW_DUEL_ONLY LINKFLOW_RIVALS
if [[ "$2" = on ]];then export LINKFLOW_NODE_TICKETS=1;fi
cases=(requests_in_a_row page_of_40_requests)
if [[ "$3" = short ]];then cases=(requests_in_a_row);fi
if [[ "$3" = page ]];then cases=(page_of_40_requests);fi
sides=(before after)
for ((r=0; r<rounds; r++));do
  for scenario in "${cases[@]}";do
    n=421
    if [[ "$scenario" = page* ]];then n=621;fi
    for i in 0 1; do
      v=${sides[$(((r+i)%2))]}
      cd "$root/$v/$eng"
      export TMPDIR="$root/$v/tmp"
      log="$root/logs/$v-$r-$scenario.log"
      LINKFLOW_DUEL_CORES=mini-box LINKFLOW_DUEL=1 timeout 65 unshare -Urn "$root/$v/engine.test" -test.run "^TestCoreDuel$/^$scenario$/^mini-box$" -test.timeout 63s -test.v >"$log" 2>&1 || { tail -14 "$log" >&2; exit 1; }
      grep -q '^PASS$' "$log"
      grep -Eq '^=.*(CPU ms for each|CPU ms for the page)' "$log"
      grep -Eq "named-routes $n 0 0 0$" "$log" || { tail -24 "$log" >&2;exit 1; }
    done
  done
  echo "named pair $((r+1)) verified" >&2
done
cd "$root"/logs
tar -czf - *.log | base64 -w 0
