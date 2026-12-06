#!/bin/sh
set -eu
cd "$(dirname "$0")"
app="../dist/Mixxx Bridge.app"
mkdir -p "$app/Contents/MacOS"
cat > "$app/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleExecutable</key><string>MixxxBridge</string>
  <key>CFBundleIdentifier</key><string>local.mixxx.pebble.bridge</string>
  <key>CFBundleName</key><string>Mixxx Bridge</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>0.3.2</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>13.0</string>
  <key>LSUIElement</key><true/>
  <key>NSLocalNetworkUsageDescription</key><string>Share Mixxx deck timing with your Pebble phone app on local Wi-Fi.</string>
</dict>
</plist>
PLIST
cache="$(mktemp -d)"
trap 'rm -rf "$cache"' EXIT
MACOSX_DEPLOYMENT_TARGET=13.0 swiftc -module-cache-path "$cache" -O -D BRIDGE_APP bridge.swift -o "$app/Contents/MacOS/MixxxBridge"
codesign --force --sign - "$app"
