# Launch blocked: notarization

**Status of 1.0.0:** signed, not notarized.

## What is in place

- Signing identity: **Developer ID Application: Michael Brown (DQCG6D4Q9N)** is in the login keychain. The app (hardened runtime, secure timestamp) and the DMG are signed with it, and `codesign --verify --deep --strict` passes on both.

## What is missing

Notarization needs App Store Connect credentials that `notarytool` can use. None are stored on this Mac:

- There is **no `notarytool` keychain profile** (the release script looks for one named `AgentIslandNotary`; `xcrun notarytool history --keychain-profile AgentIslandNotary` answers "No Keychain password item found").
- There is an App Store Connect API key file in `~/.appstoreconnect/private_keys/` (`AuthKey_<KEY_ID>.p8`, the key id is in the file name), but its **Issuer ID** is not stored anywhere on this Mac, and notarytool cannot use the key without it.

So the exact missing item is: **the Issuer ID for that App Store Connect API key** (or, instead of the key, an Apple ID with an app-specific password for team DQCG6D4Q9N).

## What happens without it

Gatekeeper shows a warning on first open of a downloaded copy ("Apple could not verify…"). `spctl` reports `rejected, source=Unnotarized Developer ID`. A user can still open it once from **System Settings → Privacy & Security → Open Anyway**; the README, the landing page and the release notes all say so.

## How to finish (about five minutes)

1. Find the Issuer ID: [App Store Connect](https://appstoreconnect.apple.com) → Users and Access → Integrations → App Store Connect API. It is shown above the list of keys.
2. Store the credentials once (the key id is the part of the file name after `AuthKey_`):

   ```sh
   xcrun notarytool store-credentials AgentIslandNotary \
     --key ~/.appstoreconnect/private_keys/AuthKey_<KEY_ID>.p8 \
     --key-id <KEY_ID> \
     --issuer <ISSUER_ID>
   ```

3. Rebuild, notarize and staple:

   ```sh
   cd ~/coder-projects/agent-island-pro && scripts/release.sh
   ```

4. Replace the DMG on the release: `gh release upload v1.0.0 dist/AgentIslandPro-1.0.0.dmg dist/AgentIslandPro-1.0.0.dmg.sha256 --clobber`.
