# Agent Island Pro — Claude Code Prompt
Paste everything in the code block below, whole, into Claude Code. Nothing else. It is standalone: the autonomy and launch-gate rules are inside it.

```
You are building Agent Island Pro, a production native macOS app in Swift/SwiftUI (macOS 14+, Apple Silicon first). Build the ENTIRE app from this prompt alone, then launch it. Follow the autonomy rules: never ask me a question, never stop for approval, log every judgment call in DECISIONS.md, fix errors yourself (up to 10 different approaches per error, then log to BLOCKED.md and continue with the rest).

FEATURES (all required for 1.0):
1. Session discovery: monitor ~/.claude/projects (and ~/.codex, ~/.gemini if present) with FSEvents/file watching, and enumerate running claude/codex/gemini processes. Parse JSONL logs incrementally (never reload whole files) to derive per-session: project name, status (working/waiting-for-input/done/errored), last activity time, model, token counts, estimated cost using a pricing table in a local JSON you create.
2. Notch island UI: an NSPanel overlay anchored to the notch/top-center that collapses to a pill showing active-agent count and expands on hover/click to list every session with live status, elapsed time, and cost. Also a menu bar icon with the same list, and a main window with session history + a daily cost chart (Swift Charts).
3. Notifications: local notifications ONLY when a session finishes or has waited for input >3 minutes. No other notifications, ever. Include a mute-for-1-hour control.
4. Jump-to-session: clicking a session activates the terminal/T3 window for that project (AppleScript/Accessibility where permitted; if permission is missing, show a one-time in-app instruction screen, do not block the build).
5. Session summary: on completion, generate a Markdown summary (duration, tokens, cost, files changed from the log) into ~/Documents/AgentIsland/Summaries and show it in history.
6. Settings: pricing table editor, watched folders, notification rules. Onboarding in under 60 seconds. All data local, no network calls except none.
QUALITY BAR: polished SF Symbols icon set you generate as an asset catalog, app icon, dark/light mode, keyboard shortcut Cmd+Shift+A to toggle the island, no placeholder screens, no TODOs in shipped code, unit tests for the JSONL parser/status/cost logic and a UI test for the golden path (launch -> session appears -> status changes -> notification logic fires in test mode).
LAUNCH GATE: Release build 0 errors, all tests pass, app runs the golden path without crashing, README.md + 3 screenshots in /screenshots exist. WHEN IT PASSES, LAUNCH WITHOUT ASKING: set version 1.0.0, archive a Release build, notarize/sign if an identity is available (else log the exact missing identity in LAUNCH_BLOCKED.md and still finish everything else), create a GitHub release in this repo with the .dmg, build a landing page in /docs (features, screenshots, download button, $29 Pro placeholder checkout link), and write LAUNCHED.md + X_POST.md (a 4-post launch thread in a plain, no-hype voice). Then stop and print the final summary: what shipped, test results, download link.
```
