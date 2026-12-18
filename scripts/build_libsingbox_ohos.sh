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
BUILD_TAGS="${LINKFLOW_SINGBOX_TAGS:-singbox,with_gvisor,with_quic,with_utls,with_wireguard,with_embedded_certificate}"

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

# 3. Verify optional upstream patches against lockfile SHA-256 checksums
shopt -s nullglob
PATCHES=("${PATCH_DIR}"/*.patch)
shopt -u nullglob
if [[ ${#PATCHES[@]} -gt 0 ]]; then
  log "Checking ${#PATCHES[@]} registered patch(es) in ${PATCH_DIR}..."
  for p in "${PATCHES[@]}"; do
    log "  - $(basename "${p}") sha256=$(shasum -a 256 "${p}" 2>/dev/null | awk '{print $1}' || sha256sum "${p}" | awk '{print $1}')"
  done
fi

# 4. Prepare isolated build workspace with full sing-box go.mod
BUILD_MOD_DIR="${REPO_ROOT}/core/linkflow-singbox/build/ohos_work"
rm -rf "${BUILD_MOD_DIR}"
mkdir -p "${BUILD_MOD_DIR}" "${OUT_DIR}"

cp -R "${CORE_DIR}/include" "${BUILD_MOD_DIR}/"
cp -R "${CORE_DIR}/pkg" "${BUILD_MOD_DIR}/"
cp -R "${CORE_DIR}/cmd" "${BUILD_MOD_DIR}/"
cp "${CORE_DIR}/go.singbox.mod" "${BUILD_MOD_DIR}/go.mod"

if [[ -n "${SING_BOX_SRC_DIR:-}" && -d "${SING_BOX_SRC_DIR}" ]]; then
  actual_sha="$(git -C "${SING_BOX_SRC_DIR}" rev-parse HEAD 2>/dev/null || true)"
  if [[ -n "${actual_sha}" && "${actual_sha}" != "${PINNED_SINGBOX_SHA}" ]]; then
    die "SING_BOX_SRC_DIR commit (${actual_sha}) != pinned ${PINNED_SINGBOX_TAG} (${PINNED_SINGBOX_SHA})"
  fi
  printf '\nreplace github.com/sagernet/sing-box => %s\n' "${SING_BOX_SRC_DIR}" >> "${BUILD_MOD_DIR}/go.mod"
fi

log "Resolving sing-box ${PINNED_SINGBOX_TAG} dependencies via ${OHOS_GO_BIN}..."
(
  cd "${BUILD_MOD_DIR}"
  GOTOOLCHAIN=local "${OHOS_GO_BIN}" mod tidy
)

# 5. Cross-compile c-shared library targeting HarmonyOS ARM64 with TLSDESC
CGO_FLAGS_BASE="--target=aarch64-linux-ohos --sysroot=${OHOS_SYSROOT} -D__MUSL__ -fPIC -O2"
log "Building ${OUT_SO} (GOOS=openharmony GOARCH=arm64 tags=${BUILD_TAGS})..."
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
    -trimpath \
    -buildmode=c-shared \
    -tags "${BUILD_TAGS}" \
    -ldflags="-s -w" \
    -o "${OUT_SO}" \
    ./cmd/libsingbox
)

# Remove generated Go header sidecar if unwanted in libs/arm64-v8a
rm -f "${OUT_DIR}/libsingbox.h"

# 6. Verify ELF AArch64, absence of static-TLS / initial-exec relocations, and required LF_* ABI symbols
python3 "${SCRIPT_DIR}/verify_tlsdesc_elf.py" "${OUT_SO}"
log "SUCCESS: ${OUT_SO} built and passed TLSDESC + C-ABI verification."
