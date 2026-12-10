# Decisions

Every judgment call made while building and launching Agent Island Pro 1.0.0, with the reason. Newest launch decisions are at the end.

## Platform and structure

1. **AppKit shell, SwiftUI views, logic in a package.** The island needs an `NSPanel` and the menu bar needs an `NSStatusItem`, so the app is an AppKit app (`main.swift` + `AppDelegate`) that hosts SwiftUI views. Parsing, status, pricing, notifications and summaries live in the `AgentIslandKit` Swift package so they are tested without any UI.
2. **Swift 5 language mode on the Swift 6.4 toolchain.** Strict Swift 6 concurrency checking fights FSEvents callbacks, Carbon hot keys and AppKit delegates. The monitor keeps all state on one private serial queue instead, which is simple to reason about.
3. **XcodeGen is the source of truth.** `project.yml` generates `AgentIslandPro.xcodeproj`. The generated project is committed too, so the repo opens in Xcode without XcodeGen.
4. **macOS 14 target, universal binary.** The brief says macOS 14+ and "Apple Silicon first". Building for Intel as well cost nothing, so the one app runs on both.
5. **A menu bar app.** `LSUIElement` is set: no Dock icon until a window (History, Settings, onboarding) is open, then a regular app until it closes.
6. **Identity.** Bundle id `com.shoveltowntech.AgentIslandPro`, copyright "Shovel Town Tech", version 1.0.0 build 1.

## Finding sessions

7. **Watched folders.** `~/.claude/projects`, `~/.config/claude/projects`, `~/.codex/sessions`, `~/.codex/archived_sessions`, `~/.gemini/tmp` and `~/.gemini/antigravity-cli`. The brief names `~/.claude/projects`, `~/.codex` and `~/.gemini`; these are the folders inside them where each tool actually writes session logs. Users can add folders and turn built-in ones off in Settings.
8. **FSEvents plus a one-second tick.** FSEvents (file-level) reports log changes; a timer re-derives status, because "waiting for 3 minutes" changes with the clock, not the file.
9. **Process scan with libproc.** `proc_listpids`, `proc_pidpath`, `KERN_PROCARGS2` and the process's working folder find running `claude`, `codex` and `gemini` processes without any permission prompt. A process is tied to a session by working folder and start time. Long-lived servers (`codex app-server`) are recognised and not mistaken for one session.
10. **Incremental reading, persisted.** Each log keeps a byte offset and its parsed state in `index.plist` (binary plist) in Application Support, so a log is never read from the start twice, even across restarts. A half-written last line is held until it is complete.
11. **Gemini is the exception.** Gemini CLI rewrites one JSON document per chat, so it cannot be read incrementally; those files are small and re-read when they change. The Antigravity CLI history is JSONL and is read incrementally (it records prompts only).
12. **Codex tokens.** Per-response `token_usage_record` lines are counted once each by response id. Older logs fall back to `last_token_usage`. Cumulative totals are never used because they reset between context windows.
13. **Sub-agents fold into their parent** (shown as "+2 sub-agents") and never notify on their own.

## Status

14. **Four statuses from three inputs:** what the log says (the phase), whether the process runs, and the clock. Waiting means the agent finished its turn, asked a question, or has held a quick tool (edit, write, read) for approval for 30 seconds, while its process still runs. No log activity for 20 minutes while a reply is due also counts as waiting. A session is done 10 seconds after its process exits, or after 30 quiet minutes when there is no process information. Errored means the last turn ended on an API error.
15. **The island sorts waiting first,** then working, errored and done, because the waiting session is the one that needs a person.

## Notifications

16. **Exactly two kinds, as the brief says.** "Finished" (process exited or stopped on an error) and "waiting for more than 3 minutes" (threshold editable in Settings). Nothing fires for states that were already true at launch. Each waiting stretch notifies once. While muted, notifications are dropped, not queued.
17. **Mute for 1 hour** sits in the menu bar list and on the notification itself. Clicking a notification jumps to the session if it is still active, or opens it in History if it finished.

## Cost

18. **A local pricing table.** `pricing.json` ships in the package and is copied to `~/Library/Application Support/Agent Island Pro/` on first launch, where Settings → Pricing (or a text editor) changes it. Prices are US dollars per million tokens, with input, output, cache write, cache read, long-context and fast tiers. Claude rows were checked against the costs Claude Code logs itself. Rows the provider had not published are marked `estimate`, and sessions using them say "some prices guessed". A model missing from the table is shown as unpriced, never guessed.

## Jump to session

19. **No UI scripting.** Mike's standing rule is that apps never drive the screen, mouse or keyboard. So: Terminal and iTerm2 select the exact tab by tty through their AppleScript dictionaries (Automation permission, asked once by macOS); other host apps get the window whose title names the project raised through the Accessibility API; failing that the app is activated, and failing that the project folder is shown in Finder. Nothing clicks or types.
20. **The host app is found by walking up the process tree** from the agent process, and remembered per session so a jump still works after the process is gone.
21. **The Accessibility guide is a one-time screen,** shown the first time a jump needs it, never a blocker.

## Summaries

22. **Written only for sessions that finish while the app runs.** Writing summaries for every old session on first launch would drop hundreds of files into Documents unasked. Any finished session can get one later with "Write Summary" in History.
23. **Contents:** the prompt, agent, model, duration, tokens, cost, files changed (from the edit and write tool calls in the log) and the tools used. Saved as Markdown in `~/Documents/AgentIsland/Summaries` (folder changeable in Settings).

## Interface

24. **The island is a non-activating `NSPanel`** at status-bar level on all Spaces. It never takes focus from the app you are in. Its sizes come from one set of constants shared by the panel and the SwiftUI view, so the panel is never larger than what it draws. It sits under the notch, or top centre on screens without one.
25. **⌘⇧A uses Carbon `RegisterEventHotKey`,** which needs no Accessibility permission.
26. **Onboarding is three short steps:** what it watches (and which folders it found), notifications, and where the island lives. The whole thing takes well under a minute; Accessibility is mentioned as optional and never asked for up front.
27. **Icons.** The asset catalog is generated by `scripts/generate-assets.swift`. SF Symbols drawn into PDF came out as solid boxes, so status and agent symbols are rendered as 1x and 2x template PNGs, and the menu bar glyph (a small island over two lines) is drawn by hand in code. The app icon is drawn with Core Graphics: no outside artwork.
28. **Colours** are named asset colours with light and dark variants; the island itself is always dark, like the hardware notch.

## Testing

29. **Test mode.** `--test-mode` runs a scripted session in a temporary folder with a 3-second waiting threshold and a recording notifier, so the golden path (launch, session appears, working, waiting, waiting reminder, done, finish notification, summary, exactly two notifications) runs in seconds without touching real folders or showing real notifications.
30. **The golden path is checked three ways:** a hosted unit test, the exported Release app run from `scripts/release.sh`, and an XCUITest. The XCUITest only observes (it waits for accessibility identifiers and never clicks), in keeping with the no-UI-driving rule.
31. **The XCUITest is built but not run here.** macOS asks for an administrator password to enable Automation Mode for UI tests, and asking would put a password prompt on Mike's screen. Logged in `BLOCKED.md` with the one-time command that enables it.

## Screenshots and demo data

32. **The app draws its own screenshots,** off screen, from built-in demo data (`--screenshots`, `--captures`). No screen recording permission, and no real session, path or prompt from this Mac appears in any image.
33. **Vibrancy can't be captured off screen,** so screenshot mode swaps the sidebar's material for fixed colours.
34. **Demo data is deterministic** (fixed time of day, seeded ids and amounts), so screenshots come out the same on every run. Demo projects (weather-app, api-server…) and amounts are samples, not claims.

## Release

35. **Signed and notarized.** The app and the DMG are signed with the Developer ID Application certificate for team DQCG6D4Q9N (hardened runtime, secure timestamp), notarized by Apple and stapled. The first launch run wrongly reported that the App Store Connect issuer id was missing and shipped the DMG signed only. That was fixed the same night (see 44 to 48 and `LAUNCH_BLOCKED.md`).
36. **DMG built with `hdiutil`** (compressed, with an Applications shortcut) and signed. No third-party DMG tools.
37. **The release was rebuilt after the website captures were added,** so the tagged source and the shipped binary match.

## Launch

38. **The GitHub repo is private,** under the account that already holds Mike's other business repos. The brief authorises pushing and creating the release; it does not say to publish the source code, which can't be taken back once public. Effect: the download link and the landing page work for Mike now and for everyone once he makes the repo public. (Replaced by 50.)
39. **GitHub Pages is not switched on.** Pages from a private repo needs a paid plan, and from a public repo it needs the repo public (see 38). The page in `/docs` is ready for either. (Replaced by 50.)
40. **The $29 checkout is a marked blank.** Picking a payment provider means opening an account and agreeing to its terms, which is Mike's call. The hero's "Buy Pro, $29" leads to the price section, where the checkout link shows as "opens soon" in a dashed box. Until then the download is the whole app; 1.0 has no licence check. (Replaced by 51.)
41. **Landing page design.** Built with the Hallmark skill: the Wayfind theme (grey paper, blue-black ink, Chivo Mono, square 2px borders, cobalt for the live action, amber for figures on ink), because the app is a live departures board for agent sessions. The open island hangs from the bottom edge of the nav, the way it hangs under the notch. Sections are questions a visitor would ask. Everything is self-hosted (Chivo Mono under the SIL Open Font License, licence file beside it), so the page makes no outside requests, which suits a privacy-first app.
42. **No invented numbers on the page or in the posts.** No user counts, ratings or testimonials. The before-and-after timeline is a labelled example.
43. **Launch posts are written, not posted.** `X_POST.md` holds the thread; posting it is Mike's step.

## Notarization fix (same night)

44. **Notarize the way the other Mac apps on this machine do.** That means an App Store Connect API key passed straight to `notarytool` (`--key`, `--key-id` from the key's file name, `--issuer` from `~/.config/team/asc/issuer.txt`), not a new keychain profile. It had just worked for two other Mac apps on this machine, and it needs no new secret stored anywhere. The script never prints the key or the ids. A keychain profile still works with `NOTARY_PROFILE`.
45. **Notarize and staple the app before it goes into the DMG, then notarize and staple the DMG.** The app then carries its own ticket even when it is copied out of the disk image and opened offline. This is the same order the other two apps use.
46. **The v1.0.0 tag stays where it is.** The app's source is unchanged since the tag. Only the release script and the launch notes changed. Moving a pushed tag rewrites history for anyone who fetched it.
47. **The notarized DMG replaced the old one on the same release** rather than sitting beside it. With one file per version, nobody can pick the copy that isn't notarized. The old checksum was removed from every page and post.
48. **The screenshots were rendered again from the notarized app, and the committed ones were kept.** Seven of the nine images came out byte for byte the same. The two history images differ only on an animated status dot, by at most 2 of 255 in a colour channel, which no one can see. Replacing them would change files for nothing.
49. **The landing page now gives the SHA-256 beside the download** and answers "Will macOS let it open?" instead of explaining Open Anyway. The checksum sits on its own two lines, split into even halves, and can still break anywhere, so it never widens the page on a phone.

## Mac App Store (the same night)

50. **The repo is public, and the site is on GitHub Pages.** Mike asked for both after the launch run. Pages serves `main` at `/docs`, at https://mrb0908-arch.github.io/agent-island-pro/.
51. **The $29 checkout is the Mac App Store.** Mike asked for the $29 checkout and for the app to go on the App Store. Apple takes the payment and handles tax and refunds, so no payment account had to be opened. The download stays as it is: free, and the whole app.
52. **The App Store version starts in the United States only.** Mike approved the same start for his other Mac app. Selling in the EU needs a trader status under the Digital Services Act, which puts a business address and phone number on the store page. China has its own requirements. Both are Mike's call, and adding countries later is a setting, not a new build.
53. **One codebase, checked at run time.** The App Store build is the same Release build with a different entitlements file. The app reads `APP_SANDBOX_CONTAINER_ID` to know it is sandboxed. So both versions run the same tested code, and there is no second build configuration to drift.
54. **In the sandbox, the app asks for the home folder once.** The agents' logs are in hidden folders there, and a sandboxed app can't read them until the user chooses the folder. The standard Open panel opens at the home folder with a short explanation, and the choice is kept as a security-scoped bookmark. When the home folder is chosen, macOS gives a sandboxed app its container path, not the real one. A bookmark made from that path lost access on the next launch. The app maps it back to the real home folder first (`FolderAccess.realPath`), and access then held across relaunches.
55. **The process table instead of `proc_listallpids`.** The sandbox blocks `proc_listallpids`. It allows `sysctl` with `KERN_PROC_ALL` and the per-process calls the scanner already made, for the user's own processes. The scanner tries the first call and falls back to the second, so the download behaves as before.
56. **No Apple Events in the App Store version.** Picking the exact Terminal or iTerm2 tab needs Apple Events. In the sandbox that needs a temporary-exception entitlement, which App Review questions. The App Store version raises the session's window through Accessibility instead. `scripts/appstore.sh` stops if the Apple Events entitlement is in the signed app.
57. **Open at Login starts off in the sandbox.** App Review guideline 2.4.5 does not let a Mac app launch at login without the user's consent. So the switch on the welcome screen starts off there. The download keeps it on by default, as before.
58. **In the sandbox, summaries go to the app's own folder unless the user picks another.** The home-folder permission is asked for so the app can read the agents' logs. Writing into Documents with it would go beyond what the user agreed to. Settings shows the folder and lets the user choose another, which is remembered.
59. **A demo session, for App Review and for anyone without agents.** A reviewer's Mac has no Claude Code, Codex or Gemini CLI, so the list would be empty. Try a Demo Session runs the test-mode golden path with a made-up agent, in a temporary folder inside the app's container. It is slowed to about 15 seconds so it can be watched, then it removes its files. It appears in four places (the Help menu, the empty menu bar list, the welcome screen and Settings) so it can't be missed.
60. **The review notes answer everything up front.** App Review rejects apps it can't understand or try (guideline 2.1). The notes cover the purpose and audience, and how to try the app with no agents. They explain each permission and why. They state there are no outside services, no regional differences, no in-app purchases and no third-party material.
61. **Support and privacy pages on the same site.** App Store Connect needs a support URL and a privacy policy URL. Both pages are static and match the landing page, with no outside requests. App Privacy is "Data Not Collected", which matches the code: the app has no networking code.
62. **Signing: an unsigned archive, signed here, then exported with cloud signing.** The archive is signed with the Apple Development certificate and the App Store entitlements, so the sandbox can be tested on this Mac (`scripts/appstore.sh test`). `xcodebuild -exportArchive` then signs for distribution with Apple's cloud signing and uploads, using the App Store Connect API key. That needs no Apple ID sign-in and no distribution certificate on this Mac.
63. **The listing.**
    - Categories: Developer Tools first, Productivity second.
    - Age rating 4+, with every answer "none".
    - Screenshots: the same app-rendered images as the README.
    - Description: calls costs estimates, and names the agents only to say what the app works with.
64. **Released automatically when approved.** Mike asked for every step to be done, and automatic release leaves nothing to do on approval day. The landing page's buy button still points at the price section until the store link works. Changing it is one line (`LAUNCHED.md`).
65. **The App Store build is also 1.0.0, build 1.** It has the sandbox support and the demo session, which the tagged download does not. The download was not rebuilt, because it is notarized and its checksum is on the page, in the release and in the posts. Its next release will include both.
66. **Automation Mode no longer needs a password on this Mac.** Mike gave his password once to run the UI test and asked for later runs to be easier. That setting stays on so UI tests run without a prompt. One command turns it off (`BLOCKED.md`).
