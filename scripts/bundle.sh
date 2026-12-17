#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release
APP=dist/AIUsage.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp .build/release/AIUsage "$APP/Contents/MacOS/AIUsage"
cp Resources/Info.plist "$APP/Contents/Info.plist"
codesign --force --sign - "$APP" >/dev/null
echo "Built $APP"
