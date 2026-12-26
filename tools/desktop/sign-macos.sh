#!/usr/bin/env bash
# Run after Xcode has assembled the app. Keep the upstream Sunshine signature
# and the existing Flutter framework signatures intact.
set -euo pipefail
app=${1:?Expected the path to sm_remote.app}
identity=${2:?Expected a code signing certificate fingerprint}
if [[ ! $identity =~ ^[[:xdigit:]]{40}$ ]]; then
    echo 'Invalid macOS signing certificate fingerprint' >&2
    exit 1
fi

sign_component() {
    local path=$1 identifier=$2 requirement
    requirement="identifier \"$identifier\" and certificate leaf = H\"$identity\""
    /usr/bin/codesign --force --sign "$identity" --timestamp=none \
        --identifier "$identifier" --requirements "=designated => $requirement" \
        --preserve-metadata=entitlements "$path"
    /usr/bin/codesign --verify --strict -R="${requirement}" "$path"
}

bundle_id=dev.smremote.smRemote
for helper in sm-host-supervisor sm-privacy; do
    sign_component "$app/Contents/Helpers/$helper" "$bundle_id.$helper"
done
sign_component "$app" "$bundle_id"
