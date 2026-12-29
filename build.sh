#!/bin/bash
# Сборка «Крысы»: компиляция Swift, значок, .app-пакет, подпись.
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
APP="$ROOT/Крыса.app"
BUILD="$ROOT/build"
ICONSET="$BUILD/AppIcon.iconset"

echo "== компиляция (arm64 + x86_64) =="
mkdir -p "$BUILD"
swiftc -swift-version 5 -O -target arm64-apple-macos13.0 "$ROOT"/src/*.swift -o "$BUILD/Krisa-arm64" -framework AppKit
swiftc -swift-version 5 -O -target x86_64-apple-macos13.0 "$ROOT"/src/*.swift -o "$BUILD/Krisa-x86_64" -framework AppKit
lipo -create "$BUILD/Krisa-arm64" "$BUILD/Krisa-x86_64" -output "$BUILD/Krisa"

echo "== значок =="
rm -rf "$ICONSET"
mkdir -p "$ICONSET"
MASTER="$ROOT/assets/icon-master.png"
if [[ -f "$MASTER" ]]; then
    # Готовый значок из картинки (см. tools/IconFromImage.swift).
    for size in 16 32 128 256 512; do
        sips -z "$size" "$size" "$MASTER" --out "$ICONSET/icon_${size}x${size}.png" > /dev/null
        double=$((size * 2))
        sips -z "$double" "$double" "$MASTER" --out "$ICONSET/icon_${size}x${size}@2x.png" > /dev/null
    done
else
    swiftc -O "$ROOT/tools/IconGen.swift" -o "$BUILD/icongen"
    for size in 16 32 128 256 512; do
        "$BUILD/icongen" "$size" "$ICONSET/icon_${size}x${size}.png"
        double=$((size * 2))
        "$BUILD/icongen" "$double" "$ICONSET/icon_${size}x${size}@2x.png"
    done
fi
iconutil -c icns "$ICONSET" -o "$BUILD/AppIcon.icns"

echo "== пакет =="
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BUILD/Krisa" "$APP/Contents/MacOS/Krisa"
cp "$BUILD/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
cp "$ROOT/Info.plist" "$APP/Contents/Info.plist"
chmod +x "$APP/Contents/MacOS/Krisa"

codesign --force --deep --sign - "$APP" > /dev/null 2>&1 || true

echo "== готово =="
echo "$APP"
