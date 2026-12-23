#!/bin/bash
# Builds "build/Region Share.app".
#   --install   moves it to /Applications
#   --release   makes a zip for others: Apple silicon and Intel, without a personal certificate
set -euo pipefail
cd "$(dirname "$0")"
export SDKROOT="${SDKROOT:-$(xcode-select -p)/Platforms/MacOSX.platform/Developer/SDKs/MacOSX.sdk}"

arguments=(-c release)
if [[ "${1:-}" == "--release" ]]; then
    arguments+=(--arch arm64 --arch x86_64)
fi

swift build "${arguments[@]}"
app="build/Region Share.app"
rm -rf "$app"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Resources"
cp "$(swift build "${arguments[@]}" --show-bin-path)/RegionShare" "$app/Contents/MacOS/"
cp Resources/Info.plist "$app/Contents/"
cp Resources/AppIcon.icns LICENSE "$app/Contents/Resources/"

# A real certificate keeps the Screen Recording permission valid across rebuilds.
# Ad-hoc signing ("-") works too, but macOS asks for permission again after each build.
identity="${SIGN_IDENTITY:-$(security find-identity -v -p codesigning | awk '/Apple Development|Developer ID Application/ {print $2; exit}')}"
if [[ "${1:-}" == "--release" ]]; then
    identity="-"
    # Debug symbols contain the paths of the machine that built the app.
    strip -S "$app/Contents/MacOS/RegionShare"
fi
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

if [[ "${1:-}" == "--release" ]]; then
    version=$(/usr/libexec/PlistBuddy -c "Print CFBundleShortVersionString" Resources/Info.plist)
    zip="build/Region-Share-$version.zip"
    rm -f "$zip"
    ditto -c -k --norsrc --keepParent "$app" "$zip"
    rm -rf "$app"
    echo "Packed $zip"
fi
