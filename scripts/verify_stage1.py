#!/usr/bin/env python3
"""Static structural, resource, ArkTS-strictness, and security compliance checks for LinkFlow Stage 1."""

from __future__ import annotations

import json
import pathlib
import re
import sys
from typing import Any

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
APP_DIR = REPO_ROOT / "app"
ENTRY_DIR = APP_DIR / "entry"
ENTRY_MAIN = ENTRY_DIR / "src" / "main"


def strip_json5(text: str) -> str:
    """Strip // comments, /* */ comments, and trailing commas while preserving strings."""
    out: list[str] = []
    i = 0
    n = len(text)
    in_str = False
    quote_char = ""
    escaped = False

    while i < n:
        ch = text[i]
        if in_str:
            out.append(ch)
            if escaped:
                escaped = False
            elif ch == "\\":
                escaped = True
            elif ch == quote_char:
                in_str = False
            i += 1
            continue

        if ch in ('"', "'"):
            in_str = True
            quote_char = ch
            out.append(ch)
            i += 1
        elif ch == "/" and i + 1 < n and text[i + 1] == "/":
            i += 2
            while i < n and text[i] not in ("\n", "\r"):
                i += 1
        elif ch == "/" and i + 1 < n and text[i + 1] == "*":
            i += 2
            while i + 1 < n and not (text[i] == "*" and text[i + 1] == "/"):
                i += 1
            i += 2
        else:
            out.append(ch)
            i += 1

    cleaned = "".join(out)
    # Remove trailing commas before } or ]
    cleaned = re.sub(r",(\s*[}\]])", r"\1", cleaned)
    return cleaned


def load_json_or_json5(path: pathlib.Path) -> Any:
    raw = path.read_text(encoding="utf-8")
    return json.loads(strip_json5(raw))


def parse_semver_tuple(ver: str) -> tuple[int, ...]:
    parts = [int(p) for p in ver.strip().split(".")]
    return tuple(parts)


def collect_element_names(element_dir: pathlib.Path, kind: str) -> set[str]:
    names: set[str] = set()
    target = element_dir / f"{kind}.json"
    if not target.exists():
        return names
    data = load_json_or_json5(target)
    items = data.get(kind, [])
    for item in items:
        if isinstance(item, dict) and "name" in item:
            names.add(str(item["name"]))
    return names


def check_resource_ref(
    ref: str,
    scope_res_dir: pathlib.Path,
    errors: list[str],
    context_label: str,
) -> None:
    if not isinstance(ref, str) or not ref.startswith("$"):
        return
    if ":" not in ref:
        errors.append(f"{context_label}: malformed resource reference '{ref}'")
        return
    kind, name = ref[1:].split(":", 1)
    if kind in ("string", "color"):
        defined = collect_element_names(scope_res_dir / "base" / "element", kind)
        if name not in defined:
            errors.append(f"{context_label}: missing {kind} resource '{name}' in {scope_res_dir}")
    elif kind == "media":
        media_dir = scope_res_dir / "base" / "media"
        matches = list(media_dir.glob(f"{name}.*")) if media_dir.exists() else []
        if not matches:
            errors.append(f"{context_label}: missing media resource '{name}' in {media_dir}")
        else:
            for m in matches:
                if m.suffix.lower() == ".png":
                    header = m.read_bytes()[:8]
                    if header != b"\x89PNG\r\n\x1a\n":
                        errors.append(f"{context_label}: invalid PNG magic bytes in {m}")
    elif kind == "profile":
        profile_file = scope_res_dir / "base" / "profile" / f"{name}.json"
        if not profile_file.exists():
            errors.append(f"{context_label}: missing profile resource '{profile_file}'")


def main() -> int:
    errors: list[str] = []

    # 1. Parse all .json and .json5 files under app/
    json_files = sorted(list(APP_DIR.rglob("*.json")) + list(APP_DIR.rglob("*.json5")))
    if not json_files:
        errors.append("No .json/.json5 files found under app/")
    parsed_map: dict[pathlib.Path, Any] = {}
    for jf in json_files:
        try:
            parsed_map[jf] = load_json_or_json5(jf)
        except Exception as exc:
            errors.append(f"JSON/JSON5 parse failed for {jf}: {exc}")

    # 2. Check build-profile.json5 and build-profile.example.json5
    for bp_name in ("build-profile.json5", "build-profile.example.json5"):
        bp_path = APP_DIR / bp_name
        if not bp_path.exists():
            errors.append(f"Missing {bp_path}")
            continue
        bp = parsed_map.get(bp_path)
        if not isinstance(bp, dict):
            continue
        app_cfg = bp.get("app", {})
        if app_cfg.get("signingConfigs") != []:
            errors.append(f"{bp_name}: signingConfigs must be [] in repository template")
        products = app_cfg.get("products", [])
        if not products:
            errors.append(f"{bp_name}: products list is empty")
        for prod in products:
            if "signingConfig" in prod:
                errors.append(f"{bp_name}: product '{prod.get('name')}' must not reference signingConfig")
            for key in ("compileSdkVersion", "targetSdkVersion", "compatibleSdkVersion"):
                if prod.get(key) != "26.0.0":
                    errors.append(f"{bp_name}: {key} expected '26.0.0', got {prod.get(key)!r}")
            if prod.get("runtimeOS") != "HarmonyOS":
                errors.append(f"{bp_name}: runtimeOS must be 'HarmonyOS'")

    # 3. Check modelVersion >= 6.0.0
    for mv_path in (APP_DIR / "oh-package.json5", APP_DIR / "hvigor" / "hvigor-config.json5"):
        if not mv_path.exists():
            errors.append(f"Missing {mv_path}")
            continue
        data = parsed_map.get(mv_path, {})
        mv = str(data.get("modelVersion", ""))
        try:
            if parse_semver_tuple(mv) < (6, 0, 0):
                errors.append(f"{mv_path}: modelVersion '{mv}' must be >= 6.0.0 for API 26")
        except Exception:
            errors.append(f"{mv_path}: invalid modelVersion '{mv}'")

    # 4. Check AppScope/app.json5 resources
    app_json_path = APP_DIR / "AppScope" / "app.json5"
    if app_json_path in parsed_map:
        app_obj = parsed_map[app_json_path].get("app", {})
        appscope_res = APP_DIR / "AppScope" / "resources"
        check_resource_ref(str(app_obj.get("icon", "")), appscope_res, errors, "AppScope/app.json5 icon")
        check_resource_ref(str(app_obj.get("label", "")), appscope_res, errors, "AppScope/app.json5 label")
    else:
        errors.append("Missing AppScope/app.json5")

    # 5. Check entry module.json5
    mod_path = ENTRY_MAIN / "module.json5"
    entry_res = ENTRY_MAIN / "resources"
    if mod_path not in parsed_map:
        errors.append("Missing entry/src/main/module.json5")
    else:
        mod = parsed_map[mod_path].get("module", {})
        check_resource_ref(str(mod.get("description", "")), entry_res, errors, "module.description")
        check_resource_ref(str(mod.get("pages", "")), entry_res, errors, "module.pages")

        # Validate main_pages.json page files exist
        main_pages_path = entry_res / "base" / "profile" / "main_pages.json"
        if main_pages_path in parsed_map:
            for page_rel in parsed_map[main_pages_path].get("src", []):
                ets_page = ENTRY_MAIN / "ets" / f"{page_rel}.ets"
                if not ets_page.exists():
                    errors.append(f"main_pages.json references missing page file: {ets_page}")

        # Validate abilities
        abilities = mod.get("abilities", [])
        if not any(a.get("name") == "EntryAbility" for a in abilities):
            errors.append("module.json5 must declare EntryAbility")
        for ab in abilities:
            src_entry = ab.get("srcEntry", "")
            if not (ENTRY_MAIN / src_entry).exists():
                errors.append(f"Ability srcEntry missing: {src_entry}")
            for ref_key in ("description", "icon", "label", "startWindowIcon", "startWindowBackground"):
                check_resource_ref(str(ab.get(ref_key, "")), entry_res, errors, f"ability.{ab.get('name')}.{ref_key}")

        # Validate VpnExtensionAbility
        exts = mod.get("extensionAbilities", [])
        vpn_exts = [e for e in exts if e.get("type") == "vpn"]
        if not vpn_exts:
            errors.append("module.json5 must declare an extensionAbility with type 'vpn'")
        for ext in exts:
            src_entry = ext.get("srcEntry", "")
            if not (ENTRY_MAIN / src_entry).exists():
                errors.append(f"ExtensionAbility srcEntry missing: {src_entry}")
            check_resource_ref(str(ext.get("description", "")), entry_res, errors, f"ext.{ext.get('name')}.description")

        # Validate permissions (least privilege)
        perms = {p.get("name") for p in mod.get("requestPermissions", []) if isinstance(p, dict)}
        if "ohos.permission.INTERNET" not in perms:
            errors.append("module.json5 missing required ohos.permission.INTERNET")
        if "ohos.permission.GET_NETWORK_INFO" not in perms:
            errors.append("module.json5 missing required ohos.permission.GET_NETWORK_INFO")
        forbidden_perms = {
            "ohos.permission.GET_BUNDLE_INFO_PRIVILEGED",
            "ohos.permission.GET_INSTALLED_BUNDLE_LIST",
            "ohos.permission.MANAGE_VPN",
        }
        overlap = perms.intersection(forbidden_perms)
        if overlap:
            errors.append(f"module.json5 contains restricted/unneeded permissions: {sorted(overlap)}")

    # 6. Check strict ArkTS traps in all .ets files
    ets_files = sorted((ENTRY_MAIN / "ets").rglob("*.ets"))
    if not ets_files:
        errors.append("No .ets files found in entry/src/main/ets")
    forbidden_arkts_patterns = [
        (re.compile(r":\s*any\b"), "explicit ': any' type is disallowed in ArkTS"),
        (re.compile(r"\bas\s+any\b"), "'as any' cast is disallowed in ArkTS"),
        (re.compile(r":\s*unknown\b"), "explicit ': unknown' type is disallowed in ArkTS"),
        (re.compile(r"\bas\s+unknown\b"), "'as unknown' cast is disallowed in ArkTS"),
        (re.compile(r"\bfor\s*\([^)]*\bin\b"), "'for..in' loop is disallowed in ArkTS"),
        (re.compile(r"\bFontWeight\.SemiBold\b"), "FontWeight.SemiBold is unavailable in HarmonyOS API 26 SDK; use numeric weight 600"),
    ]
    for ef in ets_files:
        src = ef.read_text(encoding="utf-8")
        for pat, desc in forbidden_arkts_patterns:
            if pat.search(src):
                errors.append(f"{ef}: {desc}")

    # 7. Repository secret & certificate hygiene scan
    forbidden_extensions = {".p12", ".p7b", ".cer", ".crt", ".csr", ".pem", ".key", ".jks", ".keystore", ".hap", ".app"}
    for path in REPO_ROOT.rglob("*"):
        if ".git" in path.parts:
            continue
        if path.is_file() and path.suffix.lower() in forbidden_extensions:
            errors.append(f"Forbidden signing/binary artifact found in repo: {path}")

    secret_patterns = [
        (re.compile(r"-----BEGIN [A-Z0-9 ]*PRIVATE KEY-----"), "Private key block"),
        (re.compile(r"\bBearer\s+[A-Za-z0-9._\-]{20,}"), "Bearer token literal"),
    ]
    for scan_dir in (APP_DIR, REPO_ROOT / "docs", REPO_ROOT / "design"):
        for path in scan_dir.rglob("*"):
            if not path.is_file() or path.suffix.lower() in {".png", ".jpg", ".jpeg"}:
                continue
            text = path.read_text(encoding="utf-8", errors="ignore")
            for pat, desc in secret_patterns:
                if pat.search(text):
                    errors.append(f"Potential secret ({desc}) found in {path}")

    if errors:
        print("STAGE 1 VERIFICATION FAILED:")
        for e in errors:
            print(f"  - {e}")
        return 1

    print(
        f"STAGE 1 VERIFICATION PASSED: "
        f"{len(json_files)} JSON/JSON5 files, {len(ets_files)} ArkTS files, "
        f"resources, permissions, and security hygiene checks all passed."
    )
    return 0


if __name__ == "__main__":
    sys.exit(main())
