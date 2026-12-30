#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
ROOT="$(pwd)"
export PATH="$HOME/.cargo/bin:$PATH"

echo "== RecAnalytiX build =="
echo "rustc: $(rustc --version)"
echo "swift: $(swift --version 2>&1 | head -1)"

echo "== cargo release =="
cargo build --release --manifest-path core/Cargo.toml

echo "== icon =="
if [ ! -f resources/AppIcon.icns ]; then
  swift scripts/make-icon.swift
fi

echo "== swift release =="
swift build -c release --package-path "$ROOT"

BIN="$ROOT/.build/release/RecAnalytiX"
APP="$ROOT/dist/RecAnalytiX.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp "$BIN" "$APP/Contents/MacOS/RecAnalytiX"
cp resources/Info.plist "$APP/Contents/Info.plist"
cp resources/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
printf 'APPL????' > "$APP/Contents/PkgInfo"

echo "== codesign =="
codesign --force --sign - --options runtime "$APP" 2>&1 || codesign --force --sign - "$APP"

echo "== verify =="
codesign -dv "$APP" 2>&1 | head -8
spctl -a -t exec "$APP" 2>&1 | head -3 || true
/usr/libexec/PlistBuddy -c 'Print :CFBundleName' "$APP/Contents/Info.plist"
ls -la "$APP/Contents/MacOS"

echo "Built $APP"
