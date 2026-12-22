#!/usr/bin/env python3
"""Apply the pinned stream concurrency fix to a private copy. No module-cache writes."""
from pathlib import Path
import argparse
import hashlib
import json
import shutil
import subprocess
import tempfile

MODULE = "github.com/anytls/sing-anytls"
VERSION = "v0.0.11"
SUM = "h1:w8e9Uj1oP3m4zxkyZDewPk0EcQbvVxb7Nn+rapEx4fc="
FILES = {'client.go': ['6ece60c575b6b654ae29dada879f4d273dc4befa7b88ae07bdf204d1e8a9d740',
               '5186ca91754c3271ba6ff7181edd36ab7339f1275edec6ae4de9eb6c93bc6817'],
 'session.go': ['14e27f2cca6118a3025b1875ffe8963d2fe840f5554bd2ff4464dd0a5f162fb8',
                'fc4e1d4003ed1abd9d366965ad43ac8d267a17b6ed860adaa84ab46f8285f298'],
 'stream.go': ['1f7ebfeb99ab5b0857d007dfedf664a667ef513aa3c95637ee58e86569a972d3',
               '21f3b08121f2b8c2d659c83cd5287e596bfcabde024f9d495350383b50447e20']}
PATCH = Path(__file__).resolve().parents[1] / "third_party/patches/0002-sing-anytls-0.0.11-stream-lifetime.patch"


def validate(directory, index):
    for name, ids in FILES.items():
        data = (directory / 'session' / name).read_bytes()
        if hashlib.sha256(data).hexdigest() != ids[index]:
            raise SystemExit(f"Unexpected sing-anytls {name} in isolated build")


def main():
    p = argparse.ArgumentParser()
    p.add_argument('--go', default='go')
    p.add_argument('--modfile', required=True, type=Path)
    p.add_argument('--dest', required=True, type=Path)
    args = p.parse_args()
    mod = str(args.modfile.resolve())
    info = json.loads(subprocess.check_output(
        [args.go, 'list', '-modfile=' + mod, '-m', '-json', MODULE]))
    if (info.get('Version') != VERSION or info.get('Sum') != SUM or
            info.get('Replace') or not info.get('Dir')):
        raise SystemExit('Unexpected sing-anytls dependency, refusing to patch')
    src = Path(info['Dir'])
    validate(src, 0)
    dest = args.dest.resolve()
    if dest.exists() or src.resolve() in dest.parents:
        raise SystemExit('Provide an unused directory outside the module cache')
    dest.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=dest.parent) as tmp:
        work = Path(tmp) / 'sing-anytls'
        shutil.copytree(src, work, copy_function=shutil.copyfile)
        # copytree preserves read-only directory modes from the module cache.
        # Keep the private copy removable on the next incremental build.
        work.chmod(0o700)
        for d in work.rglob('*'):
            if not d.is_symlink() and d.is_dir():
                d.chmod(0o700)
        subprocess.run(['git', 'apply', '--no-index', '--unidiff-zero', '--whitespace=error', str(PATCH)],
                       cwd=work, check=True)
        validate(work, 1)
        work.rename(dest)
    subprocess.run([args.go, 'mod', 'edit', '-modfile=' + mod,
                    '-replace=' + MODULE + '=' + str(dest)], check=True)


if __name__ == '__main__':
    main()
