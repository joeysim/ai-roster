#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
APP=dist/AIUsage.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/AIUsage "$APP/Contents/MacOS/AIUsage"
cp Resources/Info.plist "$APP/Contents/Info.plist"
cp Sources/AIUsage/Assets/*.png "$APP/Contents/Resources/"
codesign --force --sign - "$APP" >/dev/null
echo "Built $APP"
