#!/usr/bin/env bash
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
SRC="$ROOT_DIR/native/helper.swift"
OUT_DIR="$ROOT_DIR/server"
TMP_CACHE="/tmp/swift_mod_cache_mac_desktop"
mkdir -p "$OUT_DIR" "$TMP_CACHE"

FRAMEWORKS="-framework AppKit -framework ApplicationServices -framework CoreGraphics -framework AVFoundation -framework Speech"
MIN_MACOS="13.0"

echo "Building arm64 slice (macOS $MIN_MACOS+)..."
swiftc -O -module-cache-path "$TMP_CACHE" \
  -target "arm64-apple-macosx${MIN_MACOS}" \
  $FRAMEWORKS "$SRC" -o "$OUT_DIR/mac-desktop-helper-arm64"

echo "Building x86_64 slice (macOS $MIN_MACOS+)..."
swiftc -O -module-cache-path "$TMP_CACHE" \
  -target "x86_64-apple-macosx${MIN_MACOS}" \
  $FRAMEWORKS "$SRC" -o "$OUT_DIR/mac-desktop-helper-x86_64"

echo "Creating Universal Binary via lipo..."
lipo -create \
  "$OUT_DIR/mac-desktop-helper-arm64" \
  "$OUT_DIR/mac-desktop-helper-x86_64" \
  -output "$OUT_DIR/mac-desktop-helper"

rm -f "$OUT_DIR/mac-desktop-helper-arm64" "$OUT_DIR/mac-desktop-helper-x86_64"
chmod +x "$OUT_DIR/mac-desktop-helper"

echo "Applying ad-hoc code signature for Apple Silicon compatibility..."
codesign --force --sign - "$OUT_DIR/mac-desktop-helper"

echo "Built Universal Binary:"
file "$OUT_DIR/mac-desktop-helper"
lipo -info "$OUT_DIR/mac-desktop-helper"
