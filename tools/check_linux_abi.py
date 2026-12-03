#!/usr/bin/env python3
"""Reject Linux bundles that require glibc newer than Ubuntu 22.04."""

import re
import subprocess
import sys
from pathlib import Path

MAX_GLIBC = (2, 35)
GLIBC_VERSION = re.compile(r'\bGLIBC_(\d+)\.(\d+)\b')


def check(bundle):
    checked = 0
    failures = []
    paths = bundle.rglob('*') if bundle.is_dir() else (bundle,)
    for path in paths:
        if path.is_symlink() or not path.is_file():
            continue
        with path.open('rb') as stream:
            if stream.read(4) != b'\x7fELF':
                continue
        checked += 1
        versions = subprocess.check_output(
            ['readelf', '--version-info', str(path)], text=True)
        required = max(((int(major), int(minor)) for major, minor in
                        GLIBC_VERSION.findall(versions)), default=(0, 0))
        if required > MAX_GLIBC:
            failures.append(f'{path}: requires GLIBC_{required[0]}.{required[1]}')

    if not checked:
        raise RuntimeError(f'No ELF files in {bundle}')
    if failures:
        raise RuntimeError('Bundle exceeds GLIBC_2.35 baseline:\n' + '\n'.join(failures))
    print(f'Checked {checked} ELF files: GLIBC_2.35 baseline satisfied')


if __name__ == '__main__':
    check(Path(sys.argv[1]))
