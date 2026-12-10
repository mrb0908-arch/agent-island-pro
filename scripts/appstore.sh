#!/bin/bash
# Builds the Mac App Store version of Agent Island Pro and, with "upload",
# sends it to App Store Connect.
#
#   scripts/appstore.sh build    archive, sign for the sandbox, check
#   scripts/appstore.sh test     build, then run the golden path inside the sandbox
#   scripts/appstore.sh upload   build, then export with Apple's cloud signing and upload
#
# The App Store version is the same code as the direct download. It runs in
# the App Sandbox (AgentIslandPro-AppStore.entitlements) and notices that at
# runtime: it asks for the home folder once and skips Apple Events.
#
# Upload uses the App Store Connect API key (no Apple ID sign-in):
#   key:    ASC_KEY_PATH, or the first ~/.appstoreconnect/private_keys/AuthKey_*.p8
#   issuer: ASC_ISSUER_ID, or ~/.config/team/asc/issuer.txt
set -euo pipefail
cd "$(dirname "$0")/.."

mode="${1:-build}"
name="Agent Island Pro"
out="build/appstore"
archive="$out/$name.xcarchive"
app="$archive/Products/Applications/$name.app"
entitlements="AgentIslandPro/Resources/AgentIslandPro-AppStore.entitlements"

build() {
    xcodegen generate >/dev/null
    rm -rf "$archive"
    mkdir -p "$out"
    echo "Archiving (universal, unsigned)…"
    xcodebuild -project AgentIslandPro.xcodeproj -scheme AgentIslandPro -configuration Release \
        -destination 'generic/platform=macOS' -derivedDataPath build/AppStoreData \
        -archivePath "$archive" archive \
        CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY= COMPILER_INDEX_STORE_ENABLE=NO \
        | grep -E "error:|warning: |ARCHIVE (SUCCEEDED|FAILED)" || true
    [[ -d "$app" ]] || { echo "Archive failed." >&2; exit 1; }

    identity="$(security find-identity -v -p codesigning | awk -F'"' '$2 ~ /^Apple Development:/ {print $2; exit}')"
    [[ -n "$identity" ]] || { echo "An Apple Development signing identity is needed." >&2; exit 2; }
    echo "Signing for the App Sandbox…"
    codesign --force --options runtime --timestamp --entitlements "$entitlements" --sign "$identity" "$app" 2>&1 | grep -v "replacing existing signature" || true
    codesign --verify --strict --deep "$app"
    codesign -d --entitlements - --xml "$app" 2>/dev/null | plutil -convert json -o - - | python3 -c '
import json, sys
e = json.load(sys.stdin)
assert e.get("com.apple.security.app-sandbox") is True, "sandbox entitlement missing"
assert "com.apple.security.automation.apple-events" not in e, "Apple Events entitlement must not ship to the App Store"
print("Entitlements:", ", ".join(sorted(k.replace("com.apple.security.", "") for k in e)))
'
    lipo -archs "$app/Contents/MacOS/$name" | sed 's/^/Architectures: /'
    /usr/libexec/PlistBuddy -c 'Print :CFBundleShortVersionString' -c 'Print :CFBundleVersion' -c 'Print :ITSAppUsesNonExemptEncryption' "$app/Contents/Info.plist" | paste -sd ' ' - | sed 's/^/Version, build, uses encryption: /'
}

case "$mode" in
build)
    build
    ;;
test)
    build
    echo "Running the golden path inside the sandbox…"
    "$app/Contents/MacOS/$name" --test-mode --exit-when-done | python3 -c '
import json, sys
text = sys.stdin.read()
report = json.loads(text[text.index("{"): text.rindex("}") + 1])
for step in report["steps"]:
    print(("PASS " if step["passed"] else "FAIL ") + step["name"])
print("sandboxed:", report["sandboxed"], "| agent processes visible:", report["agentProcessesVisible"])
sys.exit(0 if report["passed"] and report["sandboxed"] else 1)
'
    ;;
upload)
    build
    key="${ASC_KEY_PATH:-$(ls "$HOME"/.appstoreconnect/private_keys/AuthKey_*.p8 2>/dev/null | head -1)}"
    [[ -f "$key" ]] || { echo "No App Store Connect API key found." >&2; exit 2; }
    key_id="$(basename "$key" .p8)"; key_id="${key_id#AuthKey_}"
    issuer="${ASC_ISSUER_ID:-$(tr -d '[:space:]' < "$HOME/.config/team/asc/issuer.txt")}"
    team="$(codesign -dv --verbose=4 "$app" 2>&1 | awk -F= '/^TeamIdentifier=/{print $2}')"
    cat > "$out/ExportOptions.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
	<key>method</key><string>app-store-connect</string>
	<key>destination</key><string>upload</string>
	<key>teamID</key><string>$team</string>
	<key>signingStyle</key><string>automatic</string>
	<key>manageAppVersionAndBuildNumber</key><false/>
	<key>uploadSymbols</key><true/>
</dict>
</plist>
PLIST
    echo "Exporting with Apple's cloud signing and uploading…"
    xcodebuild -exportArchive -archivePath "$archive" -exportPath "$out/export" \
        -exportOptionsPlist "$out/ExportOptions.plist" -allowProvisioningUpdates \
        -authenticationKeyPath "$key" -authenticationKeyID "$key_id" -authenticationKeyIssuerID "$issuer" 2>&1 \
        | grep -viE "bearer |authorization:|eyj" | sed -e "s#$key#[API key]#g" -e "s#$issuer#[issuer]#g" -e "s#$key_id#[key ID]#g"
    exit "${PIPESTATUS[0]}"
    ;;
*)
    echo "Usage: scripts/appstore.sh build|test|upload" >&2
    exit 2
    ;;
esac
