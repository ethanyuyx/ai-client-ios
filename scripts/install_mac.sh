#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

xcodegen generate --spec "$ROOT/project.yml" --project "$ROOT"
xcodebuild \
  -project "$ROOT/Pier.xcodeproj" \
  -scheme PierMac \
  -configuration Release \
  -destination "platform=macOS,arch=arm64" \
  -derivedDataPath "$ROOT/build/DerivedDataMac" \
  build

APP_SRC="$ROOT/build/DerivedDataMac/Build/Products/Release/PierMac.app"
APP_DST="/Applications/Pier.app"

pkill -x PierMac 2>/dev/null || true
sleep 0.5
rm -rf "$APP_DST"
ditto "$APP_SRC" "$APP_DST"
echo "Installed $APP_DST"
