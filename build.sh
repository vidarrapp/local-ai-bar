#!/bin/sh
set -eu

SRC_DIR="$(cd "$(dirname "$0")" && pwd)"
APP_DIR="${APP_DIR:-/Applications/LocalAIBar.app}"
VERSION="${VERSION:-1.0.0}"
CONTENTS="$APP_DIR/Contents"
MACOS="$CONTENTS/MacOS"

mkdir -p "$MACOS"

swiftc -O -parse-as-library \
  -target arm64-apple-macosx15.0 \
  -framework SwiftUI \
  -framework AppKit \
  -framework Foundation \
  "$SRC_DIR/LocalAIBar.swift" \
  -o "$MACOS/LocalAIBar"

cat > "$CONTENTS/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleExecutable</key>
    <string>LocalAIBar</string>
    <key>CFBundleIdentifier</key>
    <string>io.github.localaibar</string>
    <key>CFBundleName</key>
    <string>LocalAI Bar</string>
    <key>CFBundleDisplayName</key>
    <string>LocalAI Bar</string>
    <key>CFBundlePackageType</key>
    <string>APPL</string>
    <key>CFBundleShortVersionString</key>
    <string>$VERSION</string>
    <key>CFBundleVersion</key>
    <string>1</string>
    <key>LSMinimumSystemVersion</key>
    <string>15.0</string>
    <key>LSUIElement</key>
    <true/>
    <key>NSHighResolutionCapable</key>
    <true/>
    <key>NSAppTransportSecurity</key>
    <dict>
        <key>NSAllowsLocalNetworking</key>
        <true/>
    </dict>
</dict>
</plist>
PLIST

codesign --force --deep --sign - "$APP_DIR"
echo "Built and signed: $APP_DIR"
