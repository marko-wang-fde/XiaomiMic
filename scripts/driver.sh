#!/bin/bash
# Build a local installer only. No root commands or changes to Core Audio.
set -euo pipefail
cd "$(dirname "$0")/.."
root="$PWD"
source scripts/fetch.sh
out="${1:-$PWD/build/MiRemoteV2ch.pkg}"
[[ "$out" = /* ]] || out="$PWD/$out"
mkdir -p "$(dirname "$out")"
dir="$(mktemp -d "${TMPDIR:-/tmp}/xiaomimic-driver.XXXXXXXX")"
cd "$dir"
mkdir BlackHole
base=e2b22aaaba4e507a097131704bf96dabc004d9cf
fetch ExistentialAudio/BlackHole "$base" BlackHole/BlackHole.c 5194703e8923713d15159b951b8fe9a8be08e7c0fb7c05b17c8e865e4c2effb6 BlackHole/BlackHole.c
fetch ExistentialAudio/BlackHole "$base" BlackHole/BlackHole.plist 329be16034b1a58b05b8a1377759f1e4bf7fd410f886c5ef513bf667a99fd966 BlackHole/BlackHole.plist
fetch ExistentialAudio/BlackHole "$base" BlackHole/BlackHole.icns 4a708ae3b112c0bdf720cbba7df42e9f805b54df93b17e32d1b9db93045b7086 BlackHole/BlackHole.icns
fetch HD838A/remote-mic-app ff3b090467447999d0daf0728febfb5d84cf154e third_party/blackhole/blackhole-device-usb.patch 51dea42771bc432573433f76a0bfb140d9463db112d568f0192e97b5b7a2dc5f usb.patch
patch -s -p1 < usb.patch
echo 'bc070e03a438d57849719ee4f7193fea7f98ea401cd125aa9dbf813328c447be  BlackHole/BlackHole.c' | shasum -a 256 -c -
echo '04f3ad0799e219e26a74f8f971727897423e2f86205cef50c5dab826a6494784  BlackHole/BlackHole.plist' | shasum -a 256 -c -
bundle=payload/MiRemoteV2ch.driver
mkdir -p "$bundle/Contents/MacOS" "$bundle/Contents/Resources"
cp BlackHole/BlackHole.icns "$bundle/Contents/Resources/"
cp "$root/LICENSE.md" "$root/THIRD_PARTY_NOTICES.md" "$bundle/Contents/Resources/"
plist="$bundle/Contents/Info.plist"
cp BlackHole/BlackHole.plist "$plist"
plutil -replace CFBundleExecutable -string MiRemoteV2ch "$plist"
plutil -replace CFBundleName -string MiRemoteV2ch "$plist"
plutil -replace CFBundleIdentifier -string com.hd838a.MiRemoteV2ch "$plist"
plutil -replace CFBundleShortVersionString -string 0.7.1 "$plist"
plutil -insert SayAllNamingVariant -string legacy "$plist"
clang -O2 -target arm64-apple-macosx14.4 -bundle '-DkDriver_Name="MiRemoteV"' \
  '-DkPlugIn_BundleID="com.hd838a.MiRemoteV2ch"' -DkNumber_Of_Channels=2 \
  BlackHole/BlackHole.c -framework CoreAudio -framework CoreFoundation -framework Accelerate \
  -o "$bundle/Contents/MacOS/MiRemoteV2ch"
codesign --force --sign - --timestamp=none "$bundle"
codesign --verify --strict "$bundle"
pkgbuild --analyze --root payload components.plist
plutil -replace 0.BundleIsRelocatable -bool false components.plist
pkgbuild --root payload --component-plist components.plist --ownership recommended \
    --identifier local.xiaomimic.micdriver --version 0.7.1 \
    --install-location /Library/Audio/Plug-Ins/HAL "$out"
echo "已生成 ${out}。安装后请重启 Mac，再到豆包选择 MiRemoteV 2ch。"
