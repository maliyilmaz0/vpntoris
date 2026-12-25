#!/bin/bash
set -euo pipefail
ROOT_DIR=$(cd "$(dirname "$0")/../.." && pwd)
BUILD_DIR="$ROOT_DIR/build/macos-tests"
mkdir -p "$BUILD_DIR"
xcrun swiftc -D MACOS_TESTS -parse-as-library -target "$(uname -m)-apple-macos13.0" \
    -module-cache-path "$BUILD_DIR/module-cache" \
    "$ROOT_DIR"/vpntoris-tray/swift/*.swift \
    "$ROOT_DIR/vpntoris-tray/swift/Tests/RouteNotesTests.swift" \
    -o "$BUILD_DIR/RouteNotesTests"
"$BUILD_DIR/RouteNotesTests"
