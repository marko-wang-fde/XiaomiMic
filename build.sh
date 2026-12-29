#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"
app="${1:-$PWD/build/小米麦.app}"
if [[ -e "$app" ]]; then echo "目标已存在，请指定新的构建路径" >&2; exit 1; fi
temp="$(mktemp -d "${TMPDIR:-/tmp}/xiaomimic.XXXXXXXX")"
swiftc -O -whole-module-optimization -swift-version 5 -target arm64-apple-macosx14.4 -module-cache-path "${SWIFT_MODULECACHE_PATH:-$temp/cache}" Sources/*.swift -o "$temp/XiaomiMic"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$temp/XiaomiMic" "$app/Contents/MacOS/"
cp Info.plist "$app/Contents/"
cp Resources/*.icns Resources/*.png LICENSE.md COPYRIGHT.md THIRD_PARTY_NOTICES.md "$app/Contents/Resources/"
cp -R Presets "$app/Contents/Resources/"
# The upstream product photo has separate rights. Keep it out of the published tree.
if [[ ! -f "$app/Contents/Resources/RC003-remote-photo.png" && "${OFFLINE:-0}" != 1 ]]; then
    source scripts/fetch.sh
    if fetch HD838A/remote-mic-app ff3b090467447999d0daf0728febfb5d84cf154e Resources/RC003-remote-photo.png \
        f2d1e558ba1d05a746c78442e0b2d7e4a4f8df50a282d6bff8b02aadda03878b "$temp/photo.png"; then
        cp "$temp/photo.png" "$app/Contents/Resources/RC003-remote-photo.png"
    else
        echo "未能获取原版遥控器图片，使用内置示意图。" >&2
    fi
fi
codesign --force --sign - --timestamp=none "$app"
codesign --verify --strict --verbose=2 "$app"
