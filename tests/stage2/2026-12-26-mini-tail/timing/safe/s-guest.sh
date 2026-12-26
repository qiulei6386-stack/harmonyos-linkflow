set -euo pipefail
umask 077
export LINKFLOW_COUNT_TLS=1 LINKFLOW_NODE_TICKETS=1 LINKFLOW_DUEL_CORES=mini-box LINKFLOW_DUEL=1 LINKFLOW_TRIAL_BUDGET=yes
unset LINKFLOW_RADIO_NODE LINKFLOW_DUEL_PROFILE LINKFLOW_DUEL_ONLY LINKFLOW_RIVALS GOMAXPROCS LINKFLOW_TEST_PROCS LINKFLOW_MEMORY_DIR LINKFLOW_TRIAL_CHILD
root=$PWD;eng=core/linkflow-singbox/pkg/engine
mkdir logs
(cd base;sha256sum -c input.sha >&2;mkdir tmp)
off=$1;shift
scenarios=(requests_in_a_row)
case "$2" in
  page) scenarios=(page_of_40_requests);;
  short) ;;
  both) scenarios+=(page_of_40_requests);;
  *) exit 2;;
esac
rounds=$1;shift 2
sides=("$@")
[[ $(uname -m) == aarch64 ]]
one() {
   local label=$1 scenario=$2 r=$3 n limit cause end log
   case "$label" in base) limit=5;;base_one) limit=1;;base_two) limit=2;;*) exit 2;;esac
   export LINKFLOW_TRIAL_LIMIT=$limit TMPDIR="$root/base/tmp"
   cd "$root/base/$eng"
   log="$root/logs/$label-$r-$scenario.log"
   case "$scenario" in requests_in_a_row) n=421;cause=window;end=$limit;;
   page_of_40_requests) n=621;cause=overlap;end=5;;
   large_rollback) n=22;cause=large;end=5;;*)exit 2;;esac
   timeout 45 unshare -Urn "$root/base/engine.test" -test.run "^TestCoreDuel$/^$scenario$/^mini-box$" -test.timeout 42s -test.v >"$log" 2>&1 || { tail -16 "$log" >&2;exit 1; }
   for pattern in '^PASS$' "named-routes $n 0 0 0$" "node-tls full=1 resumed=$n$" 'child-procs 5$' "^trial-begin $limit$" "^trial-end $end cause=$cause restored=5$";do
    grep -Eq "$pattern" "$log" || { tail -16 "$log" >&2;exit 1; }
   done
   echo "$label $r $scenario checked" >&2
   sleep 0.7
}
for x in "${sides[@]}";do one "$x" large_rollback pre;done
for ((r=0;r<rounds;r++));do
 for scenario in "${scenarios[@]}";do
  for ((j=0;j<${#sides[@]};j++));do
   m=${#sides[@]}
   if ((m==2));then pos=$(((off+r+j)%m))
   else pos=$(((off+r/2+(r%2?m-1-j:j))%m));fi
   label=${sides[$pos]}
   one "$label" "$scenario" "$r"
  done
 done
done
cd "$root"/logs
tar -czf - *.log | base64 -w 0
