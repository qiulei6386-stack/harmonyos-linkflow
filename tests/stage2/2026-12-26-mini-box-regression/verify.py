"""Replay the published cumulative patch in a temporary Git index. No worktree edits."""
import hashlib
import json
import os
from pathlib import Path
import subprocess
import tempfile


HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[2]


def git(*args, env=None):
    return subprocess.check_output(["git", "-C", str(ROOT), *args], env=env)


def require(condition, message):
    if not condition:
        raise SystemExit(message)


def main():
    data = json.loads((HERE / "summary.json").read_text(encoding="utf-8"))
    patch = HERE / "LinkFlow-618d469.patch"
    full = data["patches"]["cumulative"]
    fixes = data["patches"]["fixes"]
    expected = data["source_tree"]
    require(hashlib.sha256(patch.read_bytes()).hexdigest() == full["sha256"], "Patch checksum mismatch")
    require(full["tree"] == fixes["tree"] == expected, "Source tree mismatch")
    require(git("rev-parse", data["source_commit"] + "^{tree}").decode().strip() == expected, "Unexpected commit tree")
    require(git("rev-parse", data["source_commit"] + "^").decode().strip() == fixes["base"], "Unexpected parent")
    git("merge-base", "--is-ancestor", data["claude_commit"], data["source_commit"])
    require(git("rev-parse", data["claude_commit"] + "^{tree}").decode().strip() == data["claude_tree"], "Claude snapshot mismatch")
    with tempfile.TemporaryDirectory() as temp:
        env = dict(os.environ, GIT_INDEX_FILE=str(Path(temp) / "index"))
        git("read-tree", full["base"], env=env)
        git("apply", "--cached", "--check", str(patch), env=env)
        git("apply", "--cached", str(patch), env=env)
        actual = git("write-tree", env=env).decode().strip()
        require(actual == expected, "Patch does not reproduce the reviewed tree")
    print("Verified cumulative patch and source ancestry", actual)
    print("This checks the archive only. See README.md to run the tests.")


if __name__ == "__main__":
    main()
