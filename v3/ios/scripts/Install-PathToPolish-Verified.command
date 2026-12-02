#!/bin/bash
# One-command build, install, launch and device-version verification.
# Requires an explicit CoreDevice identifier or hardware UDID. No uninstall or data deletion.
set -euo pipefail
umask 077
ROOT="$(cd "$(dirname "$0")/../../.." && pwd)"
cd "$ROOT"
export DEVELOPER_DIR="/Applications/Xcode.app/Contents/Developer"
if [[ $# -ne 1 || ! "$1" =~ ^[0-9A-Fa-f]{8}-[0-9A-Fa-f-]+$ ]]; then
  echo "Usage: bash v3/ios/scripts/Install-PathToPolish-Verified.command <CoreDevice-identifier-or-hardware-UDID>" >&2
  xcrun devicectl list devices || true
  exit 2
fi
SELECTED="$1"
# XcodeGen recreates the project, so a manually selected team from an
# earlier generated project is not durable. Keep the signing ID local.
TEAM="${PTP_DEVELOPMENT_TEAM:-${DEVELOPMENT_TEAM:-}}"
if [[ ! "$TEAM" =~ ^[A-Z0-9]{10}$ ]]; then
  echo "STOP: set PTP_DEVELOPMENT_TEAM to your existing Apple Developer Team ID." >&2
  echo "Example: PTP_DEVELOPMENT_TEAM=<10-character-team-id> bash $0 <device-id>" >&2
  echo "Find your team in Xcode Settings > Accounts; use the team that signed the existing app." >&2
  exit 2
fi
for tool in xcodegen python3 node; do
  command -v "$tool" >/dev/null 2>&1 || { echo "Missing $tool" >&2; exit 2; }
done
if [[ ! -d "$DEVELOPER_DIR" ]]; then echo "Install full Xcode." >&2; exit 2; fi
if [[ -n "$(git status --porcelain --untracked-files=all)" ]]; then
  echo "Tracked source is modified. Commit changes before a traceable physical build." >&2
  exit 2
fi
SHA="$(git rev-parse --verify HEAD)"
VERSION="$(python3 - "$SHA" <<'PY'
import sys
value=int(sys.argv[1][:6],16)
print(f"{value//10000+1}.{value//100%100}.{value%100}")
PY
)"
TEMP="$(mktemp -d)"
trap 'rm -rf "$TEMP"' EXIT
xcrun devicectl list devices --json-output "$TEMP/devices.json" >/dev/null
# CoreDevice's UUID and Xcode's hardware UDID are distinct identifiers.
# Resolve both from the same explicit physical device before touching the app.
python3 v3/ios/scripts/resolve-device.py "$TEMP/devices.json" "$SELECTED" > "$TEMP/resolved.txt"
DEVICE="$(sed -n '1p' "$TEMP/resolved.txt")"
BUILD_DEVICE="$(sed -n '2p' "$TEMP/resolved.txt")"
[[ -n "$DEVICE" && -n "$BUILD_DEVICE" ]] || { echo "Device resolution failed." >&2; exit 2; }
echo "Preparing original curriculum, reference audio and icon for $SHA"
node v3/ios/scripts/prepare-assets.mjs
[[ "$(git rev-parse --verify HEAD)" == "$SHA" ]] || {
  echo "Source revision changed during preparation; no build attempted." >&2; exit 1
}
[[ -z "$(git status --porcelain --untracked-files=all)" ]] || {
  echo "Asset preparation changed tracked or unexpected files; no build attempted." >&2; exit 1
}
echo "Building Path to Polish commit $SHA for physical iPhone $DEVICE"
(cd v3/ios && xcodegen generate --spec project.yml)
DERIVED="$HOME/Library/Developer/Xcode/DerivedData/PathToPolish-Verified-Device"
LOG="$TEMP/build.log"
if ! xcodebuild -project v3/ios/PathToPolish.xcodeproj -scheme PathToPolish \
  -configuration Debug -destination "platform=iOS,id=$BUILD_DEVICE" \
  -derivedDataPath "$DERIVED" -allowProvisioningUpdates \
  "DEVELOPMENT_TEAM=$TEAM" "CODE_SIGN_STYLE=Automatic" \
  "APP_GIT_COMMIT=$SHA" "CURRENT_PROJECT_VERSION=$VERSION" build > "$LOG" 2>&1; then
  tail -n 90 "$LOG"; echo "Build FAILED; no installation attempted." >&2; exit 1
fi
APP="$DERIVED/Build/Products/Debug-iphoneos/PathToPolish.app"
[[ -f "$APP/Info.plist" ]] || { echo "Built app missing" >&2; exit 1; }
read_key() { /usr/libexec/PlistBuddy -c "Print :$1" "$APP/Info.plist"; }
[[ "$(read_key CFBundleIdentifier)" == "com.pathtopolish.learning" ]] || { echo "Wrong bundle ID." >&2; exit 1; }
[[ "$(read_key AppGitCommit)" == "$SHA" ]] || { echo "Git SHA not embedded; refusing install." >&2; exit 1; }
[[ "$(read_key CFBundleVersion)" == "$VERSION" ]] || { echo "Build fingerprint mismatch; refusing install." >&2; exit 1; }
xcrun devicectl device install app --device "$DEVICE" "$APP"
xcrun devicectl device info apps --device "$DEVICE" --bundle-id "com.pathtopolish.learning" \
  --json-output "$TEMP/installed.json" >/dev/null
python3 - "$TEMP/installed.json" "$VERSION" <<'PY'
import json,sys
rows=json.load(open(sys.argv[1])).get("result",{}).get("apps",[])
matches=[a for a in rows if a.get("bundleIdentifier")=="com.pathtopolish.learning"]
if len(matches)!=1: sys.exit("INSTALL NOT VERIFIED: expected bundle missing/ambiguous.")
got=str(matches[0].get("bundleVersion",""))
if got!=sys.argv[2]:
    sys.exit(f"INSTALL NOT VERIFIED: expected version {sys.argv[2]}, device reports {got!r}.")
print("Device bundle-version fingerprint verified:",got)
PY
xcrun devicectl device process launch --device "$DEVICE" "com.pathtopolish.learning"
echo "INSTALLED-FINGERPRINT-VERIFIED $SHA build $VERSION device $DEVICE"
echo "Check Home → About → Git commit for the full $SHA before physical acceptance."
echo "Source merge, CI certification and device install remain three separate records."
