#!/bin/bash
# Checks the files made by "build.sh --release".
set -euo pipefail
cd "$(dirname "$0")/.."

version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
name="build/Region-Share-$version"
folder=$(mktemp -d)
trap 'hdiutil detach -quiet "$folder/dmg" 2>/dev/null || true; rm -rf "$folder"' EXIT

check_app() {
    codesign --verify --strict --all-architectures "$1"
    test "$(lipo -archs "$1/Contents/MacOS/RegionShare" | tr ' ' '\n' | sort | xargs)" = "arm64 x86_64"
    test -f "$1/Contents/Resources/AppIcon.icns"
}

ditto -x -k "$name.zip" "$folder/zip"
check_app "$folder/zip/Region Share.app"

mkdir "$folder/dmg"
hdiutil attach -quiet -nobrowse -noautoopen -readonly -mountpoint "$folder/dmg" "$name.dmg"
check_app "$folder/dmg/Region Share.app"
test "$(readlink "$folder/dmg/Applications")" = /Applications
test -s "$folder/dmg/.DS_Store"
test -s "$folder/dmg/.background/background.tiff"
diff -r "$folder/zip/Region Share.app" "$folder/dmg/Region Share.app"
echo "$name.dmg and $name.zip are fine"
