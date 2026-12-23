#!/usr/bin/env bash
set -euo pipefail

# LinkFlow Stage 2: Reproducible OpenHarmony ARM64 build for libsingbox.so
# Uses pinned SagerNet/sing-box (v1.14.9) + star4277/ohos-go (v1.26.5-beta1, TLSDESC).
# Run this on a workstation with OpenHarmony NDK (OHOS_NDK_HOME or DEVECO_SDK_HOME) and ohos-go built.

SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO_ROOT="$(cd "${SCRIPT_DIR}/.." && pwd)"
CORE_DIR="${REPO_ROOT}/core/linkflow-singbox"
LOCK_FILE="${REPO_ROOT}/third_party/sing-box-lock.json"
PATCH_DIR="${REPO_ROOT}/third_party/patches"
OUT_DIR="${REPO_ROOT}/app/entry/libs/arm64-v8a"
OUT_SO="${OUT_DIR}/libsingbox.so"

PINNED_SINGBOX_TAG="v1.14.9"
PINNED_SINGBOX_SHA="45705f2fd5aaece9b64ee55802b5ec04e658c6a0"
PINNED_OHOS_GO_TAG="v1.26.5-beta1"
PINNED_OHOS_GO_SHA="19667c7abfc332f848b5bd1f293e4aeb0e9991a9"
BUILD_TAGS="${LINKFLOW_SINGBOX_TAGS:-singbox,with_gvisor,with_quic,with_utls,with_embedded_certificate}"

log() {
  printf '[linkflow-build] %s\n' "$*"
}

die() {
  printf '[linkflow-build] ERROR: %s\n' "$*" >&2
  exit 1
}

if [[ ! -f "${LOCK_FILE}" ]]; then
  die "Missing lockfile: ${LOCK_FILE}"
fi

# 1. Resolve OpenHarmony NDK C/C++ compiler
OHOS_NDK_ROOT="${OHOS_NDK_HOME:-${OHOS_SDK_NATIVE:-}}"
if [[ -z "${OHOS_NDK_ROOT}" && -n "${DEVECO_SDK_HOME:-}" ]]; then
  # DevEco Studio 26.0.0 default native path candidates
  for candidate in \
    "${DEVECO_SDK_HOME}/default/openharmony/native" \
    "${DEVECO_SDK_HOME}/default/hms/native" \
    "${DEVECO_SDK_HOME}/openharmony/native"; do
    if [[ -d "${candidate}" ]]; then
      OHOS_NDK_ROOT="${candidate}"
      break
    fi
  done
fi

if [[ -z "${OHOS_NDK_ROOT}" || ! -d "${OHOS_NDK_ROOT}" ]]; then
  die "Set OHOS_NDK_HOME (e.g. <DevEcoSDK>/default/openharmony/native) before running this script."
fi

OHOS_SYSROOT="${OHOS_NDK_ROOT}/sysroot"
OHOS_CLANG=""
for c in \
  "${OHOS_NDK_ROOT}/llvm/bin/aarch64-unknown-linux-ohos-clang" \
  "${OHOS_NDK_ROOT}/llvm/bin/clang"; do
  if [[ -x "${c}" ]]; then
    OHOS_CLANG="${c}"
    break
  fi
done
[[ -n "${OHOS_CLANG}" ]] || die "OHOS clang not found under ${OHOS_NDK_ROOT}/llvm/bin"

# 2. Resolve ohos-go binary (supports GOOS=openharmony & TLSDESC)
OHOS_GO_BIN="${OHOS_GO_BIN:-}"
if [[ -z "${OHOS_GO_BIN}" ]]; then
  if [[ -x "${REPO_ROOT}/third_party/build/ohos-go/bin/go" ]]; then
    OHOS_GO_BIN="${REPO_ROOT}/third_party/build/ohos-go/bin/go"
  elif command -v ohos-go >/dev/null 2>&1; then
    OHOS_GO_BIN="$(command -v ohos-go)"
  elif command -v go >/dev/null 2>&1; then
    OHOS_GO_BIN="$(command -v go)"
  else
    die "Set OHOS_GO_BIN to your built star4277/ohos-go (${PINNED_OHOS_GO_TAG}) go binary."
  fi
fi

log "Using OHOS_GO_BIN=${OHOS_GO_BIN} ($(${OHOS_GO_BIN} version))"

if [[ "${LINKFLOW_SKIP_OHOS_GO_CHECK:-0}" != "1" ]]; then
  if ! grep -q "openharmony" <("${OHOS_GO_BIN}" tool dist list 2>/dev/null || true); then
    die "${OHOS_GO_BIN} does not list 'openharmony' in 'go tool dist list'. Upstream Go lacks OHOS TLSDESC support and would crash musl dlopen! Build star4277/ohos-go ${PINNED_OHOS_GO_TAG} (${PINNED_OHOS_GO_SHA}) first."
  fi
fi

# 3. Verify ohos-go version/commit/patch integrity and build isolated Go -overlay
#    (NEVER mutates the user's global ohos-go GOROOT, global SDK, or system Go environment).
OHOS_GO_GOROOT="$("${OHOS_GO_BIN}" env GOROOT)"
OHOS_GO_VERSION="$("${OHOS_GO_BIN}" version)"
OVERLAY_WORK_DIR="${REPO_ROOT}/core/linkflow-singbox/build/ohos_overlay"
log "Verifying locked ohos-go (${PINNED_OHOS_GO_TAG} @ ${PINNED_OHOS_GO_SHA}) patch & preparing isolated overlay..."
OVERLAY_MANIFEST_JSON="$(
  python3 "${SCRIPT_DIR}/prepare_ohos_go_overlay.py" \
    --repo-root "${REPO_ROOT}" \
    --lockfile "${LOCK_FILE}" \
    --goroot "${OHOS_GO_GOROOT}" \
    --go-version "${OHOS_GO_VERSION}" \
    --work-dir "${OVERLAY_WORK_DIR}"
)" || die "ohos-go patch/version verification failed; refusing to build libsingbox.so with an unpatched or mismatched toolchain."

OVERLAY_JSON="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["overlayPath"])' "${OVERLAY_MANIFEST_JSON}")"
OVERLAY_REPLACE_COUNT="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["replaceCount"])' "${OVERLAY_MANIFEST_JSON}")"
TOOLCHAIN_PATCH_ID="$(python3 -c 'import json,sys; print(json.loads(sys.argv[1])["patchIdCombined"])' "${OVERLAY_MANIFEST_JSON}")"
OVERLAY_MODES="$(python3 -c 'import json,sys; print(",".join(json.loads(sys.argv[1])["modes"]))' "${OVERLAY_MANIFEST_JSON}")"
log "ohos-go patch verified: id=${TOOLCHAIN_PATCH_ID} modes=${OVERLAY_MODES} replaceCount=${OVERLAY_REPLACE_COUNT}"

OVERLAY_BUILD_ARGS=()
if [[ "${OVERLAY_REPLACE_COUNT}" -gt 0 ]]; then
  OVERLAY_BUILD_ARGS=(-overlay "${OVERLAY_JSON}")
fi

# 4. Prepare isolated build workspace with full sing-box go.mod
BUILD_MOD_DIR="${REPO_ROOT}/core/linkflow-singbox/build/ohos_work"
rm -rf "${BUILD_MOD_DIR}"
mkdir -p "${BUILD_MOD_DIR}" "${OUT_DIR}"

cp -R "${CORE_DIR}/include" "${BUILD_MOD_DIR}/"
cp -R "${CORE_DIR}/pkg" "${BUILD_MOD_DIR}/"
cp -R "${CORE_DIR}/cmd" "${BUILD_MOD_DIR}/"
cp "${CORE_DIR}/go.singbox.mod" "${BUILD_MOD_DIR}/go.mod"
cp -R "${CORE_DIR}/../mini-box" "${BUILD_MOD_DIR}/mini-box"
(cd "${BUILD_MOD_DIR}" && GOTOOLCHAIN=local "${OHOS_GO_BIN}" mod edit -replace=linkflow.local/mini-box=./mini-box)

if [[ -n "${SING_BOX_SRC_DIR:-}" && -d "${SING_BOX_SRC_DIR}" ]]; then
  actual_sha="$(git -C "${SING_BOX_SRC_DIR}" rev-parse HEAD 2>/dev/null || true)"
  if [[ -n "${actual_sha}" && "${actual_sha}" != "${PINNED_SINGBOX_SHA}" ]]; then
    die "SING_BOX_SRC_DIR commit (${actual_sha}) != pinned ${PINNED_SINGBOX_TAG} (${PINNED_SINGBOX_SHA})"
  fi
  # -trimpath alone does not hide absolute module replacements from Go build info.
  # Only the disposable directory contains the symlink. Keep the verified source untouched.
  ln -s "$(cd "${SING_BOX_SRC_DIR}" && pwd -P)" "${BUILD_MOD_DIR}/sing-box"
  (cd "${BUILD_MOD_DIR}" && GOTOOLCHAIN=local "${OHOS_GO_BIN}" mod edit -replace=github.com/sagernet/sing-box=./sing-box)
fi

log "Resolving sing-box ${PINNED_SINGBOX_TAG} dependencies via ${OHOS_GO_BIN}..."
(
  cd "${BUILD_MOD_DIR}"
  GOTOOLCHAIN=local "${OHOS_GO_BIN}" mod tidy
  # Both engines use the same module. Keep the verified patched copy in this
  # disposable build directory, never in the shared module cache.
  python3 "${SCRIPT_DIR}/prepare_anytls.py" --go "${OHOS_GO_BIN}" \
    --modfile "${BUILD_MOD_DIR}/go.mod" --dest "${BUILD_MOD_DIR}/sing-anytls"
  GOTOOLCHAIN=local "${OHOS_GO_BIN}" mod edit -replace=github.com/anytls/sing-anytls=./sing-anytls
)

# 5. Cross-compile c-shared library targeting HarmonyOS ARM64 with TLSDESC and verified ohos-go patch
CGO_FLAGS_BASE="--target=aarch64-linux-ohos --sysroot=${OHOS_SYSROOT} -D__MUSL__ -fPIC -O2"
GO_LDFLAGS="-s -w -X linkflow.local/core/pkg/engine.ToolchainPatchID=${TOOLCHAIN_PATCH_ID}"
log "Building ${OUT_SO} (GOOS=openharmony GOARCH=arm64 tags=${BUILD_TAGS} patch=${TOOLCHAIN_PATCH_ID})..."
(
  cd "${BUILD_MOD_DIR}"
  GOOS=openharmony \
  GOARCH=arm64 \
  CGO_ENABLED=1 \
  GOTOOLCHAIN=local \
  CC="${OHOS_CLANG}" \
  CGO_CFLAGS="${CGO_FLAGS_BASE}" \
  CGO_LDFLAGS="--target=aarch64-linux-ohos --sysroot=${OHOS_SYSROOT} -Wl,-soname,libsingbox.so" \
  "${OHOS_GO_BIN}" build \
    -v \
    -buildvcs=false \
    -trimpath \
    -buildmode=c-shared \
    ${OVERLAY_BUILD_ARGS[@]+"${OVERLAY_BUILD_ARGS[@]}"} \
    -tags "${BUILD_TAGS}" \
    -ldflags="${GO_LDFLAGS}" \
    -o "${OUT_SO}" \
    ./cmd/libsingbox
)

# A future replacement must not publish a workstation path through the ELF metadata.
python3 - "${OUT_SO}" "${REPO_ROOT}" "${SING_BOX_SRC_DIR:-}" <<'PYTHON'
from pathlib import Path
import os, sys
library = Path(sys.argv[1]).read_bytes()
for root in [*sys.argv[2:], os.path.expanduser("~")]:
    if not root or not os.path.isabs(root) or root == "/":
        continue
    if any(os.fsencode(path.rstrip("/") + "/") in library for path in {root, os.path.realpath(root)}):
        raise SystemExit("local build path present in libsingbox.so")
PYTHON

# Remove generated Go header sidecar if unwanted in libs/arm64-v8a
rm -f "${OUT_DIR}/libsingbox.h"

# 6. Verify ELF AArch64, TLSDESC (no static TLS), LF_* ABI symbols, AND freeifaddrs import
#    proving libsingbox.so was compiled with the patched ohos-go toolchain.
python3 "${SCRIPT_DIR}/verify_tlsdesc_elf.py" --require-ifaddrs-fix "${OUT_SO}"
log "SUCCESS: ${OUT_SO} built with verified ${TOOLCHAIN_PATCH_ID} and passed TLSDESC + freeifaddrs + C-ABI checks."
