#!/bin/sh
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
cd "$1"/core/linkflow-singbox
export TMPDIR="$here/temp" GOTMPDIR="$here/temp"
export GOENV=off GOTELEMETRY=off GOWORK=off GOTOOLCHAIN=local GOPROXY=off GOSUMDB=off CGO_ENABLED=0
mkdir -p "$TMPDIR"
export GOROOT="${REVIEW_GOROOT:-$(go env GOROOT)}"
printf '{"Replace":{"%s/pkg/engine/linkflow_review_parse_test.go":"%s/parse.go"}}\n' "$PWD" "$here" > "$here"/overlay.json
"$GOROOT"/bin/go test -p=3 -vet=off -mod=readonly -buildvcs=false -overlay="$here/overlay.json" -c -o "$here/parser" ./pkg/engine
