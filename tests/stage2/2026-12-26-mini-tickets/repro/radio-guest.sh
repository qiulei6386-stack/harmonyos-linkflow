set -eu -o pipefail
umask 077
sha256sum -c inputs.sha >&2
mkdir out testdata
cp app_documents.json testdata/
unset LINKFLOW_RADIO_NAME LINKFLOW_NODE_TICKETS LINKFLOW_RADIO_NODE LINKFLOW_RIVALS LINKFLOW_MEMORY_DIR LINKFLOW_DUEL_PROFILE LINKFLOW_RADIO_QUICK
export LINKFLOW_RADIO=4
unshare -Urn ./engine.test -test.run '^TestRadioWaiter' -test.count 25 -test.timeout 25s -test.v > out/cases.log 2>&1 || { tail -15 out/cases.log >&2;exit 1; }
if [[ $1 != long ]];then export LINKFLOW_RADIO_QUICK=1;fi
prefix=()
pids=()
if [[ $1 == load || $1 == pressure ]];then
 cpu=$(awk '/Cpus_allowed_list/{print $2}' /proc/self/status|cut -d- -f1|cut -d, -f1)
 prefix=(taskset -c "$cpu")
 if [[ $1 == pressure ]];then prefix+=(nice -n 12);fi
 taskset -c "$cpu" timeout 40s bash -c 'while :;do :;done' >/dev/null 2>&1 &
 stress=$!
 echo "shared cpu and 1 worker $1" >&2
fi
for core in mini-box sing-box;do
 for proto in trojan hysteria2;do
  file="$core-$proto"
  (
   export LINKFLOW_RADIO_CORE=$core
   if [[ $proto == hysteria2 ]];then export LINKFLOW_RADIO_NODE=hysteria2;fi
   mkdir -p "$PWD/t-$file"
   export TMPDIR="$PWD/t-$file"
   exec timeout -k 5s 375s "${prefix[@]}" unshare -Urn ./engine.test -test.run '^TestLockedRadio$' -test.v -test.timeout 360s
  ) >out/"$file".log 2>&1 &
  pids+=($!)
 done
done
for p in "${pids[@]}";do if wait "$p";then echo completed >&2;else echo failed >&2;fi;done
if [[ -n "${stress:-}" ]];then wait "$stress" || true;fi
tar -czf - out |base64 -w 0
