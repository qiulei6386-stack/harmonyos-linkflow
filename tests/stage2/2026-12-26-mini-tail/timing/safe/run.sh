set -euo pipefail
umask 077
cd "$(dirname "$0")"
label=$1
rounds=$2
scenario=$3
shift 3
[[ $label =~ ^[[:alnum:]][[:alnum:]_-]*$ && $rounds =~ ^[1-9][0-9]*$ ]]
[[ $scenario = short || $scenario = both || $scenario = page ]]
[[ $1 = base && $# -ge 2 && $# -le 3 && $2 != base && $2 != "${3:-}" ]]
for side in "$@";do case "$side" in base|base_one|base_two) ;; *) exit 2;; esac; done
off=${TRIAL_ORDER:-0}
[[ $off = 0 || $off = 1 ]]
mkdir "$label"
echo "$off" >"$label/offset"
printf '%s\n' "$rounds" "$scenario" "$@" >"$label/options"
cg=/Applications/Cage.app/Contents/Resources/cage
eng=core/linkflow-singbox/pkg/engine
export COPYFILE_DISABLE=1
files=(s-guest.sh base/{engine.test,input.sha,"$eng"/memory_scenarios_linux_test.go,"$eng"/testdata/app_documents.json})
tar --no-xattrs -czf - "${files[@]}" | "$cg" run --workdir /var/tmp bash -c 'set -euo pipefail;umask 077;d=$(mktemp -d /var/tmp/lf-series.XXXXXXXX);echo "$d" >&2;cd "$d";tar -xzf -;bash s-guest.sh "$@"' _ "$off" "$rounds" "$scenario" "$@" >"$label/raw.b64" 2> >(tee "$label/progress.log" >&2)
base64 -D -i "$label/raw.b64" | tar -xzf - -C "$label"
python3 -B verify.py "$label"
python3 -B report.py "$label"
