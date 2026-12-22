#!/bin/zsh
# Builds ClaudeUsageBar.app and installs it into ~/Applications.
set -euo pipefail
cd "$(dirname "$0")"

swift build -c release
APP=build/ClaudeUsageBar.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp .build/release/ClaudeUsageBar "$APP/Contents/MacOS/"
cp Info.plist "$APP/Contents/"
cp Icon/AppIcon.icns "$APP/Contents/Resources/"
codesign --force --sign - "$APP"

pkill -x ClaudeUsageBar || true
rm -rf ~/Applications/ClaudeUsageBar.app
cp -R "$APP" ~/Applications/
open ~/Applications/ClaudeUsageBar.app
echo "Installed ~/Applications/ClaudeUsageBar.app"
