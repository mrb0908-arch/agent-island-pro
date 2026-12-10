# Blocked

## The golden-path UI test was built but not run

**What:** `AgentIslandProUITests/GoldenPathUITests.swift` launches the app in test mode and watches the golden path happen (session appears, status changes, the two notifications fire, the summary is written). It only observes; it never clicks.

**Why it did not run:** XCUITest needs macOS Automation Mode. On this Mac, `automationmodetool` reports:

```
Automation Mode is disabled.
This device requires user authentication to enable Automation Mode.
```

Enabling it asks for an administrator password in a dialog on the screen. Doing that unattended would have meant putting a password prompt on Mike's screen, so it was not attempted.

**What still proves the golden path:** the same scripted run passes in two other places, every time:

- the hosted unit test `GoldenPathTests.testGoldenPathPassesInTestMode` (part of the 22 app tests, all passing), and
- the exported, signed Release app, run by `scripts/release.sh` (`--test-mode --exit-when-done`): all 9 steps passed, exactly 2 notifications.

**To run the UI test (one time, about a minute):**

```sh
# Allows UI tests without a password prompt each time (asks for your password once, in Terminal)
sudo automationmodetool enable-automationmode-without-authentication

cd ~/coder-projects/agent-island-pro
xcodebuild -project AgentIslandPro.xcodeproj -scheme AgentIslandPro \
  -destination 'platform=macOS,arch=arm64' test -only-testing:AgentIslandProUITests
```

To turn the setting back off afterwards: `sudo automationmodetool disable-automationmode-without-authentication`.
