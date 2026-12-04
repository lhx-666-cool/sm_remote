#!/usr/bin/env python3
"""Package the native Flutter Linux bundle as a relocatable AppImage."""

import argparse
import os
from pathlib import Path
import platform
import shutil
import subprocess
import tempfile

from desktop_stage import BUILD, fetch

ROOT = Path(__file__).resolve().parent.parent
ARCHES = {'x86_64': ('x64', 'x86_64'), 'aarch64': ('arm64', 'aarch64')}
DESKTOP_ENTRY = '''[Desktop Entry]
Type=Application
Name=SM Remote
Exec=sm_remote
Icon=sm_remote
Categories=Network;RemoteAccess;
Terminal=false
'''
APP_RUN = '#!/bin/sh\nexec "$(dirname "$0")/sm_remote" "$@"\n'


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--cache', type=Path, default=BUILD / 'desktop-downloads')
    parser.add_argument('--offline', action='store_true')
    args = parser.parse_args()
    arch, appimage_arch = ARCHES[platform.machine().lower()]
    bundle = BUILD / 'linux' / arch / 'release/bundle'
    if not (bundle / 'sm_remote').is_file():
        parser.error(f'Missing Linux bundle: {bundle}')
    tool = fetch(f'appimagetool-{appimage_arch}.AppImage', args)
    tool.chmod(0o755)

    with tempfile.TemporaryDirectory(dir=BUILD) as temp:
        work = Path(temp)
        appdir = work / 'SM-Remote.AppDir'
        # The temporary AppDir and bundle share a filesystem. Appimagetool only
        # reads the bundle's files, so hardlinks avoid copying the native runtimes.
        shutil.copytree(bundle, appdir, copy_function=os.link, symlinks=True)
        (appdir / 'AppRun').write_text(APP_RUN)
        (appdir / 'AppRun').chmod(0o755)
        (appdir / 'sm_remote.desktop').write_text(DESKTOP_ENTRY)
        shutil.copy2(ROOT / 'assets/sm_remote.svg', appdir / 'sm_remote.svg')

        extract = work / 'tool'
        extract.mkdir()
        subprocess.run([str(tool), '--appimage-extract'], cwd=extract,
                       stdout=subprocess.DEVNULL, check=True)
        output = work / f'sm_remote-linux-{arch}.AppImage'
        subprocess.run([str(extract / 'squashfs-root/AppRun'), str(appdir), str(output)],
                       cwd=work, env={**os.environ, 'ARCH': appimage_arch}, check=True)
        target = ROOT / output.name
        output.replace(target)
    print(f'Packaged {target}')


if __name__ == '__main__':
    main()
