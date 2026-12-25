#!/bin/bash
set -euo pipefail
ROOT_DIR=$(cd "$(dirname "$0")/../.." && pwd)
BUILD_DIR="$ROOT_DIR/build/macos-preview"
APP="$BUILD_DIR/VPNToris Preview.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
xcrun swiftc -D UI_PREVIEW -parse-as-library -target "$(uname -m)-apple-macos13.0" \
    -module-cache-path "$BUILD_DIR/module-cache" \
    "$ROOT_DIR"/vpntoris-tray/swift/*.swift \
    "$ROOT_DIR/vpntoris-tray/swift/Tests/PreviewApp.swift" \
    -o "$APP/Contents/MacOS/VPNTorisPreview"
cp -R "$ROOT_DIR/vpntoris-tray/Resources/." "$APP/Contents/Resources/"
cp "$ROOT_DIR/assets/vpntoris-logo.png" "$APP/Contents/Resources/VPNTorisLogo.png"
cat > "$APP/Contents/Info.plist" <<'PLIST'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleIdentifier</key><string>com.vpntoris.interface-preview</string>
<key>CFBundleName</key><string>VPNToris Preview</string>
<key>CFBundleExecutable</key><string>VPNTorisPreview</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>2.1.5</string>
<key>NSHighResolutionCapable</key><true/>
</dict></plist>
PLIST
codesign --force --sign - "$APP"
if [[ "${1:-}" != "--build-only" ]]; then open -n "$APP" --args "$@"; fi
