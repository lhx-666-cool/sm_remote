#!/usr/bin/env bash
# Run from any directory. Existing verified checkouts can be prepared offline.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
moonlight="$root/android/.moonlight"
shield="$root/android/.shield"
patch="$root/tool/android_moonlight.patch"

checkout() {
    local dir=$1 url=$2 revision=$3
    if [[ ! -e "$dir" ]]; then
        git init -q "$dir"
        git -C "$dir" remote add origin "$url"
    fi
    if [[ "$(git -C "$dir" remote get-url origin)" != "$url" ]]; then
        echo "Unexpected source repository in $dir" >&2
        exit 1
    fi
    if ! git -C "$dir" rev-parse -q --verify HEAD >/dev/null; then
        git -C "$dir" fetch --depth 1 origin "$revision"
        git -C "$dir" checkout -q --detach "$revision"
    fi
    if [[ "$(git -C "$dir" rev-parse HEAD)" != "$revision" ]]; then
        echo "Expected $revision in $dir. Move the existing checkout aside and run again." >&2
        exit 1
    fi
}

checkout "$moonlight" https://github.com/moonlight-stream/moonlight-android.git b48494cb96bff23d8886c4775cc4f39a1075495d
checkout "$shield" https://github.com/cgutman/ShieldControllerExtensions.git 48356a2263839949fdfdf0795b3d8cc38edeef9b
# All recursive pins (moonlight-common-c, ENet and nanors) come from gitlinks.
git -C "$moonlight" submodule update --init --recursive --depth 1
git -C "$moonlight" submodule foreach --quiet --recursive 'test -z "$(git status --porcelain)"'
if [[ -n "$(git -C "$shield" status --porcelain)" ]]; then
    echo "Unexpected changes in $shield" >&2
    exit 1
fi
moonlight_diff() {
    git -C "$moonlight" -c core.autocrlf=false diff --no-color --no-ext-diff --full-index HEAD
}

# Only replace a checkout whose full diff matches a shipped patch.
previous_patches=(
    dad66e8b330fecc12d3506c84f52085889d80237e54b389a187cdd4bbef1907d
    ab6c951e4ba78c4fd8d856b482bb863add7fd2b135617c7ee8e1a12853ad4871
    b5cbaf8d18b62eb7c038050877a690425c09833b11c91c4e2aa66f39b0021877
    01bf437d72f5f8b142c3f5bbec75d77ffd57476968d5a4bbd17c04f48a7701f5
    2ddd9fbb422a4e80d003454d7f4f6241a6a00ed2d9f0d1a4659b6f7f5d78215b
    46b8491894a0150f3c243a23e2f94084f0f0d200e8a9c212f5918740ca73fb0c
    da3cbadc4570504e7be2378c6d6cd37b37217fe44cf411ca60c1fd3f2b80dd9b
)
if [[ -n "$(git -C "$moonlight" ls-files --others --exclude-standard -- ':!.nnremote-prepared' ':!.smremote-prepared')" ]]; then
    echo "Unexpected untracked sources in $moonlight" >&2
    exit 1
fi
local_patch=$(moonlight_diff | sha256sum | cut -d ' ' -f 1)
for previous_patch in "${previous_patches[@]}"; do
    if [[ "$local_patch" == "$previous_patch" ]]; then
        moonlight_diff | git -C "$moonlight" apply --reverse
        break
    fi
done

if git -C "$moonlight" diff --quiet HEAD; then
    git -C "$moonlight" apply "$patch"
fi
# Refuse unrelated edits, including edits to an already patched file.
if ! moonlight_diff | cmp -s "$patch" -; then
    echo "Moonlight changes differ from tool/android_moonlight.patch. Move $moonlight aside and rerun." >&2
    exit 1
fi
rm -f "$moonlight/.nnremote-prepared"
touch "$moonlight/.smremote-prepared"
printf 'Prepared Moonlight Android v12.2 and ShieldControllerExtensions 1.0.1.\n'
