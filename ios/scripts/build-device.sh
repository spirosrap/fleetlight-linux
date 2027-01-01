#!/usr/bin/env bash
# Build Fleetlight and install it on a connected iPhone. Runs on a Mac with Xcode 16 or newer.
# Put your team and bundle identifier in Config/Local.xcconfig first (see Config/Local.xcconfig.example).
# Usage: scripts/build-device.sh [device identifier]   (the first connected iPhone when left out)
set -euo pipefail
cd "$(dirname "$0")/.."

if command -v xcodegen >/dev/null; then
  xcodegen generate --quiet
fi

device=${1:-}
if [[ -z "$device" ]]; then
  json=$(mktemp)
  xcrun devicectl list devices --json-output "$json" >/dev/null
  device=$(python3 -c '
import json, sys
devices = json.load(open(sys.argv[1]))["result"]["devices"]
phones = [d for d in devices if d.get("hardwareProperties", {}).get("deviceType") == "iPhone"
          and d.get("connectionProperties", {}).get("pairingState") == "paired"]
print(phones[0]["hardwareProperties"]["udid"] if phones else "")' "$json")
  rm -f "$json"
fi
if [[ -z "$device" ]]; then
  echo "No paired iPhone found. Connect one, unlock it and trust this Mac." >&2
  exit 1
fi

xcodebuild -project Fleetlight.xcodeproj -scheme Fleetlight -configuration Release \
  -destination "id=$device" -derivedDataPath build -allowProvisioningUpdates build | tail -n 5
app=build/Build/Products/Release-iphoneos/Fleetlight.app
xcrun devicectl device install app --device "$device" "$app"
echo "Installed $(/usr/libexec/PlistBuddy -c 'Print CFBundleShortVersionString' "$app/Info.plist") on $device"
