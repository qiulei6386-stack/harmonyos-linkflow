#!/usr/bin/env python3
"""Prepare and verify an isolated Go -overlay (or pre-patched isolated GOROOT) for ohos-go 19667c7.

Enforces LinkFlow's reproducible build guarantees:
1. Validates third_party/sing-box-lock.json and patch SHA-256 checksums.
2. Validates ohos-go upstream git commit SHA (when GOROOT is a git checkout) and Go version.
3. Validates every target file in GOROOT against locked baseSha256 or patchedSha256.
4. Applies the patch ONLY inside an isolated build directory to produce a Go -overlay JSON,
   never mutating the user's global ohos-go GOROOT, global SDK, or system Go installation.
5. Detects an already-patched isolated ohos-go copy automatically and avoids double-applying.
6. Hard-fails on any version mismatch, commit mismatch, partial patch, or corrupted patch.
"""

from __future__ import annotations

import argparse
import hashlib
import json
import os
import pathlib
import shutil
import subprocess
import sys
import tempfile


def sha256_file(path: pathlib.Path) -> str:
    h = hashlib.sha256()
    with path.open("rb") as f:
        for chunk in iter(lambda: f.read(65536), b""):
            h.update(chunk)
    return h.hexdigest()


def verify_lockfile_patches(repo_root: pathlib.Path, lock_path: pathlib.Path) -> tuple[dict, list[dict]]:
    if not lock_path.is_file():
        raise RuntimeError(f"Missing lockfile: {lock_path}")
    lock = json.loads(lock_path.read_text(encoding="utf-8"))
    toolchain = lock.get("toolchain", {})
    patches = [p for p in lock.get("patches", []) if p.get("targetComponent") == "ohos-go"]
    if not patches:
        raise RuntimeError(
            f"Lockfile {lock_path} has no registered ohos-go patches; refusing to build unpatched ohos-go."
        )
    for p in patches:
        rel_patch = p.get("file", "")
        patch_path = (repo_root / rel_patch).resolve()
        if not patch_path.is_file():
            raise RuntimeError(f"Missing locked patch file: {patch_path}")
        actual_sha = sha256_file(patch_path)
        expected_sha = p.get("patchSha256", "")
        if not expected_sha or actual_sha != expected_sha:
            raise RuntimeError(
                f"Patch SHA-256 mismatch for {rel_patch}: expected={expected_sha}, actual={actual_sha}"
            )
    return toolchain, patches


def _check_git_commit(goroot: pathlib.Path, expected_sha: str) -> str:
    if not expected_sha:
        return "unchecked"
    git_dir = goroot / ".git"
    if not git_dir.exists():
        return "no_git_metadata"
    res = subprocess.run(
        ["git", "-C", str(goroot), "rev-parse", "HEAD"],
        capture_output=True,
        text=True,
    )
    if res.returncode != 0:
        raise RuntimeError(f"Failed to inspect git HEAD in GOROOT={goroot}: {res.stderr.strip()}")
    actual = res.stdout.strip()
    if actual != expected_sha:
        raise RuntimeError(
            f"ohos-go GOROOT git HEAD mismatch: expected={expected_sha}, actual={actual} (GOROOT={goroot})"
        )
    return actual


def _check_go_version(goroot: pathlib.Path, go_version_str: str, expected_sub: str) -> str:
    if not expected_sub:
        return go_version_str or "unchecked"
    candidate = go_version_str.strip()
    if not candidate:
        version_file = goroot / "VERSION"
        if version_file.is_file():
            candidate = version_file.read_text(encoding="utf-8").strip().splitlines()[0]
    if candidate and expected_sub not in candidate:
        raise RuntimeError(
            f"ohos-go version mismatch: expected substring '{expected_sub}', got '{candidate}'"
        )
    return candidate or "version_file_absent"


def _apply_patch_in_workdir(workdir: pathlib.Path, patch_path: pathlib.Path) -> None:
    # Prefer `git apply` (works even outside a git repo and validates context strictly);
    # fall back to POSIX `patch -p1` only if `git` is unavailable.
    if shutil.which("git"):
        # In a checkout, git apply skips paths outside its current subdirectory.
        # Treat the isolated staging tree as the patch root for both invocations.
        env = os.environ.copy()
        for name in ("GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR"):
            env.pop(name, None)
        env["GIT_CEILING_DIRECTORIES"] = str(workdir.resolve().parent)
        check = subprocess.run(
            ["git", "apply", "--check", str(patch_path)],
            env=env,
            cwd=str(workdir),
            capture_output=True,
            text=True,
        )
        if check.returncode != 0:
            raise RuntimeError(f"git apply --check failed for {patch_path.name}: {check.stderr.strip()}")
        apply = subprocess.run(
            ["git", "apply", str(patch_path)],
            env=env,
            cwd=str(workdir),
            capture_output=True,
            text=True,
        )
        if apply.returncode != 0:
            raise RuntimeError(f"git apply failed for {patch_path.name}: {apply.stderr.strip()}")
        return

    if shutil.which("patch"):
        apply = subprocess.run(
            ["patch", "-p1", "--batch", "--forward", "-i", str(patch_path)],
            cwd=str(workdir),
            capture_output=True,
            text=True,
        )
        if apply.returncode != 0:
            raise RuntimeError(f"patch -p1 failed for {patch_path.name}: {apply.stdout} {apply.stderr}")
        return

    raise RuntimeError("Neither 'git' nor 'patch' is available on PATH to apply ohos-go patch.")


def prepare_overlay(
    repo_root: pathlib.Path,
    lock_path: pathlib.Path,
    goroot_raw: str,
    work_dir: pathlib.Path,
    go_version_str: str = "",
) -> dict[str, object]:
    toolchain, patches = verify_lockfile_patches(repo_root, lock_path)

    goroot_str = goroot_raw.strip()
    if not goroot_str:
        raise RuntimeError("Empty GOROOT passed to prepare_ohos_go_overlay.py")
    goroot_path = pathlib.Path(goroot_str)
    if not goroot_path.is_dir():
        raise RuntimeError(f"ohos-go GOROOT directory does not exist: {goroot_path}")

    pinned_sha = toolchain.get("commitSha", "")
    pinned_ver_sub = toolchain.get("goVersionSubstring", "")
    git_status = _check_git_commit(goroot_path, pinned_sha)
    ver_status = _check_go_version(goroot_path, go_version_str, pinned_ver_sub)

    if work_dir.exists():
        shutil.rmtree(work_dir)
    work_dir.mkdir(parents=True, exist_ok=True)
    stage_dir = work_dir / "patched_goroot"
    stage_dir.mkdir(parents=True, exist_ok=True)

    replace_map: dict[str, str] = {}
    patch_ids: list[str] = []
    mode_results: list[str] = []

    for patch_entry in patches:
        patch_id = patch_entry["id"]
        patch_path = (repo_root / patch_entry["file"]).resolve()
        if patch_entry.get("targetCommitSha") and pinned_sha and patch_entry["targetCommitSha"] != pinned_sha:
            raise RuntimeError(
                f"Patch {patch_id} targets commit {patch_entry['targetCommitSha']} != toolchain pinned {pinned_sha}"
            )
        file_specs = patch_entry.get("files", [])
        if not file_specs:
            raise RuntimeError(f"Patch {patch_id} declares no target files in lockfile")

        states: list[str] = []
        for fspec in file_specs:
            rel = fspec["path"]
            src_file = goroot_path / rel
            if not src_file.is_file():
                raise RuntimeError(f"Missing expected ohos-go source file: {src_file}")
            actual = sha256_file(src_file)
            if actual == fspec["baseSha256"]:
                states.append("base")
            elif actual == fspec["patchedSha256"]:
                states.append("patched")
            else:
                raise RuntimeError(
                    f"Unexpected content in {src_file}: sha256={actual} matches neither "
                    f"baseSha256={fspec['baseSha256']} nor patchedSha256={fspec['patchedSha256']}. "
                    f"Verify ohos-go is pinned to {pinned_sha}."
                )

        if all(s == "patched" for s in states):
            # User provided an already-patched isolated ohos-go copy: verify markers and avoid double-applying.
            for fspec in file_specs:
                rel = fspec["path"]
                text = (goroot_path / rel).read_text(encoding="utf-8")
                for marker in fspec.get("requiredMarkers", []):
                    if marker not in text:
                        raise RuntimeError(f"Pre-patched file {rel} missing required marker: {marker}")
            patch_ids.append(patch_id)
            mode_results.append("already_patched_verified")
            continue

        if not all(s == "base" for s in states):
            raise RuntimeError(
                f"Partially patched ohos-go GOROOT detected for {patch_id} (file states={states}). "
                f"Restore clean ohos-go {pinned_sha} or apply the full locked patch."
            )

        # Stage untouched base copies into isolated work_dir (never modify GOROOT!)
        for fspec in file_specs:
            rel = fspec["path"]
            dst = stage_dir / rel
            dst.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(goroot_path / rel, dst)

        _apply_patch_in_workdir(stage_dir, patch_path)

        # Verify patched outputs match locked patchedSha256 and contain every required marker
        goroot_real = os.path.realpath(goroot_str)
        for fspec in file_specs:
            rel = fspec["path"]
            patched_dst = (stage_dir / rel).resolve()
            actual_patched = sha256_file(patched_dst)
            if actual_patched != fspec["patchedSha256"]:
                raise RuntimeError(
                    f"Patched file {rel} SHA-256 mismatch after applying {patch_id}: "
                    f"expected={fspec['patchedSha256']}, actual={actual_patched}"
                )
            text = patched_dst.read_text(encoding="utf-8")
            for marker in fspec.get("requiredMarkers", []):
                if marker not in text:
                    raise RuntimeError(f"Patched file {rel} missing required marker: {marker}")

            # Map both raw GOROOT path and symlink-resolved realpath (e.g. macOS /var -> /private/var)
            raw_key = os.path.join(goroot_str, rel)
            real_key = os.path.join(goroot_real, rel)
            replace_map[raw_key] = str(patched_dst)
            replace_map[real_key] = str(patched_dst)

        patch_ids.append(patch_id)
        mode_results.append("overlay_generated")

    overlay_path = (work_dir / "overlay.json").resolve()
    overlay_payload = {"Replace": replace_map}
    overlay_path.write_text(json.dumps(overlay_payload, indent=2, sort_keys=True) + "\n", encoding="utf-8")

    manifest = {
        "ok": True,
        "goroot": goroot_str,
        "gitHeadStatus": git_status,
        "goVersionStatus": ver_status,
        "patchIds": patch_ids,
        "patchIdCombined": "+".join(patch_ids),
        "modes": mode_results,
        "overlayPath": str(overlay_path),
        "replaceCount": len(replace_map),
    }
    manifest_path = (work_dir / "overlay_manifest.json").resolve()
    manifest_path.write_text(json.dumps(manifest, indent=2) + "\n", encoding="utf-8")
    return manifest


def run_self_test(repo_root: pathlib.Path) -> int:
    # 1. Verify the real repository lockfile & patch checksums right away
    real_lock = repo_root / "third_party" / "sing-box-lock.json"
    toolchain, patches = verify_lockfile_patches(repo_root, real_lock)
    assert toolchain["commitSha"] == "19667c7abfc332f848b5bd1f293e4aeb0e9991a9"
    assert len(patches) >= 1 and patches[0]["id"] == "ohos-go-19667c7-ifaddrs-fix-v1"

    # 2. Run offline end-to-end tests in isolated temp dir covering all 6 failure/success paths
    tmp = pathlib.Path(tempfile.mkdtemp(prefix="lf_overlay_selftest_"))
    try:
        fake_repo = tmp / "repo"
        (fake_repo / "third_party" / "patches").mkdir(parents=True)
        fake_goroot = tmp / "goroot"
        (fake_goroot / "src" / "net").mkdir(parents=True)

        base_a = "package net\nfunc a() {\n\t// base a\n}\n"
        base_b = "package net\nfunc b() {\n\t// base b\n}\n"
        patched_a = "package net\nfunc a() {\n\tdefer syscall.Close(s)\n\tdefer _C_freeifaddrs(res)\n}\n"
        patched_b = "package net\nfunc _C_freeifaddrs(res *_C_struct_ifaddrs) { C.freeifaddrs(res) }\nfunc b() {\n\t// base b\n}\n"

        # Generate a real unified diff via git in a scratch repo
        diff_src = tmp / "diff_src"
        (diff_src / "src" / "net").mkdir(parents=True)
        (diff_src / "src" / "net" / "a.go").write_text(base_a, encoding="utf-8")
        (diff_src / "src" / "net" / "b.go").write_text(base_b, encoding="utf-8")
        subprocess.run(["git", "init", "-q"], cwd=str(diff_src), check=True)
        subprocess.run(["git", "config", "user.email", "t@local"], cwd=str(diff_src), check=True)
        subprocess.run(["git", "config", "user.name", "t"], cwd=str(diff_src), check=True)
        subprocess.run(["git", "add", "."], cwd=str(diff_src), check=True)
        subprocess.run(["git", "commit", "-q", "-m", "base"], cwd=str(diff_src), check=True)
        fake_head = subprocess.check_output(["git", "rev-parse", "HEAD"], cwd=str(diff_src), text=True).strip()

        (diff_src / "src" / "net" / "a.go").write_text(patched_a, encoding="utf-8")
        (diff_src / "src" / "net" / "b.go").write_text(patched_b, encoding="utf-8")
        patch_bytes = subprocess.check_output(["git", "diff", "--no-ext-diff"], cwd=str(diff_src))
        patch_file = fake_repo / "third_party" / "patches" / "test.patch"
        patch_file.write_bytes(patch_bytes)

        # Prepare fake_goroot as a git checkout at fake_head
        shutil.rmtree(fake_goroot)
        shutil.copytree(diff_src, fake_goroot)
        subprocess.run(["git", "checkout", "--", "."], cwd=str(fake_goroot), check=True)
        (fake_goroot / "VERSION").write_text("go1.26.5\n", encoding="utf-8")

        lock_obj = {
            "toolchain": {
                "name": "ohos-go",
                "commitSha": fake_head,
                "goVersionSubstring": "go1.26.5",
            },
            "patches": [
                {
                    "id": "selftest-patch-v1",
                    "file": "third_party/patches/test.patch",
                    "targetComponent": "ohos-go",
                    "targetCommitSha": fake_head,
                    "patchSha256": hashlib.sha256(patch_bytes).hexdigest(),
                    "files": [
                        {
                            "path": "src/net/a.go",
                            "baseSha256": hashlib.sha256(base_a.encode()).hexdigest(),
                            "patchedSha256": hashlib.sha256(patched_a.encode()).hexdigest(),
                            "requiredMarkers": ["defer syscall.Close(s)", "defer _C_freeifaddrs(res)"],
                        },
                        {
                            "path": "src/net/b.go",
                            "baseSha256": hashlib.sha256(base_b.encode()).hexdigest(),
                            "patchedSha256": hashlib.sha256(patched_b.encode()).hexdigest(),
                            "requiredMarkers": ["C.freeifaddrs(res)"],
                        },
                    ],
                }
            ],
        }
        fake_lock = fake_repo / "third_party" / "sing-box-lock.json"
        fake_lock.write_text(json.dumps(lock_obj, indent=2), encoding="utf-8")

        # Case 1: Clean base GOROOT -> overlay generated & GOROOT untouched
        subprocess.run(["git", "init", "-q"], cwd=fake_repo, check=True)
        res1 = prepare_overlay(fake_repo, fake_lock, str(fake_goroot), fake_repo / "build" / "work1", "go version go1.26.5 linux/amd64")
        assert res1["modes"] == ["overlay_generated"]
        assert res1["replaceCount"] >= 2
        assert (fake_goroot / "src" / "net" / "a.go").read_text(encoding="utf-8") == base_a
        overlay_data = json.loads(pathlib.Path(res1["overlayPath"]).read_text(encoding="utf-8"))
        overlaid_a = pathlib.Path(overlay_data["Replace"][os.path.join(str(fake_goroot), "src/net/a.go")])
        assert overlaid_a.read_text(encoding="utf-8") == patched_a

        # Case 2: Already-patched isolated GOROOT -> verified without double-applying
        patched_goroot = tmp / "goroot_patched"
        shutil.copytree(fake_goroot, patched_goroot)
        (patched_goroot / "src" / "net" / "a.go").write_text(patched_a, encoding="utf-8")
        (patched_goroot / "src" / "net" / "b.go").write_text(patched_b, encoding="utf-8")
        res2 = prepare_overlay(fake_repo, fake_lock, str(patched_goroot), tmp / "work2", "go version go1.26.5 linux/amd64")
        assert res2["modes"] == ["already_patched_verified"]
        assert res2["replaceCount"] == 0

        # Case 3: Partial patch (only a.go patched) -> HARD FAIL
        partial_goroot = tmp / "goroot_partial"
        shutil.copytree(fake_goroot, partial_goroot)
        (partial_goroot / "src" / "net" / "a.go").write_text(patched_a, encoding="utf-8")
        try:
            prepare_overlay(fake_repo, fake_lock, str(partial_goroot), tmp / "work3", "go version go1.26.5 linux/amd64")
            raise AssertionError("Expected partial patch to fail")
        except RuntimeError as exc:
            assert "Partially patched" in str(exc)

        # Case 4: Wrong Go version -> HARD FAIL
        try:
            prepare_overlay(fake_repo, fake_lock, str(fake_goroot), tmp / "work4", "go version go1.24.0 linux/amd64")
            raise AssertionError("Expected Go version mismatch to fail")
        except RuntimeError as exc:
            assert "version mismatch" in str(exc)

        # Case 5: Wrong upstream git HEAD -> HARD FAIL
        wrong_sha_lock = dict(lock_obj)
        wrong_sha_lock["toolchain"] = dict(lock_obj["toolchain"], commitSha="0" * 40)
        bad_lock_path = tmp / "bad_sha_lock.json"
        bad_lock_path.write_text(json.dumps(wrong_sha_lock), encoding="utf-8")
        try:
            prepare_overlay(fake_repo, bad_lock_path, str(fake_goroot), tmp / "work5", "go version go1.26.5 linux/amd64")
            raise AssertionError("Expected git HEAD mismatch to fail")
        except RuntimeError as exc:
            assert "git HEAD mismatch" in str(exc)

        # Case 6: Corrupted patch SHA-256 -> HARD FAIL
        patch_file.write_bytes(patch_bytes + b"\n# tampered\n")
        try:
            prepare_overlay(fake_repo, fake_lock, str(fake_goroot), tmp / "work6", "go version go1.26.5 linux/amd64")
            raise AssertionError("Expected corrupted patch SHA-256 to fail")
        except RuntimeError as exc:
            assert "Patch SHA-256 mismatch" in str(exc)

        print("OHOS-GO OVERLAY BUILD VERIFIER SELF-TEST PASSED (real lockfile + 6 isolated overlay/failure cases).")
        return 0
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--repo-root", default=str(pathlib.Path(__file__).resolve().parents[1]))
    parser.add_argument("--lockfile", default="")
    parser.add_argument("--goroot", default="")
    parser.add_argument("--go-version", default="")
    parser.add_argument("--work-dir", default="")
    parser.add_argument("--self-test", action="store_true")
    args = parser.parse_args()

    repo_root = pathlib.Path(args.repo_root).resolve()
    if args.self_test:
        return run_self_test(repo_root)

    lock_path = pathlib.Path(args.lockfile).resolve() if args.lockfile else (repo_root / "third_party" / "sing-box-lock.json")
    work_dir = pathlib.Path(args.work_dir).resolve() if args.work_dir else (repo_root / "core" / "linkflow-singbox" / "build" / "ohos_overlay")

    try:
        manifest = prepare_overlay(
            repo_root=repo_root,
            lock_path=lock_path,
            goroot_raw=args.goroot,
            work_dir=work_dir,
            go_version_str=args.go_version,
        )
        print(json.dumps(manifest))
        return 0
    except Exception as exc:
        print(f"OHOS-GO OVERLAY PREPARATION FAILED: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    sys.exit(main())
