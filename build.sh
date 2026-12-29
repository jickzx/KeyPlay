#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
app="${KEYPLAY_BUILD_DIR:-.}/KeyPlay.app"
identity="${KEYPLAY_SIGN_IDENTITY:--}"
options=(--configuration release --disable-automatic-resolution)
signing=(--force --sign "$identity")
if [[ "$identity" != "-" || "${KEYPLAY_UNIVERSAL:-0}" == 1 ]]; then
    options+=(--arch arm64 --arch x86_64)
fi
if [[ "$identity" != "-" ]]; then
    signing+=(--options runtime --timestamp)
fi

swift build "${options[@]}"
products=$(swift build "${options[@]}" --show-bin-path)
framework="$app/Contents/Frameworks/Sparkle.framework"
mkdir -p "$app/Contents/MacOS" "$app/Contents/Frameworks"
cp "KeyPlay Source/Info.plist" "$app/Contents/Info.plist"
cp "$products/KeyPlay" "$app/Contents/MacOS/KeyPlay"
ditto "$products/Sparkle.framework" "$framework"
if [[ -n "${KEYPLAY_VERSION:-}" ]]; then
    plutil -replace CFBundleShortVersionString -string "$KEYPLAY_VERSION" "$app/Contents/Info.plist"
    plutil -replace CFBundleVersion -string "${KEYPLAY_BUILD_NUMBER:?Set KEYPLAY_BUILD_NUMBER}" "$app/Contents/Info.plist"
fi

# Sign nested code first. The outer signature seals these exact helpers.
helpers="$framework/Versions/Current"
for item in "$helpers"/XPCServices/*.xpc "$helpers/Autoupdate" "$helpers/Updater.app" "$framework" "$app"; do
    codesign "${signing[@]}" "$item"
done
codesign --verify --deep --strict "$app"
echo "Built $app"
