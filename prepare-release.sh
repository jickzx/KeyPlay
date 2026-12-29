#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

if [[ $# != 2 || ! "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! "$2" =~ ^[1-9][0-9]*$ ]]; then
    echo "Usage: ./prepare-release.sh VERSION BUILD_NUMBER (example: 1.1.0 2)" >&2
    exit 1
fi
if [[ "${KEYPLAY_SIGN_IDENTITY:-}" != "Developer ID Application: "* ]]; then
    echo "Set KEYPLAY_SIGN_IDENTITY to your Developer ID Application certificate name." >&2
    exit 1
fi
: "${KEYPLAY_NOTARY_PROFILE:?Set KEYPLAY_NOTARY_PROFILE to your notarytool Keychain profile}"

export KEYPLAY_VERSION="$1" KEYPLAY_BUILD_NUMBER="$2"
tag="v$KEYPLAY_VERSION"
export KEYPLAY_BUILD_DIR=".build/releases/$tag"
app="$KEYPLAY_BUILD_DIR/KeyPlay.app"
archive="$KEYPLAY_BUILD_DIR/KeyPlay.zip"
feed="$KEYPLAY_BUILD_DIR/appcast.xml"
tools=".build/artifacts/sparkle/Sparkle/bin"
account="com.github.jickzx.KeyPlay"
prefix="https://github.com/jickzx/KeyPlay/releases/download/$tag/"

mkdir -p .build/releases
mkdir "$KEYPLAY_BUILD_DIR"
./build.sh
lipo -verify_arch arm64 x86_64 "$app/Contents/MacOS/KeyPlay"

# Stapling changes the app, so make the final ZIP before signing the update.
ditto -c -k --keepParent "$app" "$KEYPLAY_BUILD_DIR/notarize.zip"
xcrun notarytool submit "$KEYPLAY_BUILD_DIR/notarize.zip" --keychain-profile "$KEYPLAY_NOTARY_PROFILE" --wait
xcrun stapler staple "$app"
xcrun stapler validate "$app"
syspolicy_check distribution "$app"
mv "$KEYPLAY_BUILD_DIR/notarize.zip" "$KEYPLAY_BUILD_DIR/../$tag-notarize.zip"
ditto -c -k --keepParent "$app" "$archive"
"$tools/generate_appcast" --account "$account" --maximum-deltas 0 --download-url-prefix "$prefix" "$KEYPLAY_BUILD_DIR"

# Refuse to publish an unsigned enclosure or a feed for the wrong release.
enclosure='/rss/channel/item/enclosure'
[[ $(xmllint --xpath "string($enclosure/@url)" "$feed") == "${prefix}KeyPlay.zip" ]]
[[ $(xmllint --xpath "string(/rss/channel/item/*[local-name()='version'])" "$feed") == "$KEYPLAY_BUILD_NUMBER" ]]
signature=$(xmllint --xpath "string($enclosure/@*[local-name()='edSignature'])" "$feed")
[[ -n "$signature" ]]
"$tools/sign_update" --account "$account" --verify "$feed"
"$tools/sign_update" --account "$account" --verify "$archive" "$signature"
echo "Attach $archive and $feed to GitHub release $tag before publishing."
