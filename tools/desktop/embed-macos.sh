#!/bin/sh
set -eu
stage="$PROJECT_DIR/../build/desktop-runtime/macos-universal"
host_stage="$PROJECT_DIR/../build/host-runtime/macos-universal"
bundle="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH"
if [ ! -x "$stage/Moonlight.app/Contents/MacOS/Moonlight" ] || [ ! -f "$stage/licenses/MoonlightSrc-6.2.0.tar.gz" ]; then
    echo 'error: Run python3 tools/desktop_stage.py before building for macOS.' >&2
    exit 1
fi
if [ ! -x "$host_stage/sm-host-supervisor" ] ||
   [ ! -x "$host_stage/Sunshine-x64.app/Contents/MacOS/Sunshine" ] ||
   [ ! -x "$host_stage/Sunshine-arm64.app/Contents/MacOS/Sunshine" ] ||
   [ ! -f "$host_stage/licenses/SunshineSrc-v2026.914.233613.tar.gz" ]; then
    echo 'error: Run python3 tools/host_stage.py before building for macOS.' >&2
    exit 1
fi
mkdir -p "$bundle/Helpers" "$bundle/Resources"
rm -rf "$bundle/Helpers/Moonlight.app" "$bundle/Resources/DesktopSessionLicenses"
/usr/bin/ditto "$stage/Moonlight.app" "$bundle/Helpers/Moonlight.app"
/usr/bin/ditto "$stage/licenses" "$bundle/Resources/DesktopSessionLicenses"
/usr/bin/codesign --verify --deep --strict "$bundle/Helpers/Moonlight.app"

rm -rf "$bundle/Helpers/Sunshine-x64.app" "$bundle/Helpers/Sunshine-arm64.app" \
    "$bundle/Resources/HostRuntimeLicenses"
for arch in x64 arm64; do
    /usr/bin/ditto "$host_stage/Sunshine-$arch.app" "$bundle/Helpers/Sunshine-$arch.app"
    /usr/bin/codesign --verify --deep --strict "$bundle/Helpers/Sunshine-$arch.app"
done
/usr/bin/ditto "$host_stage/sm-host-supervisor" "$bundle/Helpers/sm-host-supervisor"
/usr/bin/ditto "$host_stage/licenses" "$bundle/Resources/HostRuntimeLicenses"
identity="${EXPANDED_CODE_SIGN_IDENTITY:--}"
if [ "$identity" = "-" ]; then
    /usr/bin/codesign --force --sign - "$bundle/Helpers/sm-host-supervisor"
else
    /usr/bin/codesign --force --options runtime --sign "$identity" "$bundle/Helpers/sm-host-supervisor"
fi
