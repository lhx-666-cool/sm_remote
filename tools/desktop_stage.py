#!/usr/bin/env python3
"""Prepare the bundled Moonlight-Qt 6.2.0 helper, then run flutter build <platform>.

Requires Python 3.9+, Git, a C++17 compiler and a native Qt 6 SDK with qmake.
Linux: install upstream's Qt Quick Controls, SVG, OpenSSL, SDL2/SDL2_ttf,
Opus, FFmpeg, EGL, X11 and Wayland dev packages and Qt platform/TLS plugins.
Build on the oldest distro you support (the bundle retains its glibc/GPU ABI).
macOS: universal Qt 6.11+, Xcode, macdeployqt. Set NN_MAC_SIGN_IDENTITY for
Developer ID distribution. Otherwise the nested bundle is signed ad hoc.
Windows: use the target VS 2022+ Native Tools prompt, with matching MSVC Qt
6.12 bin (qmake, windeployqt) on PATH. For cross-ARM64, use Qt's target
qmake.bat and put the host windeployqt on PATH. Install the MSVC CRT redist.

Outputs build/desktop-runtime/<platform>-<arch>. macOS defaults to universal.
Builds never download at app runtime. Re-run after flutter clean.
"""
import argparse
from collections import deque
import hashlib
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
SUPPORT = TOOLS / 'desktop'
BUILD = TOOLS.parent / 'build'
SOURCE = 'MoonlightSrc-6.2.0.tar.gz'
SOURCE_REPO = 'moonlight-stream/moonlight-qt'
DEPS_REPO = 'moonlight-stream/moonlight-qt-deps'
DEPLOY_REPO = 'linuxdeploy/linuxdeploy'
PINS = {
    SOURCE: (SOURCE_REPO, 'v6.2.0', '217afac54e4f8734f3d97b32cb8c8b46b677e87f25b77c945343dd06f359e189'),
    'macOS-universal.zip': (DEPS_REPO, 'v19', '39fab7c95f5d513a6eb3bb19c66f1ae66bbf41dfe4118f82fabe3b46cc502d17'),
    'Windows-x64.zip': (DEPS_REPO, 'v19', '65ff1bd439222e1e2750054f960dcd6fac46190027da16db7403e345c295f10f'),
    'Windows-ARM64.zip': (DEPS_REPO, 'v19', 'ac606be421c8bf14e94128ea2116d3257a425c3d6fa102cd92bbd017f56647e2'),
    'linuxdeploy-x86_64.AppImage': (DEPLOY_REPO, '1-alpha-20251107-1', 'c20cd71e3a4e3b80c3483cef793cda3f4e990aca14014d23c544ca3ce1270b4d'),
    'linuxdeploy-aarch64.AppImage': (DEPLOY_REPO, '1-alpha-20251107-1', '620095110d693282b8ebeb244a95b5e911cf8f65f76c88b4b47d16ae6346fcff'),
    'appimagetool-x86_64.AppImage': ('AppImage/appimagetool', '1.9.1', 'ed4ce84f0d9caff66f50bcca6ff6f35aae54ce8135408b3fa33abfc3cb384eb0'),
    'appimagetool-aarch64.AppImage': ('AppImage/appimagetool', '1.9.1', 'f0837e7448a0c1e4e650a93bb3e85802546e60654ef287576f46c71c126a9158'),
}


def fetch(name, args):
    repo, tag, digest = PINS[name]
    dest = args.cache.resolve() / name
    dest.parent.mkdir(parents=True, exist_ok=True)
    candidate = dest
    try:
        if not dest.is_file():
            if args.offline:
                sys.exit(f'Missing cached artifact: {dest}')
            with tempfile.NamedTemporaryFile(dir=dest.parent, delete=False) as tmp:
                candidate = Path(tmp.name)
                url = f'https://github.com/{repo}/releases/download/{tag}/{name}'
                print(f'Downloading {url}', flush=True)
                with urllib.request.urlopen(url, timeout=90) as response:
                    shutil.copyfileobj(response, tmp)
        h = hashlib.sha256()
        with candidate.open('rb') as data:
            for block in iter(lambda: data.read(1 << 20), b''):
                h.update(block)
        if h.hexdigest() != digest:
            sys.exit(f'SHA-256 mismatch for {name}. Remove the invalid cache entry and retry.')
        if candidate != dest:
            candidate.replace(dest)
        return dest
    finally:
        if candidate != dest:
            candidate.unlink(missing_ok=True)


def run(*cmd, cwd, **kwargs):
    cmd_args = [str(x) for x in cmd]
    if os.environ.get('GITHUB_ACTIONS') == 'true' and not any(k in kwargs for k in ('stdout', 'stderr')):
        print(f'[desktop_stage] $ {" ".join(cmd_args)}', flush=True)
        tail = deque(maxlen=25)
        proc = subprocess.Popen(
            cmd_args,
            cwd=cwd,
            stdout=subprocess.PIPE,
            stderr=subprocess.STDOUT,
            text=True,
            errors='replace',
            env=kwargs.get('env'),
        )
        assert proc.stdout is not None
        for line in proc.stdout:
            sys.stdout.write(line)
            stripped = line.strip()
            if stripped:
                tail.append(stripped)
        code = proc.wait()
        if code != 0:
            summary = ' | '.join(list(tail)[-10:])[:1500]
            print(f'::error::Command failed ({code}): {cmd_args[0]} :: {summary}', flush=True)
            raise subprocess.CalledProcessError(code, cmd_args)
        return subprocess.CompletedProcess(cmd_args, code)
    return subprocess.run(cmd_args, cwd=cwd, check=True, **kwargs)


def qt_path(qmake, key):
    return Path(subprocess.check_output([qmake, '-query', key], text=True).strip())


def build_linux(src, obj, out, qmake, args):
    run('pkg-config', '--exists', 'libavcodec', 'libavutil', 'libswscale', cwd=obj)
    # Disable optional Vulkan support if the build host has a runtime-only SDK.
    # FFmpeg, OpenGL, VAAPI and VDPAU remain available on those builders.
    vulkan = subprocess.run(['pkg-config', '--variable=includedir', 'vulkan'],
                            capture_output=True, text=True)
    headers = Path(vulkan.stdout.strip()) / 'vulkan/vulkan.h'
    flags = [] if vulkan.returncode == 0 and headers.is_file() else ['CONFIG+=disable-libplacebo']
    run(qmake, src / 'moonlight-qt.pro', *flags, cwd=obj)
    run('make', '-j' + str(args.jobs), 'release', cwd=obj)
    arch = platform.machine().lower()
    appimage = fetch('linuxdeploy-' + arch + '.AppImage', args)
    appimage.chmod(0o755)
    run(appimage, '--appimage-extract', cwd=obj, stdout=subprocess.DEVNULL)
    deploy = obj / 'squashfs-root/AppRun'
    plugins = qt_path(qmake, 'QT_INSTALL_PLUGINS')
    plugin_root = out / 'usr/plugins'
    for pattern in ('platforms/*xcb.so', 'platforms/*wayland*.so', 'tls/*openssl*.so',
                    'xcbglintegrations/*.so', 'wayland-*-client/*.so', 'wayland-shell-integration/*.so'):
        for lib in plugins.glob(pattern):
            dest = plugin_root / lib.parent.name
            dest.mkdir(parents=True, exist_ok=True)
            shutil.copy2(lib, dest)
    if not (plugin_root / 'platforms/libqxcb.so').is_file():
        sys.exit('Install the Qt XCB platform plugin before staging')
    qpa = qt_path(qmake, 'QT_INSTALL_LIBS') / 'libQt6XcbQpa.so.6'
    if not qpa.is_file():
        sys.exit('Install the Qt XCB platform support library before staging')
    libs = ['-l', qpa]
    # sdl2-compat dlopens SDL3 so the ELF dependency scanner cannot see it.
    if subprocess.run(['pkg-config', '--exists', 'sdl3']).returncode == 0:
        sdl3 = subprocess.check_output(['pkg-config', '--variable=libdir', 'sdl3'], text=True).strip()
        libs.extend(['-l', Path(sdl3) / 'libSDL3.so.0'])
    deployment = run(deploy, '--appdir', out, '-e', obj / 'app/moonlight', *libs,
        '-d', src / 'app/deploy/linux/com.moonlight_stream.Moonlight.desktop',
        '-i', src / 'app/res/moonlight.svg', '--deploy-deps-only', plugin_root,
        cwd=obj, env={**os.environ, 'NO_STRIP': '1'}, stdout=subprocess.PIPE, text=True)
    if not (out / 'usr/lib/libQt6XcbQpa.so.6').is_file():
        sys.exit('Qt XCB platform support library was not bundled')
    # linuxdeploy leaves Qt plugins pointing one directory above usr/lib.
    # Without this, the loader picks the host's incompatible Qt libraries.
    for plugin in plugin_root.rglob('*.so'):
        run('patchelf', '--set-rpath', '$ORIGIN:$ORIGIN/../../lib', plugin, cwd=obj)
    packaged = [Path(line.removeprefix('Deploying shared library ').strip())
                for line in deployment.stdout.splitlines() if line.startswith('Deploying shared library ')]
    packaged.extend(plugins / p.relative_to(plugin_root) for p in plugin_root.rglob('*.so'))
    linux_notices(out, packaged)
    (out / 'usr/bin/qt.conf').write_text('[Paths]\nPrefix=..\nPlugins=plugins\n')
    # Ship a private libexec tree, without an extra desktop launcher or icon.
    for file in out.iterdir():
        if file.is_symlink() or file.is_file():
            file.unlink()


def linux_notices(out, libraries):
    # Distro FFmpeg codecs and Qt plugins can have additional dependencies.
    dest = out / 'licenses/distribution'
    dest.mkdir(parents=True)
    paths = sorted({str(lib.resolve()) for lib in libraries})
    (dest / 'libraries.txt').write_text('\n'.join(paths) + '\n')
    if shutil.which('pacman'):
        owners = subprocess.run(['pacman', '-Qoq', *paths], capture_output=True, text=True)
        packages = set(owners.stdout.splitlines())
        for package in packages:
            directory = Path('/usr/share/licenses') / package
            if directory.is_dir():
                shutil.copytree(directory, dest / package, ignore_dangling_symlinks=True)
        if packages:
            (dest / 'packages.txt').write_bytes(subprocess.check_output(['pacman', '-Qi', *sorted(packages)]))
        shared = Path('/usr/share/licenses/spdx')
    elif shutil.which('dpkg-query'):
        # Debian's package database may retain /lib paths after the /usr merge.
        aliases = [p[4:] for p in paths if p.startswith('/usr/lib/')]
        owners = subprocess.run(['dpkg-query', '-S', *paths, *aliases], capture_output=True, text=True)
        packages = {line.split(': ', 1)[0].split(':')[0] for line in owners.stdout.splitlines()}
        for package in packages:
            copyright_file = Path('/usr/share/doc') / package / 'copyright'
            if copyright_file.is_file():
                shutil.copy2(copyright_file, dest / (package + '.copyright'))
        shared = Path('/usr/share/common-licenses')
    else:
        return
    if shared.is_dir():
        shutil.copytree(shared, dest / 'common')


def build_mac(src, obj, out, qmake, args):
    deps = src / 'libs/mac'
    deps.mkdir(parents=True)
    run('/usr/bin/ditto', '-x', '-k', fetch('macOS-universal.zip', args), deps, cwd=src)
    archs = {'x64': ('x86_64',), 'arm64': ('arm64',), 'universal': ('x86_64', 'arm64')}[args.arch]
    run(qmake, src / 'moonlight-qt.pro', 'QMAKE_APPLE_DEVICE_ARCHS=' + ' '.join(archs), cwd=obj)
    run('make', '-j' + str(args.jobs), 'release', cwd=obj)
    built = obj / 'app/Moonlight.app'
    run('/usr/libexec/PlistBuddy', '-c', 'Set :CFBundleIdentifier dev.smremote.DesktopSession', built / 'Contents/Info.plist', cwd=obj)
    qt_bins = qt_path(qmake, 'QT_INSTALL_BINS')
    macdeployqt = qt_bins / 'macdeployqt'
    run(macdeployqt if macdeployqt.is_file() else 'macdeployqt',
        built, '-qmldir=' + str(src / 'app/gui'), '-appstore-compliant', cwd=obj)
    for dsym in list(built.rglob('*.dSYM')):
        shutil.rmtree(dsym, ignore_errors=True)
    # Qt and the prebuilt dependencies ship universal libraries. Thin before signing.
    app = out / 'Moonlight.app'
    thin = ('--arch', archs[0]) if len(archs) == 1 else ()
    run('/usr/bin/ditto', *thin, built, app, cwd=obj)
    run('lipo', app / 'Contents/MacOS/Moonlight', '-verify_arch', *archs, cwd=obj)
    identity = os.environ.get('SM_MAC_SIGN_IDENTITY') or os.environ.get('NN_MAC_SIGN_IDENTITY')
    if identity:
        run('codesign', '--force', '--deep', '--options', 'runtime', '--timestamp', '--sign', identity, app, cwd=obj)
    else:
        run('codesign', '--force', '--deep', '--sign', '-', app, cwd=obj)
    run('codesign', '--verify', '--deep', '--strict', app, cwd=obj)


def build_windows(src, obj, out, qmake, args):
    arch = args.arch
    name = 'Windows-' + ('ARM64' if arch == 'arm64' else 'x64') + '.zip'
    with zipfile.ZipFile(fetch(name, args)) as archive:
        archive.extractall(src / 'libs/windows')
    run(qmake, src / 'moonlight-qt.pro', cwd=obj)
    run(shutil.which('jom') or 'nmake', 'release', cwd=obj)
    exe = out / 'Moonlight.exe'
    shutil.copy2(obj / 'app/release/Moonlight.exe', exe)
    shutil.copy2(obj / 'AntiHooking/release/AntiHooking.dll', out)
    for dll in (src / 'libs/windows/lib' / arch).glob('*.dll'):
        shutil.copy2(dll, out)
    qt_bins = qt_path(qmake, 'QT_INSTALL_BINS')
    windeployqt = qt_bins / 'windeployqt.exe'
    cross = qt_bins / 'host-qtpaths.bat'
    options = ['--qtpaths', cross] if cross.is_file() else []
    run(windeployqt if windeployqt.is_file() else 'windeployqt',
        '--release', '--no-compiler-runtime', '--no-ffmpeg',
        '--no-system-d3d-compiler', '--no-system-dxc-compiler',
        '--qmldir', src / 'app/gui', *options, exe, cwd=obj)
    # Visual Studio redists often deploy as an installer. Stage the app-local CRT.
    vc = os.environ.get('VCToolsRedistDir')
    if vc:
        for dll in (Path(vc) / arch).glob('Microsoft.VC*.CRT/*.dll'):
            shutil.copy2(dll, out)
    if not (out / 'vcruntime140.dll').is_file():
        sys.exit('MSVC app-local runtime missing. Run in a VS Native Tools prompt with the CRT redist installed.')


def notices(src, out, source):
    dest = out / 'licenses'
    shutil.copytree(SUPPORT / 'licenses', dest / 'dependencies')
    for file in src.rglob('*'):
        if file.is_file() and file.name.lower().startswith(('license', 'copying', 'copyright')):
            target = dest / 'upstream' / file.relative_to(src)
            target.parent.mkdir(parents=True, exist_ok=True)
            shutil.copy2(file, target)
    # Exact helper source and modifications travel with the binary.
    for file in (source, SUPPORT / 'private_cli.h', SUPPORT / 'desktop_toolbar.h', SUPPORT / 'session_tool.h',
                 SUPPORT / 'moonlight.patch', SUPPORT / 'COPYING', Path(__file__)):
        shutil.copy2(file, dest)
    shutil.copy2(SUPPORT / 'NOTICE', dest)


def find_qmake(explicit):
    if explicit:
        return explicit
    found = shutil.which('qmake6') or shutil.which('qmake')
    if found:
        return found
    for env_key in ('QT_ROOT_DIR', 'Qt6_DIR', 'Qt5_DIR'):
        base = os.environ.get(env_key)
        if not base:
            continue
        root = Path(base)
        for candidate in (
            root / 'bin/qmake6',
            root / 'bin/qmake',
            root / 'bin/qmake.exe',
            root / '../../../bin/qmake.exe',
            root / '../../../bin/qmake',
        ):
            resolved = candidate.resolve()
            if resolved.is_file():
                return str(resolved)
    return None


def main():
    parser = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    parser.add_argument('--cache', type=Path, default=BUILD / 'desktop-downloads')
    parser.add_argument('--offline', action='store_true', help='require verified artifacts in --cache')
    parser.add_argument('--jobs', type=int, default=min(os.cpu_count() or 2, 8))
    parser.add_argument('--qmake', help='path to target Qt qmake')
    parser.add_argument('--arch', choices=['x64', 'arm64'], help='Windows target or single macOS architecture')
    args = parser.parse_args()
    system = platform.system()
    machine = platform.machine().lower()
    native_arch = {'amd64': 'x64', 'x86_64': 'x64', 'arm64': 'arm64', 'aarch64': 'arm64'}.get(machine)
    if not native_arch or system not in ('Linux', 'Darwin', 'Windows'):
        parser.error(f'Unsupported build host: {system} {machine}')
    if system == 'Linux' and args.arch and args.arch != native_arch:
        parser.error('Use a native Linux builder.')
    if system == 'Darwin':
        args.arch = args.arch or 'universal'
        key = f'macos-{args.arch}'
    else:
        args.arch = args.arch or native_arch
        key = f'{system.lower()}-{args.arch}'
    qmake = find_qmake(args.qmake)
    if not qmake:
        parser.error('Qt 6 qmake missing')
    if args.jobs < 1:
        parser.error('--jobs must be positive')
    source = fetch(SOURCE, args)
    root = BUILD / 'desktop-runtime'
    root.mkdir(parents=True, exist_ok=True)
    # Use a fresh source/build tree every time. Never merge plugins across versions.
    with tempfile.TemporaryDirectory(dir=root) as tmp:
        src, obj, stage = [Path(tmp) / name for name in ('src', 'obj', 'stage')]
        for path in (src, obj, stage):
            path.mkdir()
        with tarfile.open(source) as tar:
            if hasattr(tarfile, 'data_filter'):
                tar.extractall(src, filter='data')
            else:
                tar.extractall(src)  # pinned SHA-256, ordinary files and directories only
        # --no-index alone still respects a surrounding worktree's prefix. Initialise
        # the extracted tree so git apply works even inside a repository subfolder.
        run('git', 'init', '-q', cwd=src)
        patch_lf = Path(tmp) / 'moonlight.patch'
        patch_lf.write_bytes((SUPPORT / 'moonlight.patch').read_bytes().replace(b'\r\n', b'\n'))
        run('git', 'apply', '--whitespace=nowarn', patch_lf, cwd=src)
        shutil.copy2(SUPPORT / 'private_cli.h', src / 'app')
        shutil.copy2(SUPPORT / 'desktop_toolbar.h', src / 'app')
        shutil.copy2(SUPPORT / 'session_tool.h', src / 'app')
        {'Linux': build_linux, 'Windows': build_windows, 'Darwin': build_mac}[system](src, obj, stage, qmake, args)
        notices(src, stage, source)
        target = root / key
        previous = Path(tmp) / 'previous'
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
    main()
