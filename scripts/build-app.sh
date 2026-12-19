#!/usr/bin/env bash
# Builds SnapScreen.app into ./build. Needs macOS 14+ and the Xcode command line tools
# (install with: xcode-select --install).
set -euo pipefail
cd "$(dirname "$0")/.."

swift build -c release

APP=build/SnapScreen.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$(swift build -c release --show-bin-path)/SnapScreen" "$APP/Contents/MacOS/SnapScreen"
cp Resources/Info.plist "$APP/Contents/Info.plist"

# Ad-hoc signature so macOS can remember the Screen Recording permission.
codesign --force --deep --sign - "$APP"

echo "Built $APP"
echo "Run it with: open $APP"
