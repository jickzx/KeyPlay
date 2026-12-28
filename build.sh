#!/bin/bash
set -euo pipefail

cd "$(dirname "$0")"
app="KeyPlay.app"
mkdir -p "$app/Contents/MacOS"
cp "KeyPlay Source/Info.plist" "$app/Contents/Info.plist"
xcrun swiftc -swift-version 5 -target "$(uname -m)-apple-macosx14.0" \
    -module-cache-path .build/ModuleCache \
    "KeyPlay Source/KeyPlay.swift" -o "$app/Contents/MacOS/KeyPlay"
codesign --force --sign - "$app"
codesign --verify --strict "$app"
echo "Built $app"
