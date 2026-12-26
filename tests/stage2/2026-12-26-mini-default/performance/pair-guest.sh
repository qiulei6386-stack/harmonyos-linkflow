set -euo pipefail
umask 077
export LINKFLOW_COUNT_TLS=1 LINKFLOW_NODE_TICKETS=1 LINKFLOW_DUEL_CORES=mini-box LINKFLOW_DUEL=1
unset LINKFLOW_RADIO_NODE LINKFLOW_DUEL_PROFILE LINKFLOW_DUEL_ONLY LINKFLOW_RIVALS GOMAXPROCS LINKFLOW_TEST_PROCS
root=$PWD;eng=core/linkflow-singbox/pkg/engine
mkdir logs
for v in */;do
 if [[ -f $v/input.sha ]];then (cd "$v";sha256sum -c input.sha >&2;mkdir tmp);fi
done
scenarios=(requests_in_a_row)
if [[ "$2" = page ]];then scenarios=(page_of_40_requests);fi
if [[ "$2" = both ]];then scenarios+=(page_of_40_requests);fi
rounds=$1;shift 2
sides=("$@")
for ((r=0;r<rounds;r++));do
 for scenario in "${scenarios[@]}";do
  for ((j=0;j<${#sides[@]};j++));do
   label=${sides[$(((r+j)%${#sides[@]}))]}
   v=${label%_*}
   unset LINKFLOW_TEST_PROCS
   if [[ $v != "$label" ]];then export LINKFLOW_TEST_PROCS=${label#*_};fi
   cd "$root/$v/$eng"
   export TMPDIR="$root/$v/tmp"
   log="$root/logs/$label-$r-$scenario.log"
   n=421; if [[ $scenario = page* ]];then n=621;fi
   timeout 45 unshare -Urn "$root/$v/engine.test" -test.run "^TestCoreDuel$/^$scenario$/^mini-box$" -test.timeout 42s -test.v >"$log" 2>&1 || { tail -16 "$log" >&2;exit 1; }
   grep -q '^PASS$' "$log"
   grep -Eq "named-routes $n 0 0 0$" "$log" || { tail -16 "$log" >&2;exit 1; }
   grep -Eq "node-tls full=1 resumed=$n$" "$log" || { tail -16 "$log" >&2;exit 1; }
   grep -Eq "child-procs 5$" "$log" || { head -6 "$log" >&2;exit 1; }
   echo "$label $r $scenario checked" >&2
   sleep 0.7
  done
 done
done
cd "$root"/logs
tar -czf - *.log | base64 -w 0
