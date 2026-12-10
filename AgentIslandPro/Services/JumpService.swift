import AgentIslandKit
import AppKit
import ApplicationServices

/// Brings the window that runs a session to the front.
///
/// Order of attempts:
/// 1. Find the app that hosts the agent process (Terminal, iTerm, T3 Code,
///    an editor…) by walking up the process tree.
/// 2. Terminal and iTerm: select the exact tab by its tty through their
///    AppleScript dictionaries (asks for Automation permission once).
/// 3. Other apps: raise the window whose title names the project, through the
///    Accessibility API (needs Accessibility permission).
/// 4. Otherwise just activate the app, or show the project folder.
///
/// Nothing here clicks, types or moves the mouse.
@MainActor
final class JumpService {
    struct Outcome: Equatable {
        enum Result: Equatable {
            case selectedTab(String)
            case raisedWindow(String)
            case activatedApp(String)
            case revealedFolder
            case nothingFound
            /// The demo session has no real window.
            case demo
        }
        var result: Result
        /// True when raising the exact window needed Accessibility permission that is missing.
        var neededAccessibility: Bool

        var message: String {
            switch result {
            case .selectedTab(let app): return "Switched to the \(app) tab"
            case .raisedWindow(let app): return "Brought the \(app) window forward"
            case .activatedApp(let app): return neededAccessibility ? "Opened \(app). Allow Accessibility to jump to the exact window." : "Opened \(app)"
            case .revealedFolder: return "No open window found, so the project folder is shown in Finder"
            case .nothingFound: return "Could not find where this session runs"
            case .demo: return "With a real agent, this brings its window forward"
            }
        }
    }

    /// Apps that commonly host coding agents, used when the process is gone.
    static let knownHosts: [String] = [
        "com.t3tools.t3code", "com.apple.Terminal", "com.googlecode.iterm2", "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable", "com.github.wez.wezterm", "org.alacritty", "net.kovidgoyal.kitty",
        "com.microsoft.VSCode", "com.todesktop.230313mzl4w4u92", "com.exafunction.windsurf", "dev.zed.Zed",
        "com.openai.codex", "com.anthropic.claudefordesktop",
    ]

    func jump(to session: SessionSnapshot, process: AgentProcess?, rememberedHost: String?) -> Outcome {
        var host: NSRunningApplication?
        if let pid = process?.pid ?? session.processID {
            host = Self.hostApplication(forProcess: pid)
        }
        if host == nil, let bundleID = rememberedHost {
            host = NSRunningApplication.runningApplications(withBundleIdentifier: bundleID).first
        }

        if let host {
            let name = host.localizedName ?? "the app"
            if let tty = process?.ttyName, let bundleID = host.bundleIdentifier, selectTab(tty: tty, inApp: bundleID) {
                activate(host)
                return Outcome(result: .selectedTab(name), neededAccessibility: false)
            }
            return raiseOrActivate(host, session: session)
        }

        // No process: look for a window that names the project in a known host app.
        if AXIsProcessTrusted() {
            for bundleID in Self.knownHosts {
                for app in NSRunningApplication.runningApplications(withBundleIdentifier: bundleID) {
                    if raiseWindow(of: app, matching: Self.titleHints(for: session)) {
                        activate(app)
                        return Outcome(result: .raisedWindow(app.localizedName ?? "app"), neededAccessibility: false)
                    }
                }
            }
        }
        if let path = session.projectPath, FileManager.default.fileExists(atPath: path) {
            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
            return Outcome(result: .revealedFolder, neededAccessibility: !AXIsProcessTrusted())
        }
        return Outcome(result: .nothingFound, neededAccessibility: false)
    }

    private func raiseOrActivate(_ app: NSRunningApplication, session: SessionSnapshot) -> Outcome {
        let name = app.localizedName ?? "the app"
        guard AXIsProcessTrusted() else {
            activate(app)
            return Outcome(result: .activatedApp(name), neededAccessibility: true)
        }
        let raised = raiseWindow(of: app, matching: Self.titleHints(for: session))
        activate(app)
        return Outcome(result: raised ? .raisedWindow(name) : .activatedApp(name), neededAccessibility: false)
    }

    /// Words a host window title is likely to contain for this session.
    static func titleHints(for session: SessionSnapshot) -> [String] {
        var hints = [session.projectName]
        if !session.title.isEmpty, session.title != session.projectName { hints.insert(session.title.clipped(40).replacingOccurrences(of: "…", with: ""), at: 0) }
        if let path = session.projectPath { hints.append(Format.abbreviatedPath(path)) }
        return hints.filter { $0.count >= 3 }
    }

    /// The nearest GUI app above `pid` in the process tree.
    static func hostApplication(forProcess pid: Int32) -> NSRunningApplication? {
        for ancestor in ProcessScanner.ancestors(of: pid) {
            if let app = NSRunningApplication(processIdentifier: ancestor),
               app.activationPolicy == .regular,
               app.bundleIdentifier != Bundle.main.bundleIdentifier {
                return app
            }
        }
        return nil
    }

    private func activate(_ app: NSRunningApplication) {
        // Opening a running app through Launch Services reliably brings it
        // forward, even when Agent Island itself is not the active app.
        if let url = app.bundleURL {
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            configuration.addsToRecentItems = false
            NSWorkspace.shared.openApplication(at: url, configuration: configuration) { _, _ in }
        } else {
            app.activate()
        }
    }

    // MARK: - Accessibility

    private func raiseWindow(of app: NSRunningApplication, matching hints: [String]) -> Bool {
        let element = AXUIElementCreateApplication(app.processIdentifier)
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &value) == .success,
              let windows = value as? [AXUIElement]
        else { return false }
        let lowered = hints.map { $0.lowercased() }
        for hint in lowered {
            for window in windows {
                var titleValue: CFTypeRef?
                guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleValue) == .success,
                      let title = (titleValue as? String)?.lowercased(),
                      title.contains(hint)
                else { continue }
                AXUIElementSetAttributeValue(window, kAXMinimizedAttribute as CFString, kCFBooleanFalse)
                AXUIElementPerformAction(window, kAXRaiseAction as CFString)
                AXUIElementSetAttributeValue(window, kAXMainAttribute as CFString, kCFBooleanTrue)
                return true
            }
        }
        return false
    }

    // MARK: - Terminal and iTerm tabs

    private func selectTab(tty: String, inApp bundleID: String) -> Bool {
        // The App Store version may not send Apple Events to other apps; it
        // raises the window through Accessibility instead.
        guard !FolderAccess.isSandboxed else { return false }
        let escaped = tty.replacingOccurrences(of: "\"", with: "")
        let source: String
        switch bundleID {
        case "com.apple.Terminal":
            source = """
            tell application id "com.apple.Terminal"
                repeat with w in windows
                    repeat with t in tabs of w
                        if tty of t is "\(escaped)" then
                            set selected of t to true
                            set index of w to 1
                            return true
                        end if
                    end repeat
                end repeat
            end tell
            return false
            """
        case "com.googlecode.iterm2":
            source = """
            tell application id "com.googlecode.iterm2"
                repeat with w in windows
                    repeat with t in tabs of w
                        repeat with s in sessions of t
                            if tty of s is "\(escaped)" then
                                select w
                                select t
                                select s
                                return true
                            end if
                        end repeat
                    end repeat
                end repeat
            end tell
            return false
            """
        default:
            return false
        }
        var error: NSDictionary?
        let result = NSAppleScript(source: source)?.executeAndReturnError(&error)
        return error == nil && result?.booleanValue == true
    }

    // MARK: - Permission

    static var isAccessibilityTrusted: Bool { AXIsProcessTrusted() }

    /// Opens System Settings at Privacy & Security > Accessibility.
    static func openAccessibilitySettings() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
    }
}
