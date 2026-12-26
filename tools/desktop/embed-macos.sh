#!/bin/sh
set -eu
stage="$PROJECT_DIR/../build/desktop-runtime/macos-arm64"
host_stage="$PROJECT_DIR/../build/host-runtime/macos-arm64"
bundle="$TARGET_BUILD_DIR/$CONTENTS_FOLDER_PATH"
if [ ! -x "$stage/Moonlight.app/Contents/MacOS/Moonlight" ] || [ ! -f "$stage/licenses/MoonlightSrc-6.2.0.tar.gz" ]; then
    echo 'error: Run python3 tools/desktop_stage.py before building for macOS.' >&2
    exit 1
fi
if [ ! -x "$host_stage/sm-host-supervisor" ] ||
   [ ! -x "$host_stage/sm-privacy" ] ||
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
if [ ! -x "$host_stage/Sunshine-arm64.app/Contents/MacOS/Sunshine" ]; then
    echo 'error: Missing Sunshine-arm64.app. Run python3 tools/host_stage.py before building for macOS.' >&2
    exit 1
fi
/usr/bin/ditto "$host_stage/Sunshine-arm64.app" "$bundle/Helpers/Sunshine-arm64.app"
/usr/bin/codesign --verify --deep --strict "$bundle/Helpers/Sunshine-arm64.app"
/usr/bin/ditto "$host_stage/licenses" "$bundle/Resources/HostRuntimeLicenses"
identity="${EXPANDED_CODE_SIGN_IDENTITY:--}"
for helper in sm-host-supervisor sm-privacy; do
    /usr/bin/ditto "$host_stage/$helper" "$bundle/Helpers/$helper"
    if [ "$identity" = "-" ]; then
        /usr/bin/codesign --force --sign - "$bundle/Helpers/$helper"
    else
        /usr/bin/codesign --force --options runtime --sign "$identity" "$bundle/Helpers/$helper"
    fi
done
