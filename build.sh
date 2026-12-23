#!/bin/bash
# Builds "build/Region Share.app". With --install, moves it to /Applications.
set -euo pipefail
cd "$(dirname "$0")"
export SDKROOT="${SDKROOT:-$(xcode-select -p)/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk}"

swift build -c release
app="build/Region Share.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/RegionShare" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
cp Resources/AppIcon.icns "$app/Contents/Resources/"

# A real certificate keeps the Screen Recording permission valid across rebuilds.
# Ad-hoc signing ("-") works too, but macOS asks for permission again after each build.
identity="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development|Developer ID Application/ {print $2; exit}')}"
codesign --force --options runtime --sign "${identity:--}" "$app"
echo "Built $app"

if [[ "${1:-}" == "--install" ]]; then
    installed="/Applications/Region Share.app"
    if pgrep -xq RegionShare; then
        echo "Region Share is running. Quit it from the menu bar, then run this again." >&2
        exit 1
    fi
    rm -rf "$installed"
    mv "$app" "$installed"
    echo "Installed $installed"
fi
