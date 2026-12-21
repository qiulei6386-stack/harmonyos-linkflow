#!/bin/sh
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
export LINKFLOW_SRC=$(cd "${1:-.}" && pwd)
cd "$LINKFLOW_SRC"
node --test "$HERE/failover.integration.test.mjs"
node --test --test-name-pattern='^matrix' "$HERE/mapping.integration.mjs"
node --test --test-name-pattern='^timing' "$HERE/timing.integration.mjs"
node "$HERE/rebuild-acceptance.mjs" "$LINKFLOW_SRC"
node "$HERE/long-idle.mjs" "$LINKFLOW_SRC"
node "$HERE/soak.mjs" "$LINKFLOW_SRC" --batch 20261221
