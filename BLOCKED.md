# Blocked

Nothing is blocked.

## The golden-path UI test (resolved December 9, 2026)

**What it is:** `AgentIslandProUITests/GoldenPathUITests.swift` launches the app in test mode and watches the golden path happen: a session appears, its status changes, the two notifications fire and the summary is written. It only watches. It never clicks or types. The app shows on screen for about a minute while it runs.

**Why it waited:** XCUITest needs macOS Automation Mode. On this Mac, turning that on needed an administrator password, and the launch run would not put a password prompt on Mike's screen.

**How it was resolved:**

1. Later that night Mike typed his password once into a private prompt. It was used for one command and not saved anywhere.
2. That command lets Automation Mode turn on without a password: `sudo automationmodetool enable-automationmode-without-authentication`.
3. The UI test then ran and passed. Before it, the same golden path passed as the hosted test `GoldenPathTests.testGoldenPathPassesInTestMode` and on the exported Release app.

**To run it again** (no password needed now):

```sh
cd ~/coder-projects/agent-island-pro
xcodebuild -project AgentIslandPro.xcodeproj -scheme AgentIslandPro \
  -destination 'platform=macOS,arch=arm64' test -only-testing:AgentIslandProUITests
```

**The setting stays on.** UI tests on this Mac can now start Automation Mode without asking. To turn that off, run `sudo automationmodetool disable-automationmode-without-authentication`. It asks for the password once.
