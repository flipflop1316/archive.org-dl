#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$PWD"
APP="$ROOT/ArchiveDL.app"

echo "Building ArchiveDL (release, universal)…"
if swift build -c release --arch arm64 --arch x86_64 --product ArchiveDL; then
  BIN_DIR="$(swift build -c release --arch arm64 --arch x86_64 --show-bin-path)"
else
  echo "Universal build failed; falling back to native architecture…"
  swift build -c release --product ArchiveDL
  BIN_DIR="$(swift build -c release --show-bin-path)"
fi
BIN="$BIN_DIR/ArchiveDL"
if [ ! -x "$BIN" ]; then
  echo "error: built binary not found at $BIN" >&2
  exit 1
fi

rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/ArchiveDL"
chmod +x "$APP/Contents/MacOS/ArchiveDL"
# Strip local build paths / debug symbols so release builds don't expose developer paths
strip -x "$APP/Contents/MacOS/ArchiveDL" >/dev/null 2>&1 || true
cp "$ROOT/Resources/Info.plist" "$APP/Contents/Info.plist"
if [ -f "$ROOT/Resources/AppIcon.icns" ]; then
  cp "$ROOT/Resources/AppIcon.icns" "$APP/Contents/Resources/AppIcon.icns"
fi

codesign --force --deep --sign - "$APP" >/dev/null 2>&1 || true

if [ "${1:-}" = "--zip" ]; then
  rm -f "$ROOT/ArchiveDL.zip"
  ditto -c -k --sequesterRsrc --keepParent "$APP" "$ROOT/ArchiveDL.zip"
  echo "Built $ROOT/ArchiveDL.zip"
fi

echo "Built $APP"
