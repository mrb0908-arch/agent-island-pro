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

38. **The GitHub repo is private,** under the account that already holds Mike's other business repos. The brief authorises pushing and creating the release; it does not say to publish the source code, which can't be taken back once public. Effect: the download link and the landing page work for Mike now and for everyone once he makes the repo public.
39. **GitHub Pages is not switched on.** Pages from a private repo needs a paid plan, and from a public repo it needs the repo public (see 38). The page in `/docs` is ready for either.
40. **The $29 checkout is a marked blank.** Picking a payment provider means opening an account and agreeing to its terms, which is Mike's call. The hero's "Buy Pro, $29" leads to the price section, where the checkout link shows as "opens soon" in a dashed box. Until then the download is the whole app; 1.0 has no licence check.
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
