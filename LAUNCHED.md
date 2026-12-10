# Launched: Agent Island Pro 1.0.0

Released December 9, 2026, as a free, notarized download. The same night, the Mac App Store version was built, uploaded and sent to Apple for review.

## The Mac App Store version

- **Status:** Waiting for Review since December 9, 2026, 10:09 p.m. Eastern. Release is set to automatic, so it goes on sale as soon as Apple approves it.
- **Review status page:** https://appstoreconnect.apple.com/apps/6845325749/distribution/reviewsubmissions
- **Store link (works after approval):** https://apps.apple.com/app/id6845325749
- **App record:** "Agent Island Pro", app id 6845325749, bundle id `com.shoveltowntech.AgentIslandPro`, SKU `agent-island-pro-mac`, English (U.S.).
- **Build:** version 1.0.0, build 1, universal, macOS 14 or later. Built from commit `aa4c87d` on `main` with `scripts/appstore.sh upload`. Apple processed it and marked it valid.
- **Price and countries:** $29, United States only. App Store Connect shows $24.65 in proceeds per sale.
- **Listing:**
  - Subtitle "Your coding agents at a glance".
  - Categories: Developer Tools, then Productivity.
  - Age rating 4+. App Privacy "Data Not Collected".
  - The 4 screenshots in `screenshots/`.
  - Support page: https://mrb0908-arch.github.io/agent-island-pro/support.html
  - Privacy page: https://mrb0908-arch.github.io/agent-island-pro/privacy.html
- **Notes for App Review:**
  - How to try it with no agents installed: Try a Demo Session.
  - What each permission is for.
  - No network, no account, no in-app purchases, no third-party material.
- **How it differs from the download:**
  - It runs in the App Sandbox and asks once for the home folder.
  - It brings a session's window forward without picking the Terminal or iTerm2 tab.
  - Open at Login starts off.
  - `README.md` has the details.

### App Store gate

| Check | Result |
| --- | --- |
| Core tests (`AgentIslandKit`) | 98 of 98 passed |
| App tests (`AgentIslandProTests`) | 27 of 27 passed, including the golden path |
| Golden-path UI test (`AgentIslandProUITests`) | passed (`BLOCKED.md`) |
| Golden path inside the sandbox (`scripts/appstore.sh test`) | passed, 9 of 9 steps; the report confirms the app was sandboxed |
| Sandboxed build on this Mac | listed the 5 agent processes running at the time. Home-folder access was granted once and still worked after 2 relaunches |
| Entitlements | App Sandbox, user-selected files, app-scope bookmarks. No Apple Events |
| Apple's upload checks | passed; build 1 processed and valid |

## The direct download

- **GitHub release:** https://github.com/mrb0908-arch/agent-island-pro/releases/tag/v1.0.0
- **Download:** https://github.com/mrb0908-arch/agent-island-pro/releases/download/v1.0.0/AgentIslandPro-1.0.0.dmg
- **File:** `AgentIslandPro-1.0.0.dmg`, 2,697,523 bytes, universal (Apple silicon and Intel), macOS 14 or later.
- **SHA-256:** `b0c2e2403d994c735819765294249b4ca467483ea2c65d27f67424580ddab1cc`. The uploaded copy was downloaded again and matches.
- **Source:** tag `v1.0.0` (commit `79a73f4`). The DMG was built from the tag, so it does not have the demo session that the App Store version added. The next release of the download will have it.
- **Signing:** Developer ID Application: Michael Brown (DQCG6D4Q9N), with the hardened runtime and a secure timestamp. `codesign --verify --deep --strict` passes on the app and the DMG.
- **Notarization:** done. Apple accepted the app and the DMG on the first try, and both tickets are stapled. Gatekeeper reports "Notarized Developer ID" for both, including on a copy downloaded back from the release. `LAUNCH_BLOCKED.md` explains how, and what the first run missed.

### Launch gate (the download, at the tag)

| Check | Result |
| --- | --- |
| Release build | succeeded, 0 errors, 0 compiler warnings (one Xcode note that App Intents metadata was skipped; the app has no App Intents) |
| Core tests (`AgentIslandKit`) | 96 of 96 passed |
| App tests (`AgentIslandProTests`) | 22 of 22 passed, including the golden path |
| Golden path on the exported, signed Release app | passed, 9 of 9 steps, exactly 2 notifications |
| Notarization | app and DMG accepted by Apple and stapled; Gatekeeper: "Notarized Developer ID" |
| The shipped DMG, mounted read-only | the app inside passes `codesign --verify --deep --strict`, `stapler validate`, Gatekeeper and the golden path (9 of 9) |
| Copy downloaded back from the release | same SHA-256; `stapler validate` and Gatekeeper pass |
| README.md and screenshots | `README.md` and 4 screenshots in `screenshots/`. They were rendered again from the notarized app, and 7 of the 9 page and README images came out byte for byte the same. The 2 history images differ only on an animated status dot, by at most 2 of 255 in a colour channel, so the committed images were kept. |
| TODO or FIXME in shipped code | none |

## The website

- **Online:** https://mrb0908-arch.github.io/agent-island-pro/ (GitHub Pages, from `main` and `/docs`). The repo is public.
- **Pages:**
  - `index.html`: the landing page.
  - `support.html`: contact, getting started, the demo, questions, how the two versions differ.
  - `privacy.html`: Data Not Collected; what the app reads and writes.
- Everything is self-hosted. The pages make no outside requests.
- **Price section:** says the App Store version is in Apple's review. The hero's "Buy Pro, $29" button still leads there (`#pro`).
- **To look at it locally:** `cd docs && python3 -m http.server 8000`, then open http://localhost:8000.

## Still to do

1. **Wait for Apple.** Review usually takes a day or two. If Apple asks something or rejects the build, it shows on the review status page above.
2. **After approval, point the buttons at the store.** In `docs/index.html`, send the hero's "Buy Pro, $29" button to https://apps.apple.com/app/id6845325749 instead of `#pro`. Replace the dashed "in Apple's review" text in the price section with the link.
3. **Post the thread** in `X_POST.md`, after approval, so its store link works.
4. Optional: sell in more countries. Use App Store Connect, Pricing and Availability; no new build is needed. The EU first needs a trader status under the Digital Services Act. That status puts a business address and phone number on the store page.
