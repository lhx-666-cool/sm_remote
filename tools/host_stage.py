#!/usr/bin/env python3
"""Stage the private Sunshine runtime for a direct desktop bundle.

Linux stages a native AppImage without FUSE. Windows stages the lite ZIP (use
an x64 or ARM64 Visual Studio Native Tools prompt matching the target). macOS
stages the signed ARM64 app only. Run this once before
`flutter build linux`, `windows` or `macos` on the target OS.
"""

import argparse
from collections import deque
import hashlib
import json
import mmap
import os
from pathlib import Path
import platform
import shutil
import subprocess
import sys
import tarfile
import tempfile
import urllib.request
import zipfile

TOOLS = Path(__file__).resolve().parent
SUPPORT = TOOLS / 'host'
BUILD = TOOLS.parent / 'build'
PINS = json.loads((SUPPORT / 'pins.json').read_text(encoding='utf-8'))
TAG = PINS['tag']
REPO = 'SunshineStream/Sunshine'
SOURCE = f'SunshineSrc-{TAG}.tar.gz'


def sha256_file(path):
    digest = hashlib.sha256()
    with path.open('rb') as stream:
        for block in iter(lambda: stream.read(1 << 20), b''):
            digest.update(block)
    return digest.hexdigest()


def fetch(args, name, url, expected, *, asset=False):
    path = args.cache.resolve() / name
    path.parent.mkdir(parents=True, exist_ok=True)
    candidate = path
    try:
        if not path.is_file():
            if args.offline:
                raise RuntimeError(f'Missing cached artifact: {path}')
            print(f'Downloading {name}', flush=True)
            request = urllib.request.Request(url, headers={
                'Accept': 'application/octet-stream' if asset else 'application/gzip',
                'User-Agent': 'SM-Remote-host-stage',
            })
            with tempfile.NamedTemporaryFile(dir=path.parent, delete=False) as tmp:
                candidate = Path(tmp.name)
                with urllib.request.urlopen(request, timeout=90) as response:
                    shutil.copyfileobj(response, tmp)
        if sha256_file(candidate) != expected:
            raise RuntimeError(f'SHA-256 mismatch for {name}. Remove the invalid cache entry and retry.')
        if candidate != path:
            candidate.replace(path)
        return path
    finally:
        if candidate != path:
            candidate.unlink(missing_ok=True)


def fetch_asset(args, key):
    name, asset_id, digest = PINS['assets'][key]
    try:
        url = f'https://api.github.com/repos/{REPO}/releases/assets/{asset_id}'
        return fetch(args, name, url, digest, asset=True)
    except OSError:
        if args.offline:
            raise
        # Public CDN requests sometimes fail when redirected by the REST API.
        url = f'https://github.com/{REPO}/releases/download/{TAG}/{name}'
        return fetch(args, name, url, digest, asset=True)


def run(*argv, cwd):
    cmd = [str(x) for x in argv]
    if os.environ.get('GITHUB_ACTIONS') == 'true':
        tail = deque(maxlen=10)
        with subprocess.Popen(cmd, cwd=cwd, stdout=subprocess.PIPE,
                              stderr=subprocess.STDOUT, text=True, errors='replace') as process:
            for line in process.stdout:
                print(line, end='', flush=True)
                if line.strip():
                    tail.append(line.strip())
            code = process.wait()
        if code:
            print(f'::error::Command failed ({code}): {cmd[0]} :: {" | ".join(tail)[:1500]}', flush=True)
            raise subprocess.CalledProcessError(code, cmd)
        return
    subprocess.run(cmd, cwd=cwd, check=True)


def build_kms_installer(work, stage):
    # File capabilities put the loader in secure mode. Reserve room for the
    # absolute, root-owned library path without shipping a second ELF image.
    host = stage / 'usr/bin/sunshine'
    runpath = '$ORIGIN/../lib'.ljust(80, '/')
    run('patchelf', '--set-rpath', runpath, host, cwd=work)
    with host.open('rb') as binary, mmap.mmap(binary.fileno(), 0, access=mmap.ACCESS_READ) as image:
        offset = image.find(runpath.encode() + b'\0')
        if offset < 0 or image.rfind(runpath.encode() + b'\0') != offset:
            raise RuntimeError('Cannot locate the private Sunshine library path')

    # These names, lengths and digests come only from the verified release.
    # The privileged installer never unpacks an archive or accepts input paths.
    files = []
    for path in sorted((stage / 'usr').rglob('*')):
        if path.is_symlink() or not (path.is_dir() or path.is_file()):
            raise RuntimeError(f'Unexpected Sunshine file type: {path}')
        if path.is_file():
            name = json.dumps(path.relative_to(stage).as_posix())
            files.append(f'    {{{name}, {path.stat().st_size}, "{sha256_file(path)}"}},\n')
    entries = ''.join(files)
    version = hashlib.sha256(entries.encode()).hexdigest()
    (work / 'kms_files.h').write_text(
        f'constexpr auto library_offset = {offset};\n'
        f'constexpr auto library_capacity = {len(runpath)};\n'
        f'constexpr auto version = "{version}";\n'
        'constexpr Component components[] = {\n' + entries + '};\n', encoding='utf-8')
    flags = subprocess.check_output(['pkg-config', '--cflags', '--libs', 'glib-2.0'], text=True).split()
    run(os.environ.get('CXX', 'c++'), '-std=c++17', '-O2', '-Wall', '-Wextra', '-Werror',
        '-I', work, SUPPORT / 'kms_linux.cpp', '-o', stage / 'sm-kms', *flags, '-lcap', '-lacl', cwd=work)


def stage_linux(package, work, stage, licenses):
    image = work / 'Sunshine.AppImage'
    shutil.copyfile(package, image)
    image.chmod(0o700)
    run(image, '--appimage-extract', cwd=work)
    prefix = work / 'squashfs-root' / 'usr'
    shutil.move(prefix, stage / 'usr')
    share = stage / 'usr/share'
    if (share / 'doc').is_dir():
        shutil.move(share / 'doc', licenses / 'upstream-linux')
    for folder in ('applications', 'metainfo', 'sunshine/systemd', 'sunshine/modules-load.d'):
        path = share / folder
        if path.is_dir():
            shutil.rmtree(path)
    build_kms_installer(work, stage)
    run(os.environ.get('CC', 'cc'), '-std=c99', '-O2', '-Wall', '-Wextra',
        SUPPORT / 'supervise_posix.c', '-o', stage / 'sm-host-supervisor', cwd=work)
    flags = subprocess.check_output(['pkg-config', '--cflags', '--libs', 'glib-2.0',
                                     'x11', 'xrandr', 'lcms2'], text=True).split()
    run(os.environ.get('CXX', 'c++'), '-std=c++17', '-O2', '-Wall', '-Wextra',
        SUPPORT / 'privacy_linux.cpp', '-o', stage / 'sm-privacy', *flags, cwd=work)


def stage_windows(package, work, stage, arch):
    target = os.environ.get('VSCMD_ARG_TGT_ARCH', '').lower()
    if target != arch:
        raise RuntimeError(f'Open a Visual Studio {arch} Native Tools prompt before staging Windows.')
    with zipfile.ZipFile(package) as archive:
        for entry in archive.infolist():
            path = Path(entry.filename)
            if path.parts[:1] != ('Sunshine',) or len(path.parts) < 2:
                continue
            if path.parts[1] in ('sunshine.exe', 'zlib1.dll', 'assets'):
                archive.extract(entry, work)
    for source in (work / 'Sunshine').iterdir():
        shutil.move(source, stage / source.name)
    run('cl.exe', '/nologo', '/O2', '/MT', SUPPORT / 'supervise_windows.c',
        f'/Fe:{stage / "sm-host-supervisor.exe"}', 'user32.lib', cwd=work)
    run('cl.exe', '/nologo', '/O2', '/MT', SUPPORT / 'privacy_windows.c',
        f'/Fe:{stage / "sm-privacy.exe"}', 'user32.lib', 'gdi32.lib', cwd=work)


def stage_mac(package, work, stage):
    mount = work / 'mount'
    mount.mkdir()
    run('hdiutil', 'attach', '-readonly', '-nobrowse', '-mountpoint', mount, package, cwd=work)
    dest = stage / 'Sunshine-arm64.app'
    try:
        run('/usr/bin/ditto', mount / 'Sunshine.app', dest, cwd=work)
    finally:
        run('hdiutil', 'detach', mount, cwd=work)
    run('/usr/bin/codesign', '--verify', '--deep', '--strict', dest, cwd=work)
    run('xcrun', 'clang', '-arch', 'arm64', '-mmacosx-version-min=11.0',
        '-std=c99', '-O2', '-Wall', '-Wextra', SUPPORT / 'supervise_posix.c',
        '-o', stage / 'sm-host-supervisor', cwd=work)
    run('xcrun', 'clang', '-arch', 'arm64', '-mmacosx-version-min=11.0',
        '-std=c99', '-O2', '-Wall', '-Wextra', SUPPORT / 'privacy_mac.c',
        '-framework', 'CoreGraphics', '-o', stage / 'sm-privacy', cwd=work)


def stage_notices(args, licenses):
    commit = PINS['commit']
    source = fetch(args, SOURCE, f'https://codeload.github.com/{REPO}/tar.gz/{commit}', PINS['source_sha256'])
    shutil.copy2(source, licenses)
    with tarfile.open(source) as archive:
        member = next(item for item in archive if item.name == f'Sunshine-{commit}/LICENSE')
        with archive.extractfile(member) as license_data:
            (licenses / 'COPYING').write_bytes(license_data.read())
    for path in ('NOTICE', 'pins.json', 'source-submodules.txt'):
        shutil.copy2(SUPPORT / path, licenses)


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--cache', type=Path, default=BUILD / 'host-downloads')
    parser.add_argument('--arch', choices=('x64', 'arm64'), help='Target architecture (macOS: arm64 only)')
    parser.add_argument('--offline', action='store_true', help='use only verified downloads already in the cache')
    args = parser.parse_args()
    system = platform.system()
    native = {'amd64': 'x64', 'x86_64': 'x64', 'arm64': 'arm64', 'aarch64': 'arm64'}.get(platform.machine().lower())
    if not native or system not in ('Linux', 'Windows', 'Darwin'):
        parser.error(f'Unsupported build host: {system} {platform.machine()}')
    if args.arch and system == 'Linux':
        parser.error('Linux uses the native target')
    if system == 'Darwin':
        if args.arch == 'x64':
            parser.error('macOS only supports arm64')
        key = 'macos-arm64'
    else:
        arch = args.arch or native
        key = f'{system.lower()}-{arch}'
    package = fetch_asset(args, key)

    root = BUILD / 'host-runtime'
    root.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        work = Path(tmp)
        stage = work / 'stage'
        licenses = stage / 'licenses'
        licenses.mkdir(parents=True)
        stage_notices(args, licenses)
        if system == 'Linux':
            stage_linux(package, work, stage, licenses)
        elif system == 'Windows':
            stage_windows(package, work, stage, arch)
        else:
            stage_mac(package, work, stage)
        target = root / key
        previous = work / 'previous'
        if target.exists():
            target.rename(previous)
        try:
            stage.rename(target)
        except OSError:
            if previous.exists():
                previous.rename(target)
            raise
    print(f'Staged {target}')


if __name__ == '__main__':
    try:
        main()
    except (OSError, RuntimeError, subprocess.CalledProcessError) as error:
        if os.environ.get('GITHUB_ACTIONS') == 'true':
            print(f'::error::Host staging failed: {error}', flush=True)
        sys.exit(str(error))
