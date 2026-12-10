#!/bin/bash
# Builds a release of Agent Island Pro: tests, archive, Developer ID
# signature, golden-path check of the exported app, notarized and stapled
# app, signed DMG, notarized and stapled DMG, Gatekeeper check.
#
# Usage:
#   scripts/release.sh
#   SKIP_NOTARIZE=1 scripts/release.sh     # signed but not notarized
#
# Notarization uses an App Store Connect API key, the same way the other Mac
# apps on this machine do: ~/.appstoreconnect/private_keys/AuthKey_<KEYID>.p8,
# the key id from that file name, and the issuer id in
# ~/.config/team/asc/issuer.txt. Override with ASC_KEY_PATH, ASC_KEY_ID and
# ASC_ISSUER_ID, or use a stored notarytool profile with NOTARY_PROFILE=<name>.
# The key and the issuer id are never printed.
#
# Output: dist/AgentIslandPro-<version>.dmg and its .sha256 file.

set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(sed -n -E 's/^ *MARKETING_VERSION: *"([^"]+)".*/\1/p' project.yml | head -1)
BUILD="build/release"
APP_NAME="Agent Island Pro"
DMG="dist/AgentIslandPro-${VERSION}.dmg"

# Notarization credentials (empty when none are found or SKIP_NOTARIZE=1).
NOTARY=()
if [ "${SKIP_NOTARIZE:-0}" != "1" ]; then
  if [ -n "${NOTARY_PROFILE:-}" ]; then
    NOTARY=(--keychain-profile "$NOTARY_PROFILE")
  else
    KEY_PATH="${ASC_KEY_PATH:-$(ls "$HOME"/.appstoreconnect/private_keys/AuthKey_*.p8 2>/dev/null | head -1 || true)}"
    KEY_ID="${ASC_KEY_ID:-$(basename "${KEY_PATH:-x}" .p8 | sed 's/^AuthKey_//')}"
    ISSUER="${ASC_ISSUER_ID:-$(cat "$HOME/.config/team/asc/issuer.txt" 2>/dev/null || true)}"
    ISSUER="$(printf '%s' "$ISSUER" | tr -d '[:space:]')"
    if [ -n "${KEY_PATH:-}" ] && [ -f "$KEY_PATH" ] && [ -n "$KEY_ID" ] && [ -n "$ISSUER" ]; then
      NOTARY=(--key "$KEY_PATH" --key-id "$KEY_ID" --issuer "$ISSUER")
    fi
  fi
fi

# Submits a file, waits, and stops the build unless Apple accepts it.
notarize() {
  local file="$1" label="$2"
  local out="$BUILD/notary-$label.json" err="$BUILD/notary-$label.err"
  echo "   submitting the $label (this usually takes a few minutes)"
  if ! xcrun notarytool submit "$file" "${NOTARY[@]}" --wait --timeout 1h --output-format json > "$out" 2> "$err"; then
    echo "Notarization of the $label could not be submitted:" >&2
    sed -E 's/[0-9a-fA-F]{8}(-[0-9a-fA-F]{4}){3}-[0-9a-fA-F]{12}/<id>/g' "$err" | tail -5 >&2
    exit 1
  fi
  local status id
  status=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1])).get("status",""))' "$out")
  id=$(python3 -I -c 'import json,sys; print(json.load(open(sys.argv[1])).get("id",""))' "$out")
  echo "   $label: $status"
  if [ "$status" != "Accepted" ]; then
    xcrun notarytool log "$id" "${NOTARY[@]}" "$BUILD/notary-$label-log.json" >/dev/null 2>&1 || true
    echo "Apple did not accept the $label. Details: $BUILD/notary-$label-log.json" >&2
    exit 1
  fi
}

echo "== Agent Island Pro ${VERSION}"
rm -rf "$BUILD"
mkdir -p "$BUILD" dist

echo "== Generating the Xcode project"
xcodegen generate --quiet

echo "== Core tests"
(cd AgentIslandKit && swift test 2>&1 | grep -E "Executed [0-9]+ tests" | tail -1)

echo "== App tests"
xcodebuild -project AgentIslandPro.xcodeproj -scheme AgentIslandPro -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData \
  test -only-testing:AgentIslandProTests -quiet

echo "== UI test bundle (built; running it needs Automation Mode, see BLOCKED.md)"
xcodebuild -project AgentIslandPro.xcodeproj -scheme AgentIslandPro -configuration Debug \
  -destination 'platform=macOS,arch=arm64' -derivedDataPath build/DerivedData build-for-testing -quiet

echo "== Archive (Release)"
xcodebuild -project AgentIslandPro.xcodeproj -scheme AgentIslandPro -configuration Release \
  -destination 'generic/platform=macOS' -derivedDataPath build/ReleaseData \
  -archivePath "$BUILD/AgentIslandPro.xcarchive" archive -quiet

echo "== Export with Developer ID"
xcodebuild -exportArchive -archivePath "$BUILD/AgentIslandPro.xcarchive" \
  -exportOptionsPlist scripts/ExportOptions.plist -exportPath "$BUILD/export" -quiet
APP="$BUILD/export/${APP_NAME}.app"
codesign --verify --deep --strict --verbose=1 "$APP"
codesign -dvv "$APP" 2>&1 | grep -E "^(Authority=Developer|TeamIdentifier|Timestamp)|flags=.*runtime" | head -5
lipo -archs "$APP/Contents/MacOS/${APP_NAME}"
if codesign -d --entitlements - --xml "$APP" 2>/dev/null | grep -q "get-task-allow"; then
  echo "The app carries get-task-allow; notarization would reject it." >&2
  exit 1
fi

echo "== Golden path in the exported app"
"$APP/Contents/MacOS/${APP_NAME}" --test-mode --exit-when-done --test-report "$BUILD/golden-path-report.json" > "$BUILD/golden-path.log" 2>&1
python3 -I -c 'import json,sys; r=json.load(open(sys.argv[1])); print("golden path:", "passed" if r["passed"] else "FAILED", "-", ", ".join(s["name"] for s in r["steps"])); sys.exit(0 if r["passed"] else 1)' "$BUILD/golden-path-report.json"

if [ ${#NOTARY[@]} -gt 0 ]; then
  echo "== Notarizing the app"
  ditto -c -k --keepParent "$APP" "$BUILD/app.zip"
  notarize "$BUILD/app.zip" app
  xcrun stapler staple "$APP" >/dev/null
  xcrun stapler validate "$APP"
  spctl --assess --type exec --verbose=2 "$APP"
fi

echo "== Disk image"
STAGE="$BUILD/dmg"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/${APP_NAME}.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "${APP_NAME}" -srcfolder "$STAGE" -ov -fs HFS+ -format UDZO "$DMG" -quiet
codesign --sign "Developer ID Application" --timestamp "$DMG"
codesign --verify --verbose=1 "$DMG"

if [ ${#NOTARY[@]} -gt 0 ]; then
  echo "== Notarizing the disk image"
  notarize "$DMG" dmg
  xcrun stapler staple "$DMG" >/dev/null
  xcrun stapler validate "$DMG"
  spctl --assess --type open --context context:primary-signature --verbose=2 "$DMG"
else
  echo "== Not notarized: no App Store Connect key and issuer id found, or SKIP_NOTARIZE=1"
fi

(cd dist && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256")
echo "== Done: $DMG"
cat "${DMG}.sha256"
