#!/bin/bash
# Builds a release of Agent Island Pro: tests, archive, Developer ID
# signature, golden-path check of the exported app, signed DMG, and (when a
# notarytool profile exists) notarization and stapling.
#
# Usage:
#   scripts/release.sh
#   NOTARY_PROFILE=AgentIslandNotary scripts/release.sh   # profile name to notarize with
#
# Output: dist/AgentIslandPro-<version>.dmg and its .sha256 file.

set -euo pipefail
cd "$(dirname "$0")/.."

VERSION=$(sed -n -E 's/^ *MARKETING_VERSION: *"([^"]+)".*/\1/p' project.yml | head -1)
PROFILE="${NOTARY_PROFILE:-AgentIslandNotary}"
BUILD="build/release"
APP_NAME="Agent Island Pro"
DMG="dist/AgentIslandPro-${VERSION}.dmg"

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

echo "== Golden path in the exported app"
"$APP/Contents/MacOS/${APP_NAME}" --test-mode --exit-when-done --test-report "$BUILD/golden-path-report.json" > "$BUILD/golden-path.log" 2>&1
python3 -I -c 'import json,sys; r=json.load(open(sys.argv[1])); print("golden path:", "passed" if r["passed"] else "FAILED", "-", ", ".join(s["name"] for s in r["steps"])); sys.exit(0 if r["passed"] else 1)' "$BUILD/golden-path-report.json"

echo "== Disk image"
STAGE="$BUILD/dmg"
mkdir -p "$STAGE"
ditto "$APP" "$STAGE/${APP_NAME}.app"
ln -s /Applications "$STAGE/Applications"
rm -f "$DMG"
hdiutil create -volname "${APP_NAME}" -srcfolder "$STAGE" -ov -fs HFS+ -format UDZO "$DMG" -quiet
codesign --sign "Developer ID Application" --timestamp "$DMG"
codesign --verify --verbose=1 "$DMG"

if xcrun notarytool history --keychain-profile "$PROFILE" >/dev/null 2>&1; then
  echo "== Notarizing with profile $PROFILE"
  xcrun notarytool submit "$DMG" --keychain-profile "$PROFILE" --wait
  xcrun stapler staple "$DMG"
  xcrun stapler validate "$DMG"
  spctl -a -t open --context context:primary-signature -vv "$DMG" || true
else
  echo "== Not notarized: no notarytool profile named \"$PROFILE\" (see LAUNCH_BLOCKED.md)"
fi

(cd dist && shasum -a 256 "$(basename "$DMG")" > "$(basename "$DMG").sha256")
echo "== Done: $DMG"
cat "${DMG}.sha256"
