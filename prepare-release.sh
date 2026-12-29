#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")"

if [[ $# != 2 || ! "$1" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ || ! "$2" =~ ^[1-9][0-9]*$ ]]; then
    echo "Usage: ./prepare-release.sh VERSION BUILD_NUMBER (example: 1.1.0 2)" >&2
    exit 1
fi
export KEYPLAY_VERSION="$1" KEYPLAY_BUILD_NUMBER="$2" KEYPLAY_UNIVERSAL=1
tag="v$KEYPLAY_VERSION"
export KEYPLAY_BUILD_DIR=".build/releases/$tag"
app="$KEYPLAY_BUILD_DIR/KeyPlay.app"
archive="$KEYPLAY_BUILD_DIR/KeyPlay.zip"
feed="$KEYPLAY_BUILD_DIR/appcast.xml"
tools=".build/artifacts/sparkle/Sparkle/bin"
plist="$app/Contents/Info.plist"
release="https://github.com/jickzx/KeyPlay/releases/tag/$tag"

mkdir -p .build/releases
mkdir "$KEYPLAY_BUILD_DIR"
./build.sh
for arch in arm64 x86_64; do
    lipo "$app/Contents/MacOS/KeyPlay" -verify_arch "$arch"
done

# Check the signing identity against the public key shipped in the app.
account=$(plutil -extract CFBundleIdentifier raw "$plist")
public_key=$(plutil -extract SUPublicEDKey raw "$plist")
if [[ $("$tools/generate_keys" --account "$account" -p) != "$public_key" ]]; then
    echo "The Sparkle key in Keychain does not match KeyPlay's public key." >&2
    exit 1
fi

ditto -c -k --keepParent "$app" "$archive"
# A link without an enclosure makes this an informational update in Sparkle.
cat > "$feed" <<XML
<?xml version="1.0" encoding="UTF-8"?>
<rss version="2.0" xmlns:sparkle="http://www.andymatuschak.org/xml-namespaces/sparkle">
  <channel>
    <title>KeyPlay</title>
    <sparkle:bundleIdentifier>$account</sparkle:bundleIdentifier>
    <item>
      <title>KeyPlay $KEYPLAY_VERSION</title>
      <sparkle:version>$KEYPLAY_BUILD_NUMBER</sparkle:version>
      <sparkle:shortVersionString>$KEYPLAY_VERSION</sparkle:shortVersionString>
      <sparkle:minimumSystemVersion>$(plutil -extract LSMinimumSystemVersion raw "$plist")</sparkle:minimumSystemVersion>
      <link>$release</link>
    </item>
  </channel>
</rss>
XML
"$tools/sign_update" --account "$account" "$feed"
"$tools/sign_update" --account "$account" --verify "$feed"
echo "Attach $archive and $feed to GitHub release $tag before publishing."
