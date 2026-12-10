# Agent Island Pro

A Mac app that shows every Claude Code, Codex and Gemini CLI session under the notch: which ones are working, which one is waiting for you, and what each one has cost. It reads the logs your agents already write, on your Mac, and makes no network calls.

Version 1.0.0 · macOS 14 Sonoma or later · Apple silicon and Intel (one universal app)

![The island open under the notch](screenshots/1-island.png)

## What it does

- **Finds your sessions.** Watches `~/.claude/projects`, `~/.codex/sessions` and `~/.gemini/tmp` (plus their alternate locations) with FSEvents, and lists running `claude`, `codex` and `gemini` processes. Logs are read incrementally: each file is read from where it was left, never from the start again.
- **Knows each session's state.** Working, waiting for input, done or error, with the project, the model, the last activity, token counts and an estimated cost.
- **The island.** A black pill under the notch (top centre on Macs without one) that counts active agents and opens on hover or click to list every session. Waiting sessions go to the top. `⌘⇧A` shows or hides it.
- **Menu bar.** The same list behind a menu bar icon, with "Mute 1 hour".
- **Main window.** An overview, a searchable history of every session found on the Mac, and a costs view with a daily chart (Swift Charts) by agent and by model over 7, 30 or 90 days.
- **Two notifications, no others.** One when a session finishes, and one when a session has waited for input for more than 3 minutes (the threshold can be changed). Mute for one hour from the menu bar or from the notification itself.
- **Jump to the session.** Click a session (or its notification) to bring its window forward. Terminal and iTerm2 switch to the exact tab through their AppleScript dictionaries; other apps (Ghostty, Warp, VS Code, Cursor, T3 Code and more) have the window whose title names the project raised through the Accessibility API. Nothing clicks, types or moves the mouse. If Accessibility is not allowed yet, a one-time screen explains how to allow it.
- **Summaries.** When a session finishes, a Markdown summary (prompt, duration, tokens, cost, files changed) is written to `~/Documents/AgentIsland/Summaries` and shown in History.
- **Settings.** A pricing table editor, watched folders, notification rules, Open at Login. Onboarding is three short steps.

| | |
| --- | --- |
| ![History with a summary](screenshots/2-history.png) | ![Costs by day and model](screenshots/3-costs.png) |
| ![Menu bar list](screenshots/4-menu-bar.png) | |

## Install

1. Download `AgentIslandPro-1.0.0.dmg` from the [v1.0.0 release](https://github.com/mrb0908-arch/agent-island-pro/releases/tag/v1.0.0).
2. Open it and drag **Agent Island Pro** to **Applications**.
3. Open it from Applications. It is signed with a Developer ID and notarized by Apple, so macOS opens it like any other app you download.

To check the download, run `shasum -a 256 AgentIslandPro-1.0.0.dmg` in the folder you saved it to. It should print `b0c2e2403d994c735819765294249b4ca467483ea2c65d27f67424580ddab1cc`. The same value is in the release notes and in the `.sha256` file on the release.

The Mac App Store version is in Apple's review (see [Mac App Store version](#mac-app-store-version)).

## Privacy

Everything stays on the Mac. The app reads agent logs, never writes to the agents' folders, and has no networking code: no account, no analytics, no update checks. Its own data lives in `~/Library/Application Support/Agent Island Pro` (an index of read positions and the editable `pricing.json`) and summaries go to `~/Documents/AgentIsland/Summaries`. The App Store version keeps the same files inside its sandbox container, `~/Library/Containers/com.shoveltowntech.AgentIslandPro`.

## Costs

Costs are estimates: token counts from the logs multiplied by the prices in `pricing.json`, in US dollars per million tokens. The table ships with list prices for the Claude, GPT and Gemini models these agents use, and can be edited in **Settings → Pricing** (or in any text editor). A model name matches its row exactly or by its longest known prefix, so dated model ids still find their price. Rows marked as estimates (prices not published when the table was written) make a session show "some prices guessed"; a model missing from the table is listed as unpriced rather than guessed.

## Build from source

Built with Xcode 27.2 (Swift 5 language mode) and [XcodeGen](https://github.com/yonaskolb/XcodeGen) 2.46; other recent versions were not tried.

```sh
xcodegen generate
open AgentIslandPro.xcodeproj          # or build from the command line:
xcodebuild -project AgentIslandPro.xcodeproj -scheme AgentIslandPro -configuration Release build
```

The parsing, status, cost, notification and summary logic is a Swift package, `AgentIslandKit`, with its own tests.

## Tests

```sh
# Core logic: parsers, status, pricing, notifications, summaries, the monitor
cd AgentIslandKit && swift test

# App logic and the golden path (runs inside the app, in test mode)
xcodebuild -project AgentIslandPro.xcodeproj -scheme AgentIslandPro \
  -destination 'platform=macOS,arch=arm64' test -only-testing:AgentIslandProTests

# The golden-path UI test (needs Automation Mode, see BLOCKED.md)
xcodebuild -project AgentIslandPro.xcodeproj -scheme AgentIslandPro \
  -destination 'platform=macOS,arch=arm64' test -only-testing:AgentIslandProUITests
```

### Test mode

`--test-mode` runs the golden path against a scripted session in a temporary folder: the app launches, a session appears, it goes from working to waiting to done, the waiting reminder and the finish notification fire (recorded, not shown), and a summary is written. Nothing in your real folders is touched.

```sh
"Agent Island Pro.app/Contents/MacOS/Agent Island Pro" --test-mode --exit-when-done --test-report /tmp/golden.json
```

The exit code is 0 when every step passed, and the JSON report lists each step.

## Screenshots

The images in `screenshots/` and `docs/assets/` are drawn by the app itself from built-in demo data, off screen:

```sh
"Agent Island Pro.app/Contents/MacOS/Agent Island Pro" --screenshots screenshots
"Agent Island Pro.app/Contents/MacOS/Agent Island Pro" --captures docs/assets
```

## Release

`scripts/release.sh` runs both test suites, archives a universal Release build, exports it with the Developer ID certificate and runs the golden path on the exported app. It then notarizes and staples the app, builds and signs the DMG, notarizes and staples the DMG, and checks both with Gatekeeper. It writes `dist/AgentIslandPro-<version>.dmg` and its SHA-256.

Notarization uses an App Store Connect API key with `notarytool`. By default the script takes the key from `~/.appstoreconnect/private_keys/AuthKey_<KEYID>.p8` (the key id comes from the file name) and the issuer id from `~/.config/team/asc/issuer.txt`. `ASC_KEY_PATH`, `ASC_KEY_ID` and `ASC_ISSUER_ID` override those. `NOTARY_PROFILE=<name>` uses a stored `notarytool` keychain profile instead, and `SKIP_NOTARIZE=1` builds a signed DMG that is not notarized. The script never prints the key or the ids.

## Mac App Store version

The same code, built for the App Sandbox with `AgentIslandPro/Resources/AgentIslandPro-AppStore.entitlements`. The app checks at run time whether it is sandboxed, and if it is:

- It asks once for the home folder, with the standard Open panel, so it can read the agents' logs. It keeps a security-scoped bookmark so it never asks again. macOS hands a sandboxed app its container path when the home folder is chosen, so `FolderAccess.realPath` maps that back to the real home folder before the bookmark is saved.
- It lists processes through `sysctl` (`KERN_PROC_ALL`), because the sandbox blocks `proc_listallpids`.
- It brings a session's window forward through Accessibility but does not pick the Terminal or iTerm2 tab. Picking the tab needs Apple Events, which the App Store version does not ask for.
- It leaves Open at Login off until the user turns it on.
- It saves summaries in its own container unless another folder is chosen in Settings.

**Try a Demo Session** plays a made-up session for about 15 seconds from a temporary folder, so the app can be tried with no agents installed. That is how App Review sees it working. It is in the Help menu, the empty menu bar list, the welcome screen and Settings.

```sh
scripts/appstore.sh build    # archive, sign for the sandbox, check the entitlements
scripts/appstore.sh test     # build, then run the golden path inside the sandbox
scripts/appstore.sh upload   # build, then export with Apple's cloud signing and upload
```

**Uploading:**

- Each upload needs a new build number. Raise `CURRENT_PROJECT_VERSION` in `project.yml`, or `MARKETING_VERSION` for a new version.
- The upload uses the same App Store Connect API key as notarization. It needs no Apple ID sign-in and no distribution certificate on the Mac.

**The App Store Connect API.** The store listing, price, availability, review notes and submission go through it. Two scripts help, and like the release script they never print the key or the ids:

```sh
node scripts/asc.mjs GET 'apps?filter[bundleId]=com.shoveltowntech.AgentIslandPro'
node scripts/asc.mjs PATCH appStoreVersionLocalizations/<id> body.json
node scripts/asc-screenshots.mjs <appStoreVersionLocalization id> screenshots/*.png
```

Two steps only work on the App Store Connect website: creating the app record, and filling in and publishing App Privacy.

## Layout

```
AgentIslandKit/      Swift package: discovery, parsing, status, pricing, notifications, summaries
AgentIslandPro/      The app: island, menu bar, windows, settings, jump, notifications
AgentIslandProTests/ App logic and golden-path tests
AgentIslandProUITests/ Golden-path UI test
docs/                Website: landing, support and privacy pages (static, no outside requests)
scripts/             Asset generator, release and App Store scripts, export options
screenshots/         App-rendered screenshots
```

© 2026 Shovel Town Tech. All rights reserved. Not affiliated with Anthropic, OpenAI or Google.
