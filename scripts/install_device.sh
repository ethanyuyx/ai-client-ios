#!/bin/bash
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"

UDID="${1:-${PIER_IOS_DEVICE_UDID:-}}"
if [[ -z "$UDID" ]]; then
  echo "Usage: $0 <DEVICE_UDID> (or set PIER_IOS_DEVICE_UDID)" >&2
  exit 1
fi

AUTH_ARGS=()
if [[ -n "${ASC_KEY_ID:-}" && -n "${ASC_ISSUER_ID:-}" ]]; then
  KEY_PATH="${ASC_KEY_PATH:-$HOME/.appstoreconnect/private_keys/AuthKey_${ASC_KEY_ID}.p8}"
  AUTH_ARGS=(
    -authenticationKeyPath "$KEY_PATH"
    -authenticationKeyID "$ASC_KEY_ID"
    -authenticationKeyIssuerID "$ASC_ISSUER_ID"
  )
fi

xcodegen generate --spec "$ROOT/project.yml" --project "$ROOT"
xcodebuild \
  -project "$ROOT/Pier.xcodeproj" \
  -scheme Pier \
  -configuration Debug \
  -destination "id=${UDID}" \
  -derivedDataPath "$ROOT/build/DerivedData" \
  -allowProvisioningUpdates \
  -allowProvisioningDeviceRegistration \
  "${AUTH_ARGS[@]}" \
  build

APP_PATH="$ROOT/build/DerivedData/Build/Products/Debug-iphoneos/Pier.app"
xcrun devicectl device install app --device "$UDID" "$APP_PATH"
echo "Installed Pier.app to $UDID"
