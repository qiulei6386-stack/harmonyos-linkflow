#!/bin/bash
# Host check of the real native exit bridge. Needs Go, a C++ compiler and the Node headers; no device, no network.
# usage: MOD=<.mod file, see ../2026-12-22-dual-core/Validation.md> bash run.sh [output directory]
set -eu
here="$(cd "$(dirname "$0")" && pwd -P)"
root="$(cd "$here/../../.." && pwd -P)"
out="${1:-$(mktemp -d)}"
include="${NODE_INCLUDE:-$(dirname "$(dirname "$(node -p process.execPath)")")/include/node}"
mkdir -p "$out/work"
(cd "$root/core/linkflow-singbox" && go build -buildmode=c-shared -buildvcs=false -modfile="$MOD" \
  -tags singbox,with_gvisor,with_embedded_certificate,with_utls -o "$out/libsingbox.so" ./cmd/libsingbox)
sed 's#<napi/native_api.h>#<node_api.h>#' "$root/app/entry/src/main/cpp/napi_init.cpp" > "$out/napi_init.cpp"
flags=(-std=c++17 -Wall -Wextra -Wno-missing-field-initializers -O1 -shared -fPIC -I"$here/stub" -I"$root/app/entry/src/main/cpp" -I"$include")
if [ "$(uname)" = Darwin ]; then flags+=(-undefined dynamic_lookup); fi
c++ "${flags[@]}" -o "$out/linkflow_napi.node" "$out/napi_init.cpp" \
  "$root/app/entry/src/main/cpp/singbox_loader.cpp" "$here/net_stubs.cpp" -ldl
c++ "${flags[@]}" -o "$out/host_tun.node" "$here/host_tun.cpp"
export LD_LIBRARY_PATH="$out" DYLD_LIBRARY_PATH="$out"
node "$here/check.mjs" "$out/linkflow_napi.node" "$out/host_tun.node" "$out/work"
