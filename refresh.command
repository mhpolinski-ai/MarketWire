#!/bin/bash
# Builds MarketWire, installs it on this Mac, and installs it on a paired iPhone if one is reachable.
# Run it once a week with a free Apple account, because Apple's free signing lasts 7 days.
set -euo pipefail
cd "$(dirname "$0")"

if ! xcodebuild -version >/dev/null 2>&1; then
  echo "Xcode is not ready. Open Xcode once, let it finish installing, then run this again."
  exit 1
fi
if ! grep -qE "DEVELOPMENT_TEAM = \"?[A-Z0-9]{10}" MarketWire.xcodeproj/project.pbxproj; then
  echo "No team is selected yet. Open MarketWire.xcodeproj and choose your team for both targets (README step 4)."
  exit 1
fi

build() {
  xcodebuild build -quiet -project MarketWire.xcodeproj -scheme MarketWire -configuration Release \
    -destination "$1" -derivedDataPath build -allowProvisioningUpdates
}

echo "Building for Mac..."
build "generic/platform=macOS"
osascript -e 'tell application "MarketWire" to quit' >/dev/null 2>&1 || true
sleep 1
rm -rf /Applications/MarketWire.app
cp -R build/Build/Products/Release/MarketWire.app /Applications/
open /Applications/MarketWire.app
echo "Installed on this Mac."

list="$(mktemp)"
trap 'rm -f "$list"' EXIT
xcrun devicectl list devices --json-output "$list" >/dev/null 2>&1 || true
phone="$(xcrun python3 - "$list" <<'PY' 2>/dev/null || true
import json, sys
for d in json.load(open(sys.argv[1]))["result"]["devices"]:
    if d.get("hardwareProperties", {}).get("platform") == "iOS" and d.get("connectionProperties", {}).get("pairingState") == "paired":
        print(d["identifier"]); break
PY
)"
if [ -z "$phone" ]; then
  echo "No paired iPhone found. Connect it by cable and run this again to update it."
  exit 0
fi
echo "Building for iPhone..."
build "generic/platform=iOS"
if xcrun devicectl device install app --device "$phone" build/Build/Products/Release-iphoneos/MarketWire.app; then
  echo "Installed on your iPhone."
else
  echo "The iPhone could not be reached. Unlock it, connect it by cable, and run this again."
  exit 1
fi
