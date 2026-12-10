# Launch blocked: notarization (resolved)

**Status of 1.0.0:** signed, notarized and stapled since December 9, 2026. Nothing blocks the release any more.

## What was wrong

The first launch run said the App Store Connect **Issuer ID** was not stored on this Mac, and shipped 1.0.0 signed but not notarized. That was wrong. The Issuer ID is in `~/.config/team/asc/issuer.txt`, and the API key is in `~/.appstoreconnect/private_keys/`. Two other Mac apps on this machine were notarized with that same key the same night. The first run never checked how those apps notarize, which is where the answer was.

## How it was fixed

`scripts/release.sh` now notarizes the same way as those apps' release scripts:

```sh
xcrun notarytool submit <file> --key <the AuthKey_….p8 file> --key-id <from its file name> --issuer "$(cat ~/.config/team/asc/issuer.txt)" --wait
```

It finds the key and the Issuer ID by itself and never prints the key, the key id or the Issuer ID. A stored keychain profile still works with `NOTARY_PROFILE=<name>`.

The order is also the same as those two apps:

1. Export the app with the Developer ID certificate, zip it, notarize the zip, then staple the ticket to the app.
2. Build the DMG around the stapled app, sign it, notarize the DMG, then staple it.
3. Check both with `stapler validate` and Gatekeeper (`spctl`).

## Result

It took one attempt, and Apple accepted both files.

| Check | App | DMG |
| --- | --- | --- |
| Apple notary service | Accepted | Accepted |
| Ticket stapled (`stapler validate`) | passes | passes |
| Gatekeeper (`spctl`) | accepted, "Notarized Developer ID" | accepted, "Notarized Developer ID" |

The same checks pass on the app inside the mounted DMG and on a copy downloaded back from the GitHub release. The new DMG replaced the old one on the v1.0.0 release. Its SHA-256 is `b0c2e2403d994c735819765294249b4ca467483ea2c65d27f67424580ddab1cc`.

## Still blocked elsewhere

Only the UI test is still blocked. Turning on Automation Mode needs an admin password (see `BLOCKED.md`). It does not affect the release.
