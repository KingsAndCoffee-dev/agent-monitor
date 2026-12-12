#!/bin/bash
# Builds build-output/AgentMonitor.app with the Command Line Tools only.
set -euo pipefail
cd "$(dirname "$0")"

if [ "$(uname -m)" = "arm64" ]; then ARCH=arm64; else ARCH=x86_64; fi
# Build in a non-iCloud staging dir: ~/Documents is file-provider managed and re-adds
# Finder metadata that codesign rejects.
STAGE="${TMPDIR:-/tmp}/agent-monitor-build"
APP="$STAGE/AgentMonitor.app"

rm -rf "$STAGE"
mkdir -p "$APP/Contents/MacOS"
swiftc -O -swift-version 5 -parse-as-library -target "${ARCH}-apple-macos13.0" \
  -o "$APP/Contents/MacOS/AgentMonitor" Sources/*.swift

cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>local.agentmonitor</string>
  <key>CFBundleName</key><string>Agent Monitor</string>
  <key>CFBundleExecutable</key><string>AgentMonitor</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
  <key>CFBundleShortVersionString</key><string>1.2</string>
  <key>CFBundleVersion</key><string>3</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>NSHighResolutionCapable</key><true/>
</dict>
</plist>
PLIST

# App icon: render the iconset with Icon/make-icon.swift, then pack it with iconutil.
mkdir -p "$APP/Contents/Resources"
ICONSET="$STAGE/AppIcon.iconset"
swiftc -O -o "$STAGE/make-icon" Icon/make-icon.swift
"$STAGE/make-icon" "$ICONSET"
iconutil -c icns "$ICONSET" -o "$APP/Contents/Resources/AppIcon.icns"

# Stream Deck pack (saved from Settings): one source of truth in streamdeck/.
ditto streamdeck "$APP/Contents/Resources/StreamDeck"

codesign --force --sign - "$APP"
mkdir -p build-output
rm -rf build-output/AgentMonitor.app
ditto --norsrc --noextattr "$APP" build-output/AgentMonitor.app
echo "Built $APP (copy in build-output/)"
