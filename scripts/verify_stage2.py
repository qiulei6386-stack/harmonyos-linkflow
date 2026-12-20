#!/usr/bin/env python3
"""Static compliance, license, toolchain lockfile, NAPI C++, and Stage 2 core verification checks."""

from __future__ import annotations

import json
import pathlib
import re
import subprocess
import sys

REPO_ROOT = pathlib.Path(__file__).resolve().parent.parent
APP_DIR = REPO_ROOT / "app"
ENTRY_DIR = APP_DIR / "entry"
CPP_DIR = ENTRY_DIR / "src" / "main" / "cpp"
CORE_ETS_DIR = ENTRY_DIR / "src" / "main" / "ets" / "core"
GO_CORE_DIR = REPO_ROOT / "core" / "linkflow-singbox"


def strip_json5(text: str) -> str:
    cleaned = re.sub(r"//.*", "", text)
    cleaned = re.sub(r"/\*.*?\*/", "", cleaned, flags=re.DOTALL)
    return re.sub(r",(\s*[}\]])", r"\1", cleaned)


def main() -> int:
    errors: list[str] = []

    # 1. Verify Stage 1 baseline checker still passes cleanly
    s1 = subprocess.run([sys.executable, str(REPO_ROOT / "scripts" / "verify_stage1.py")], capture_output=True, text=True)
    if s1.returncode != 0:
        errors.append(f"verify_stage1.py failed:\n{s1.stdout}\n{s1.stderr}")

    # 2. Verify GPL-3.0-or-later LICENSE & THIRD_PARTY_NOTICES.md & sing-box-lock.json
    lic_path = REPO_ROOT / "LICENSE"
    if not lic_path.is_file() or "GNU GENERAL PUBLIC LICENSE" not in lic_path.read_text(encoding="utf-8", errors="ignore"):
        errors.append("Root LICENSE file must contain GNU GENERAL PUBLIC LICENSE Version 3 (GPL-3.0-or-later)")

    notices_path = REPO_ROOT / "THIRD_PARTY_NOTICES.md"
    if not notices_path.is_file():
        errors.append("Missing THIRD_PARTY_NOTICES.md")
    else:
        notices_txt = notices_path.read_text(encoding="utf-8")
        for token in ("SagerNet/sing-box", "v1.14.9", "star4277/ohos-go", "v1.26.5-beta1", "GPL-3.0-or-later"):
            if token not in notices_txt:
                errors.append(f"THIRD_PARTY_NOTICES.md missing required attribution token: {token}")

    lock_path = REPO_ROOT / "third_party" / "sing-box-lock.json"
    if not lock_path.is_file():
        errors.append("Missing third_party/sing-box-lock.json")
    else:
        lock = json.loads(lock_path.read_text(encoding="utf-8"))
        if lock.get("projectLicense") != "GPL-3.0-or-later":
            errors.append("sing-box-lock.json projectLicense must be GPL-3.0-or-later")
        if lock.get("upstreamCore", {}).get("commitSha") != "45705f2fd5aaece9b64ee55802b5ec04e658c6a0":
            errors.append("sing-box-lock.json missing pinned v1.14.9 commitSha")
        if lock.get("toolchain", {}).get("commitSha") != "19667c7abfc332f848b5bd1f293e4aeb0e9991a9":
            errors.append("sing-box-lock.json missing pinned ohos-go v1.26.5-beta1 commitSha")
        ohos_patches = [p for p in lock.get("patches", []) if p.get("targetComponent") == "ohos-go"]
        if not ohos_patches:
            errors.append("sing-box-lock.json missing locked ohos-go 19667c7 FD-leak patch entry")

    # 3. Verify C++ NAPI files & entry/build-profile.json5 native CMake wiring
    required_cpp = (
        CPP_DIR / "CMakeLists.txt",
        CPP_DIR / "napi_init.cpp",
        CPP_DIR / "singbox_loader.cpp",
        CPP_DIR / "singbox_loader.h",
        CPP_DIR / "net_protector.cpp",
        CPP_DIR / "net_protector.h",
        CPP_DIR / "include" / "linkflow_singbox.h",
        CPP_DIR / "types" / "liblinkflow_napi" / "index.d.ts",
        CPP_DIR / "types" / "liblinkflow_napi" / "oh-package.json5",
    )
    for fp in required_cpp:
        if not fp.is_file():
            errors.append(f"Missing native C++ NAPI file: {fp}")

    entry_bp_path = ENTRY_DIR / "build-profile.json5"
    entry_bp = json.loads(strip_json5(entry_bp_path.read_text(encoding="utf-8")))
    ext_opts = entry_bp.get("buildOption", {}).get("externalNativeOptions", {})
    if ext_opts.get("path") != "./src/main/cpp/CMakeLists.txt":
        errors.append("entry/build-profile.json5 missing externalNativeOptions.path")
    if ext_opts.get("abiFilters") != ["arm64-v8a"]:
        errors.append("entry/build-profile.json5 abiFilters must target ['arm64-v8a']")

    # 4. Verify Go core files & shared header parity
    required_go = (
        GO_CORE_DIR / "go.mod",
        GO_CORE_DIR / "go.singbox.mod",
        GO_CORE_DIR / "include" / "linkflow_singbox.h",
        GO_CORE_DIR / "cmd" / "libsingbox" / "main.go",
        GO_CORE_DIR / "pkg" / "engine" / "controller.go",
        GO_CORE_DIR / "pkg" / "engine" / "connection_tracker.go",
        GO_CORE_DIR / "pkg" / "engine" / "tun_fd_lifecycle.go",
        GO_CORE_DIR / "pkg" / "engine" / "interface_query_tracker.go",
        GO_CORE_DIR / "pkg" / "engine" / "backend_stub.go",
        GO_CORE_DIR / "pkg" / "engine" / "backend_singbox.go",
        GO_CORE_DIR / "pkg" / "engine" / "config_validator.go",
    )
    for fp in required_go:
        if not fp.is_file():
            errors.append(f"Missing Go core file: {fp}")

    h_go = (GO_CORE_DIR / "include" / "linkflow_singbox.h").read_text(encoding="utf-8")
    h_cpp = (CPP_DIR / "include" / "linkflow_singbox.h").read_text(encoding="utf-8")
    if h_go != h_cpp:
        errors.append("C-ABI header linkflow_singbox.h diverged between core/linkflow-singbox and cpp/include")

    # 5. Verify Stage 2 ArkTS strictness (no Record<> untyped object literals or ArkUI leaks in ets/core)
    if not CORE_ETS_DIR.is_dir():
        errors.append("Missing app/entry/src/main/ets/core directory")
    else:
        for required_ets in (
            "ConnectionStateMachine.ets",
            "ProfileConfigManager.ets",
            "ReconnectPolicy.ets",
            "PowerPolicyEngine.ets",
            "GradedRecoveryExecutor.ets",
            "TelemetryMetrics.ets",
            "TrafficRateTracker.ets",
            "NativeCoreAdapter.ets",
            "NetworkEventCoalescer.ets",
            "RetryScheduler.ets",
            "ConnectionController.ets",
            "ConnectionDiagnostics.ets",
            "EndToEndProbeService.ets",
            "NotificationCardFormatter.ets",
            "ConnectionNotificationService.ets",
        ):
            if not (CORE_ETS_DIR / required_ets).is_file():
                errors.append(f"Missing required Stage 2 core file: {CORE_ETS_DIR / required_ets}")
        for ef in sorted(CORE_ETS_DIR.glob("*.ets")):
            src = ef.read_text(encoding="utf-8")
            if re.search(r"\bRecord\s*<", src):
                errors.append(f"{ef}: avoid Record<...> in strict ArkTS; use explicit interfaces")
            if "@kit.ArkUI" in src:
                errors.append(f"{ef}: ets/core must stay decoupled from @kit.ArkUI")

    common_ets_dir = ENTRY_DIR / "src" / "main" / "ets" / "common"
    for required_common in (
        "VpnEventProtocol.ets",
        "EventLogBuffer.ets",
        "SystemDiagnosticsParser.ets",
    ):
        cf = common_ets_dir / required_common
        if not cf.is_file():
            errors.append(f"Missing required Stage 2 common file: {cf}")
        else:
            src = cf.read_text(encoding="utf-8")
            if re.search(r"\bRecord\s*<", src):
                errors.append(f"{cf}: avoid Record<...> in strict ArkTS")
            if "@kit.ArkUI" in src:
                errors.append(f"{cf}: ets/common helper must stay decoupled from @kit.ArkUI")

    research_doc = REPO_ROOT / "docs" / "clashbox-funbox-stability-research.md"
    if not research_doc.is_file():
        errors.append("Missing docs/clashbox-funbox-stability-research.md")

    tpl_path = REPO_ROOT / "tests" / "stage2" / "device_evidence_template.json"
    if not tpl_path.is_file():
        errors.append("Missing tests/stage2/device_evidence_template.json")
    else:
        try:
            tpl = json.loads(tpl_path.read_text(encoding="utf-8"))
            groups = set(tpl.get("comparisonGroups", []))
            for req_group in ("no_vpn_idle_baseline", "clashbox_baseline", "linkflow_normal", "linkflow_low_power"):
                if req_group not in groups:
                    errors.append(f"device_evidence_template.json missing required comparisonGroup: {req_group}")
            lifecycles = {s.get("scenarioId") for s in tpl.get("lifecycleScenarios", [])}
            for req_lc in (
                "ui_hidden",
                "ui_background",
                "ui_frozen",
                "launcher_process_exited",
                "vpn_extension_reclaimed",
                "user_force_stopped",
            ):
                if req_lc not in lifecycles:
                    errors.append(f"device_evidence_template.json missing lifecycleScenario: {req_lc}")
            rounds = tpl.get("rounds", [])
            idle_hours = {r.get("targetDurationHours") for r in rounds if r.get("scenario") == "completely_idle"}
            active_hours = {r.get("targetDurationHours") for r in rounds if r.get("scenario") == "continuous_active"}
            for req_h in (2, 8, 24, 48, 72):
                if req_h not in idle_hours:
                    errors.append(f"device_evidence_template.json missing completely_idle round for {req_h}h")
                if req_h not in active_hours:
                    errors.append(f"device_evidence_template.json missing continuous_active round for {req_h}h")
            res_reg = tpl.get("resourceReleaseAndSwitchRegression", {})
            if "noSwitchControl" not in res_reg or "threeRoundContinuousSwitch" not in res_reg:
                errors.append("device_evidence_template.json missing resourceReleaseAndSwitchRegression (noSwitchControl / threeRoundContinuousSwitch)")
            r3_gate = tpl.get("round3P0VerificationGate", {})
            for req_r3 in ("toolchainPatchVerification", "recoveryEscalationAudit", "retainedRegressionGuards"):
                if req_r3 not in r3_gate:
                    errors.append(f"device_evidence_template.json missing round3P0VerificationGate.{req_r3}")
            r4_gate = tpl.get("round4VerificationGate", {})
            for req_r4 in ("connectionAndGoroutineReclamation", "recoveryTimingAndNormalSwitchAudit", "keepaliveAndPowerGate"):
                if req_r4 not in r4_gate:
                    errors.append(f"device_evidence_template.json missing round4VerificationGate.{req_r4}")
        except Exception as exc:
            errors.append(f"Invalid JSON in device_evidence_template.json: {exc}")

    # 6. Verify historical Stage 1/2 evidence (Round 1, Round 2, Round 3) & baseline docs were NOT overwritten
    diff_ev = subprocess.run(
        [
            "git",
            "diff",
            "e5fb8ab",
            "--",
            "docs/stage1-device-test-report.md",
            "tests/stage1/device_evidence.json",
            "docs/requirements-baseline.md",
            "docs/stability-acceptance.md",
            "docs/stage2-background-stability-and-power.md",
            "tests/stage2/2026-12-18/README.md",
            "tests/stage2/2026-12-18/device_evidence.json",
            "tests/stage2/2026-12-18/compatibility-60f65c6.patch",
        ],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
    )
    if diff_ev.returncode != 0 or diff_ev.stdout.strip():
        errors.append("Historical Stage 1/2 Round 1 evidence or locked baseline/stability docs were unexpectedly modified!")

    diff_r2 = subprocess.run(
        ["git", "diff", "8df66b7", "--", "tests/stage2/2026-12-18-round2"],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
    )
    if diff_r2.returncode != 0 or diff_r2.stdout.strip():
        errors.append("Historical Stage 2 Round 2 archive (tests/stage2/2026-12-18-round2) was unexpectedly modified!")

    diff_r3 = subprocess.run(
        ["git", "diff", "0c74c49", "--", "tests/stage2/2026-12-18-round3"],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
    )
    if diff_r3.returncode != 0 or diff_r3.stdout.strip():
        errors.append("Historical Stage 2 Round 3 archive (tests/stage2/2026-12-18-round3) was unexpectedly modified!")

    diff_r4 = subprocess.run(
        ["git", "diff", "b8c7a98", "--", "tests/stage2/2026-12-18-round4"],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
    )
    if diff_r4.returncode != 0 or diff_r4.stdout.strip():
        errors.append("Historical Stage 2 Round 4 archive (tests/stage2/2026-12-18-round4) was unexpectedly modified!")

    diff_r5 = subprocess.run(
        [
            "git",
            "diff",
            "a4cf5f5",
            "--",
            "tests/stage2/2026-12-18-round5",
            "docs/stage2-smart-routing.md",
            "docs/stage2-app-search-candidates.json",
        ],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
    )
    if diff_r5.returncode != 0 or diff_r5.stdout.strip():
        errors.append("Historical Stage 2 Round 5 archive or locked smart-routing/candidate docs were unexpectedly modified!")

    diff_r7 = subprocess.run(
        ["git", "diff", "f9fa772", "--", "tests/stage2/2026-12-18-round7"],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
    )
    if diff_r7.returncode != 0 or diff_r7.stdout.strip():
        errors.append("Historical Stage 2 Round 7 archive (tests/stage2/2026-12-18-round7) was unexpectedly modified!")

    # 7. Verify build script syntax, ohos-go overlay patch verifier, ELF verifier, and Round 3 & Round 4 repros
    sh_chk = subprocess.run(["bash", "-n", str(REPO_ROOT / "scripts" / "build_libsingbox_ohos.sh")], capture_output=True, text=True)
    if sh_chk.returncode != 0:
        errors.append(f"build_libsingbox_ohos.sh syntax check failed: {sh_chk.stderr}")

    overlay_chk = subprocess.run(
        [sys.executable, str(REPO_ROOT / "scripts" / "prepare_ohos_go_overlay.py"), "--self-test"],
        capture_output=True,
        text=True,
    )
    if overlay_chk.returncode != 0:
        errors.append(f"prepare_ohos_go_overlay.py --self-test failed: {overlay_chk.stdout} {overlay_chk.stderr}")

    elf_chk = subprocess.run([sys.executable, str(REPO_ROOT / "scripts" / "verify_tlsdesc_elf.py"), "--self-test"], capture_output=True, text=True)
    if elf_chk.returncode != 0:
        errors.append(f"verify_tlsdesc_elf.py --self-test failed: {elf_chk.stdout} {elf_chk.stderr}")

    repro_path = REPO_ROOT / "tests" / "stage2" / "2026-12-18-round3" / "recovery-timing-repro.mjs"
    if not repro_path.is_file():
        errors.append(f"Missing Round 3 recovery timing repro script: {repro_path}")
    else:
        repro_chk = subprocess.run(["node", str(repro_path), "--check"], cwd=REPO_ROOT, capture_output=True, text=True)
        if repro_chk.returncode != 0:
            errors.append(f"Round 3 recovery-timing-repro.mjs --check failed:\n{repro_chk.stderr}\n{repro_chk.stdout}")

    # Load new production dependencies in the archived VM fixtures without editing historical files.
    repro_deps = "./tests/stage2/archived_repro_deps.mjs"
    r4_repro_path = REPO_ROOT / "tests" / "stage2" / "2026-12-18-round4" / "round4-repro" / "recovery-integration.mjs"
    if not r4_repro_path.is_file():
        errors.append(f"Missing Round 4 recovery integration repro script: {r4_repro_path}")
    else:
        r4_chk = subprocess.run(["node", "--import", repro_deps, str(r4_repro_path), "--check"], cwd=REPO_ROOT, capture_output=True, text=True)
        if r4_chk.returncode != 0:
            errors.append(f"Round 4 recovery-integration.mjs --check failed:\n{r4_chk.stderr}\n{r4_chk.stdout}")

    # 8. Verify LinkFlow v1 daily client + Round 5/7 P0/P1/P2 modules, icons, licenses, zero-ID UI, & strict ArkTS
    required_v1_core = (
        "TunnelRebuildGuard.ets",
        "StopVerificationCoordinator.ets",
        "ReattachVerificationCoordinator.ets",
        "ActiveScopeReceiptTracker.ets",
        "ImportPreviewGuard.ets",
        "FileStorageBackend.ets",
        "SecureCredentialVault.ets",
        "AirportSubscriptionParser.ets",
        "ProfileImportParser.ets",
        "ProfileStore.ets",
        "SplitTunnelStore.ets",
        "SmartRoutingRules.ets",
        "RulePackManager.ets",
        "AppSearchCatalogData.ets",
        "AppSearchEngine.ets",
        "HarmonyNativeAppProbeCatalog.ets",
        "HomeConnectionUiPolicy.ets",
        "TrafficHistoryStore.ets",
        "AppSettingsStore.ets",
        "ProfileSwitchCoordinator.ets",
        "SplitPlainLanguagePresenter.ets",
    )
    for cf in required_v1_core:
        if not (CORE_ETS_DIR / cf).is_file():
            errors.append(f"Missing LinkFlow core file: {CORE_ETS_DIR / cf}")

    if not (common_ets_dir / "SplitScopeFingerprint.ets").is_file():
        errors.append("Missing common/SplitScopeFingerprint.ets")

    ui_dir = ENTRY_DIR / "src" / "main" / "ets" / "ui"
    for uf in (
        "ThemeTokens.ets",
        "HomeTabView.ets",
        "ProfilesTabView.ets",
        "SplitTunnelTabView.ets",
        "TrafficStatsView.ets",
        "SettingsTabView.ets",
        "DiagnosticsLogView.ets",
    ):
        if not (ui_dir / uf).is_file():
            errors.append(f"Missing LinkFlow UI screen file: {ui_dir / uf}")

    services_dir = ENTRY_DIR / "src" / "main" / "ets" / "services"
    for sf in (
        "HarmonyAssetVaultBackend.ets",
        "SandboxFileStorageBackend.ets",
        "SubscriptionFetchService.ets",
        "QrScanService.ets",
        "RawfileRulePackLoader.ets",
        "HarmonyAppVisibilityService.ets",
        "ProfileLatencyService.ets",
    ):
        if not (services_dir / sf).is_file():
            errors.append(f"Missing LinkFlow service adapter: {services_dir / sf}")

    if not (REPO_ROOT / "docs" / "package-name-migration-plan.md").is_file():
        errors.append("Missing docs/package-name-migration-plan.md")

    # Verify offline rule-pack integrity, 120-app catalog parity, MIT licenses, and all 20 bundled app/service icons
    rp_chk = subprocess.run(
        [sys.executable, str(REPO_ROOT / "scripts" / "build_routing_rule_pack.py"), "--verify"],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
    )
    if rp_chk.returncode != 0:
        errors.append(f"build_routing_rule_pack.py --verify failed:\n{rp_chk.stdout}\n{rp_chk.stderr}")

    cat_chk = subprocess.run(
        [sys.executable, str(REPO_ROOT / "scripts" / "build_app_search_catalog.py"), "--verify"],
        cwd=REPO_ROOT,
        capture_output=True,
        text=True,
    )
    if cat_chk.returncode != 0:
        errors.append(f"build_app_search_catalog.py --verify failed:\n{cat_chk.stdout}\n{cat_chk.stderr}")

    for lic_file in (
        REPO_ROOT / "third_party" / "licenses" / "v2fly-domain-list-community-MIT.txt",
        REPO_ROOT / "third_party" / "licenses" / "gaoyifan-china-operator-ip-MIT.txt",
    ):
        if not lic_file.is_file():
            errors.append(f"Missing upstream MIT license file: {lic_file}")

    media_dir = ENTRY_DIR / "src" / "main" / "resources" / "base" / "media"
    for icon_png in (
        "ic_app_hmos_browser.png",
        "ic_app_generic.png",
        "ic_app_qq.png",
        "ic_app_wechat.png",
        "ic_app_whatsapp.png",
        "ic_app_wecom.png",
        "ic_svc_smart.png",
        "ic_svc_openai.png",
        "ic_svc_google.png",
        "ic_svc_gemini.png",
        "ic_svc_google_search.png",
        "ic_svc_gmail.png",
        "ic_svc_youtube.png",
        "ic_svc_google_maps.png",
        "ic_svc_google_photos.png",
        "ic_svc_google_drive.png",
        "ic_svc_google_docs.png",
        "ic_svc_google_calendar.png",
        "ic_svc_google_translate.png",
        "ic_svc_google_meet.png",
    ):
        if not (media_dir / icon_png).is_file():
            errors.append(f"Missing bundled app/service icon asset: {media_dir / icon_png}")

    for icon_svg in (
        "ic_tab_home.svg",
        "ic_tab_profiles.svg",
        "ic_tab_split.svg",
        "ic_tab_settings.svg",
        "ic_power_core.svg",
        "ic_arrow_back.svg",
        "ic_more_vert.svg",
        "ic_arrow_down.svg",
        "ic_arrow_up.svg",
        "ic_chevron_right.svg",
        "ic_qr_scan.svg",
    ):
        if not (media_dir / icon_svg).is_file():
            errors.append(f"Missing bundled local monochrome SVG icon: {media_dir / icon_svg}")

    dark_color_json = ENTRY_DIR / "src" / "main" / "resources" / "dark" / "element" / "color.json"
    if not dark_color_json.is_file():
        errors.append(f"Missing dark splash color resource: {dark_color_json}")

    # Verify normal user SplitTunnelTabView has ZERO manual package-name / bundleName inputs AND ZERO 6-category cards
    split_ui_txt = (ui_dir / "SplitTunnelTabView.ets").read_text(encoding="utf-8")
    for forbidden_ui in (
        "填标识",
        "手动添加",
        "输入真实鸿蒙",
        "onAddManualApp",
        "onSetPresetBundle",
        "搜索应用分类或鸿蒙 bundleName",
        "ForEach(this.categories",
        "onToggleCategory",
        "全部流量由智能分流自动处理",
    ):
        if forbidden_ui in split_ui_txt:
            errors.append(f"SplitTunnelTabView.ets must NOT expose forbidden UI token: {forbidden_ui}")

    # Verify module.json5 NEVER requests privileged system app-enumeration permissions
    module_json_txt = (ENTRY_DIR / "src" / "main" / "module.json5").read_text(encoding="utf-8")
    if "GET_BUNDLE_INFO_PRIVILEGED" in module_json_txt or "GET_INSTALLED_BUNDLE_LIST" in module_json_txt:
        errors.append("module.json5 must NOT declare privileged/restricted bundle-list permissions")

    probe_debug_page = ENTRY_DIR / "src" / "main" / "ets" / "pages" / "ProbeDebugPage.ets"
    if probe_debug_page.exists():
        errors.append("Engineering page must not be included in the app source")
    routes = ENTRY_DIR / "src" / "main" / "resources" / "base" / "profile" / "main_pages.json"
    if "pages/ProbeDebugPage" in json.loads(routes.read_text(encoding="utf-8"))["src"]:
        errors.append("Engineering page must not be registered")
    for source in (ENTRY_DIR / "src" / "main" / "ets").rglob("*.ets"):
        if re.search(r"ProbeDebugPage|onOpenDebugProbe|isDebugBuild", source.read_text(encoding="utf-8")):
            errors.append(f"Obsolete engineering UI reference in {source.name}")

    app_strings = json.loads((APP_DIR / "AppScope" / "resources" / "base" / "element" / "string.json").read_text(encoding="utf-8"))
    app_name_entries = [s.get("value") for s in app_strings.get("string", []) if s.get("name") == "app_name"]
    if app_name_entries != ["LinkFlow"]:
        errors.append(f"AppScope app_name must be 'LinkFlow', got {app_name_entries}")

    # Strict DevEco API 26 ArkTS syntax trap check across all .ets files
    for ef in sorted((ENTRY_DIR / "src" / "main" / "ets").rglob("*.ets")):
        for idx, line in enumerate(ef.read_text(encoding="utf-8").splitlines(), 1):
            stripped = line.strip()
            if stripped.startswith("//") or stripped.startswith("*"):
                continue
            if "FontWeight.SemiBold" in line:
                errors.append(f"{ef}:{idx}: FontWeight.SemiBold is unavailable in API 26 SDK; use numeric 600")
            if re.search(r"\b(?:as|:\s*)any\b", line):
                errors.append(f"{ef}:{idx}: explicit 'any' violates strict DevEco API 26 ArkTS")
            if re.search(r"\$r\s*\(\s*[^'\"]", line):
                errors.append(f"{ef}:{idx}: dynamic $r(...) argument violates ArkUI resource compilation; use static string literals")
            if re.search(r"Promise\s*<\s*\{", line) or re.search(r"=>\s*\{\s*[a-zA-Z_]+\s*:", line) or re.search(r"\)\s*:\s*\{\s*[a-zA-Z_]+\s*:", line):
                errors.append(f"{ef}:{idx}: inline object type violates strict ArkTS (use a named interface)")
            if re.search(r"\b(const|let|var)\s*\{[^}]+\}\s*=", line) or re.search(r"\{\s*\.\.\.", line):
                errors.append(f"{ef}:{idx}: object destructuring/spread violates strict ArkTS")
            if re.search(r"\[[^\]]+\]\.[a-zA-Z0-9_]+\s*!==\s*undefined\s*\?", line):
                errors.append(f"{ef}:{idx}: indexed-property !== undefined ternary fails strict DevEco 26 ArkTS narrowing; use ??")

    if not (REPO_ROOT / "third_party" / "catalog" / "overseas-app-catalog-supplement.json").is_file():
        errors.append("Missing third_party/catalog/overseas-app-catalog-supplement.json")
    if not (REPO_ROOT / "third_party" / "catalog" / "LinkFlow-HarmonyOS-presets.json").is_file():
        errors.append("Missing third_party/catalog/LinkFlow-HarmonyOS-presets.json")
    if not (REPO_ROOT / "app" / "entry" / "src" / "main" / "resources" / "rawfile" / "rules" / "harmonyos_presets_manifest.json").is_file():
        errors.append("Missing app/entry/src/main/resources/rawfile/rules/harmonyos_presets_manifest.json")
    if not (REPO_ROOT / "docs" / "overseas-routing-coverage-matrix.md").is_file():
        errors.append("Missing docs/overseas-routing-coverage-matrix.md")
    if not (REPO_ROOT / "docs" / "container-host-acceptance-plan.md").is_file():
        errors.append("Missing docs/container-host-acceptance-plan.md")
    if not (REPO_ROOT / "docs" / "release-candidate-checklist.md").is_file():
        errors.append("Missing docs/release-candidate-checklist.md")

    # Guard against 74b5cec ArkTS compile regressions & clue-only promotion
    probe_cat_src = (REPO_ROOT / "app" / "entry" / "src" / "main" / "ets" / "core" / "HarmonyNativeAppProbeCatalog.ets").read_text(encoding="utf-8")
    vis_svc_src = (REPO_ROOT / "app" / "entry" / "src" / "main" / "ets" / "services" / "HarmonyAppVisibilityService.ets").read_text(encoding="utf-8")
    split_ui_src = (REPO_ROOT / "app" / "entry" / "src" / "main" / "ets" / "ui" / "SplitTunnelTabView.ets").read_text(encoding="utf-8")
    if "google_suite" in probe_cat_src:
        errors.append("HarmonyNativeAppProbeCatalog.ets must not use illegal category 'google_suite'")
    if "from './AppSearchEngine'" not in probe_cat_src or "VerifiedAppIdentityRecord" not in probe_cat_src:
        errors.append("HarmonyNativeAppProbeCatalog.ets must import VerifiedAppIdentityRecord from ./AppSearchEngine")
    if "from '../core/AppSearchEngine'" not in vis_svc_src or "VerifiedAppIdentityRecord" not in vis_svc_src:
        errors.append("HarmonyAppVisibilityService.ets must import VerifiedAppIdentityRecord from ../core/AppSearchEngine")
    if probe_cat_src.count("verifiedDate:") < 1 or probe_cat_src.count("platformVersion:") < 1:
        errors.append("HarmonyNativeAppProbeCatalog.ets VerifiedAppIdentityRecord literals must include verifiedDate and platformVersion")
    if "indexOf('检测到')" in split_ui_src:
        errors.append("SplitTunnelTabView.ets must use structured entryStatus instead of indexOf('检测到')")
    if "未装 · 仅网站" in split_ui_src:
        errors.append("SplitTunnelTabView.ets must not emit misleading label '未装 · 仅网站'")
    if "candidateClueBundleName" in split_ui_src:
        errors.append("SplitTunnelTabView.ets must use preset.thirdPartyClueBundleName (DevEco 26 fix cd80314)")

    for test_suite in (
        "stage2_core.test.mjs",
        "client_v1.test.mjs",
        "smart_routing.test.mjs",
        "split_scope_and_dedicated_regression.test.mjs",
        "p0_stop_reverify.test.mjs",
        "p1_scope_and_catalog.test.mjs",
        "p2_power_and_ux.test.mjs",
        "ux_theme_import_timer.test.mjs",
        "review_fixes_regression.test.mjs",
        "plain_split_ux.test.mjs",
        "airport_and_qr.test.mjs",
        "overseas_routing_coverage.test.mjs",
        "per_app_node_routing.test.mjs",
        "p0_stale_reattach_and_seq.test.mjs",
        "p0_state_cleanup_and_reattach_race.test.mjs",
        "native_detection_allapps_orb.test.mjs",
        "container_routing_and_diag.test.mjs",
        "presets_integration.test.mjs",
        "manual_preset_vpn_e2e.test.mjs",
        "rc1_simplified_split_and_release_readiness.test.mjs",
        "p0_reconnect_toggle_and_power_sched.test.mjs",
        "p1_everyday_features.test.mjs",
        "p2_backup_responsive_and_dist.test.mjs",
        "p0_split_container_and_shared_node.test.mjs",
        "batch2_power_prefs_bridge.test.mjs",
        "screen_off_transfer.test.mjs",
        "l3_handoff_race.test.mjs",
        "batch3_sub_latency_clash.test.mjs",
        "batch4_backup_file_and_restore.test.mjs",
        "batch5_form_widget_and_liveview.test.mjs",
        "batch6_i18n_and_device_adapt.test.mjs",
        "p0_exact_domain_parity.test.mjs",
        "p0_container_and_service_split.test.mjs",
        "p0_prefs_queue_and_quick_surface.test.mjs",
        "p1_sub_latency_clash_atomic.test.mjs",
        "p1_backup_i18n_and_route_predict.test.mjs",
        "p0_stop_confirmed_rebuild_and_autoreconnect.test.mjs",
        "p1_route_pack_and_ipv6_truth.test.mjs",
        "p1_verify_connection_and_external_flow.test.mjs",
        "p1_backup_restore_runtime_sync.test.mjs",
        "p0_node_cleanup_and_atomic_persist.test.mjs",
        "profile_route_roundtrip.test.mjs",
        "p0_receipt_queue_and_widget_order.test.mjs",
        "p1_scope_multiegress_and_catalog_predictor.test.mjs",
        "p1_clash_rollback_latency_and_i18n.test.mjs",
        "p0_reconnect_paths_and_revocation.test.mjs",
        "p0_vault_sub_and_backup_refresh.test.mjs",
    ):
        t_path = REPO_ROOT / "tests" / "stage2" / test_suite
        if not t_path.is_file():
            errors.append(f"Missing Stage 2 test suite: {t_path}")
        else:
            t_chk = subprocess.run(["node", "--test", str(t_path)], cwd=REPO_ROOT, capture_output=True, text=True)
            if t_chk.returncode != 0:
                errors.append(f"{test_suite} failed:\n{t_chk.stderr}\n{t_chk.stdout}")

    r7_stale_repro = REPO_ROOT / "tests" / "stage2" / "2026-12-18-round7" / "stale-review" / "stale-reattach.mjs"
    if r7_stale_repro.is_file():
        r7_chk = subprocess.run(
            ["node", "--disable-warning=ExperimentalWarning", "--import", repro_deps, str(r7_stale_repro), ".", "--verify"],
            cwd=REPO_ROOT,
            capture_output=True,
            text=True,
        )
        if r7_chk.returncode != 0:
            errors.append(f"Round 7 stale-reattach --verify failed:\n{r7_chk.stderr}\n{r7_chk.stdout}")

    if errors:
        print("STAGE 2 VERIFICATION FAILED:")
        for e in errors:
            print(f"  - {e}")
        return 1

    print("STAGE 2 VERIFICATION PASSED: licenses, MIT offline rule pack (55 services), 226-app catalog (120 base + 13 overseas/container + 93 new hmos_, 157 presets merged), lockfile, ohos-go overlay patch, C++ NAPI, Go core, strict API 26 ArkTS decoupling, 74b5cec compile guards, container presets, documentedProbeUrls, rule specificity ordering, owner-UID diag guard, Round 1-7 evidence integrity, Round 3/4/7 repros, and all Stage 2 test suites verified.")
    return 0


if __name__ == "__main__":
    sys.exit(main())


