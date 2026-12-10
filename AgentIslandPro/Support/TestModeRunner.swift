import AgentIslandKit
import Foundation
import Observation
import SwiftUI

/// Runs the golden path inside the real app, against generated logs in a
/// temporary folder: launch → a session appears → its status changes →
/// notifications fire → it finishes and a summary is written.
///
/// Time is shortened: the waiting reminder fires after 3 seconds instead of
/// 3 minutes. Notifications are recorded instead of shown.
@MainActor
@Observable
final class TestModeRunner {
    struct Step: Codable, Identifiable, Hashable {
        var id: String { name }
        var name: String
        var passed: Bool
        var seconds: Double
        var detail: String
    }

    struct Report: Codable {
        var passed: Bool
        var steps: [Step]
        var notifications: [NotificationIntent]
        var summaryPath: String?
        var startedAt: Date
        var finishedAt: Date
        var note: String
        /// Whether this run was inside the App Sandbox (the Mac App Store version).
        var sandboxed: Bool
        /// Real agent processes the scanner could see during the run (nil if the process list was unreadable).
        var agentProcessesVisible: Int?
    }

    /// Thread-safe flag read by the fake process list on the monitor's queue.
    final class ProcessSwitch: @unchecked Sendable {
        private let lock = NSLock()
        private var alive = false
        var isAlive: Bool {
            get { lock.lock(); defer { lock.unlock() }; return alive }
            set { lock.lock(); alive = newValue; lock.unlock() }
        }
    }

    static let waitingThreshold: TimeInterval = 3

    /// True for the demo session people start from the app (not an automated test run).
    let isDemo: Bool
    let folder: URL
    let script: GoldenPathScript
    let recorder = RecordingNotificationSink()
    let processSwitch = ProcessSwitch()
    let processStartedAt = Date()
    private(set) var steps: [Step] = []
    private(set) var current = "Starting"
    private(set) var result: Bool?
    private(set) var reportURL: URL
    private(set) var isCancelled = false

    init(reportURL: URL?, isDemo: Bool = false) {
        self.isDemo = isDemo
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("AgentIslandProTestMode-\(UUID().uuidString.prefix(8))", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        script = GoldenPathScript(projectsRoot: folder.appendingPathComponent("projects", isDirectory: true))
        try? FileManager.default.createDirectory(at: script.projectsRoot, withIntermediateDirectories: true)
        self.reportURL = reportURL ?? folder.appendingPathComponent("golden-path-report.json")
    }

    /// App configuration that points everything at the temporary folder.
    func configuration() -> AppModel.Configuration {
        let processSwitch = self.processSwitch
        let script = self.script
        let started = processStartedAt.addingTimeInterval(-5)
        var configuration = AppModel.Configuration(paths: AppPaths(supportFolder: folder.appendingPathComponent("support", isDirectory: true)))
        configuration.roots = [WatchedRoot(path: script.projectsRoot.path, agent: .claude)]
        configuration.statusPolicy = StatusPolicy(exitGrace: 1)
        configuration.processProvider = { processSwitch.isAlive ? [script.process(startedAt: started)] : [] }
        configuration.adjustRules = { rules in
            var rules = rules
            rules.notifyOnFinish = true
            rules.notifyOnWaiting = true
            rules.waitingThreshold = TestModeRunner.waitingThreshold
            rules.mutedUntil = nil
            return rules
        }
        configuration.summaryFolder = folder.appendingPathComponent("Summaries", isDirectory: true)
        configuration.tickInterval = 0.25
        configuration.isDemo = isDemo
        return configuration
    }

    /// Stops a run early (the demo window was closed).
    func cancel() {
        isCancelled = true
    }

    /// Deletes the temporary folder with the made-up logs.
    func removeFiles() {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Readable names for the demo window.
    static func title(forStep name: String) -> String {
        switch name {
        case "launch": return "The app started"
        case "session-appears": return "A session appeared in the island"
        case "status-working": return "It shows as working"
        case "status-waiting": return "It finished its turn and waits for you"
        case "waiting-notification": return "The “waiting for you” alert went out"
        case "status-done": return "The agent quit, so the session is done"
        case "finished-notification": return "The “finished” alert went out"
        case "summary-written": return "A Markdown summary was saved"
        case "only-two-notifications": return "No other alerts were sent"
        default: return name
        }
    }

    static func testSettings() -> AppSettings {
        let suite = "com.shoveltowntech.AgentIslandPro.testmode"
        let defaults = UserDefaults(suiteName: suite) ?? .standard
        defaults.removePersistentDomain(forName: suite)
        let settings = AppSettings(defaults: defaults)
        settings.hasCompletedOnboarding = true
        settings.showIsland = true
        settings.writeSummaries = true
        settings.hotKeyEnabled = false
        return settings
    }

    // MARK: Running

    func run(model: AppModel, exitWhenDone: Bool) async {
        let start = Date()
        var passed = true

        func record(_ name: String, _ ok: Bool, _ detail: String) {
            steps.append(Step(name: name, passed: ok, seconds: Date().timeIntervalSince(start), detail: detail))
            if !ok { passed = false }
        }

        func wait(_ name: String, timeout: TimeInterval, _ condition: () -> Bool) async -> Bool {
            current = name
            let deadline = Date().addingTimeInterval(timeout)
            while Date() < deadline, !isCancelled {
                if condition() { return true }
                try? await Task.sleep(for: .milliseconds(100))
            }
            return !isCancelled && condition()
        }

        /// The demo holds each state for a moment so it can be watched in the island.
        func pause(_ seconds: Double) async {
            guard isDemo, !isCancelled else { return }
            try? await Task.sleep(for: .milliseconds(Int(seconds * 1000)))
        }

        let id = script.recordID
        let launched = await wait("Launching", timeout: 15) { model.progress.isComplete }
        record("launch", launched, launched ? "App started and finished reading the (empty) log folder" : "Monitor did not finish starting")

        if passed {
            processSwitch.isAlive = true
            try? script.writeStart()
            let appeared = await wait("Waiting for the session to appear", timeout: 10) { model.session(id: id) != nil }
            record("session-appears", appeared, appeared ? "\(script.projectName) shows up from its log file" : "Session never appeared")
        }
        if passed {
            let working = await wait("Checking it is working", timeout: 5) { model.session(id: id)?.status == .working }
            record("status-working", working, "Status: \(model.session(id: id)?.status.label ?? "none") (\(model.session(id: id)?.statusDetail ?? "-"))")
        }
        if passed {
            await pause(4)
            try? script.writeTurnEnd()
            let waiting = await wait("Waiting for the status to change", timeout: 10) { model.session(id: id)?.status == .waiting }
            record("status-waiting", waiting, "Status: \(model.session(id: id)?.status.label ?? "none")")
        }
        if passed {
            let reminded = await wait("Waiting for the reminder", timeout: Self.waitingThreshold + 10) {
                recorder.delivered.contains { $0.kind == .waitingForInput && $0.sessionID == id }
            }
            record("waiting-notification", reminded, reminded ? "“\(recorder.delivered.first { $0.kind == .waitingForInput }?.title ?? "")”" : "No waiting notification")
        }
        if passed {
            await pause(3)
            processSwitch.isAlive = false
            let done = await wait("Waiting for the agent to exit", timeout: 10) { model.session(id: id)?.status == .done }
            record("status-done", done, "Status: \(model.session(id: id)?.status.label ?? "none")")
        }
        if passed {
            let finished = await wait("Waiting for the finish notification", timeout: 10) {
                recorder.delivered.contains { $0.kind == .sessionFinished && $0.sessionID == id }
            }
            record("finished-notification", finished, finished ? "“\(recorder.delivered.first { $0.kind == .sessionFinished }?.title ?? "")”" : "No finish notification")
        }
        var summaryPath: String?
        if passed {
            let written = await wait("Waiting for the summary", timeout: 10) {
                guard let path = model.session(id: id)?.summaryPath else { return false }
                return FileManager.default.fileExists(atPath: path)
            }
            summaryPath = model.session(id: id)?.summaryPath
            record("summary-written", written, summaryPath.map { "Summary at \($0)" } ?? "No summary")
        }
        if passed {
            let count = recorder.delivered.count
            record("only-two-notifications", count == 2, "\(count) notifications in total")
        }

        guard !isCancelled else { return }
        result = passed
        if isDemo {
            current = passed ? "Demo finished" : "The demo stopped early"
        } else {
            current = passed ? "Golden path passed" : "Golden path failed"
        }
        let report = Report(
            passed: passed,
            steps: steps,
            notifications: recorder.delivered,
            summaryPath: summaryPath,
            startedAt: start,
            finishedAt: Date(),
            note: "Test mode: logs in a temporary folder, a simulated agent process, a \(Int(Self.waitingThreshold))-second waiting threshold instead of 3 minutes, and notifications recorded instead of shown.",
            sandboxed: FolderAccess.isSandboxed,
            agentProcessesVisible: ProcessScanner.scan()?.count
        )
        if !isDemo { write(report) }
        if exitWhenDone {
            model.stop()
            try? await Task.sleep(for: .milliseconds(300))
            exit(passed ? 0 : 1)
        }
    }

    private func write(_ report: Report) {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        if let data = try? encoder.encode(report) {
            try? FileManager.default.createDirectory(at: reportURL.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: reportURL)
            FileHandle.standardOutput.write(data)
            FileHandle.standardOutput.write(Data("\nREPORT: \(reportURL.path)\n".utf8))
        }
    }
}

/// Records notifications for the demo's checklist and also shows them for real.
final class ForwardingNotificationSink: NotificationSink {
    private let recorder: RecordingNotificationSink
    private let forward: NotificationSink

    init(recorder: RecordingNotificationSink, forward: NotificationSink) {
        self.recorder = recorder
        self.forward = forward
    }

    func deliver(_ intent: NotificationIntent) {
        recorder.deliver(intent)
        forward.deliver(intent)
    }
}

/// A small window that shows test mode's progress (observed by the UI test).
/// The demo session uses it too, with plainer words and a Done button.
struct TestModeView: View {
    let runner: TestModeRunner
    var onDone: (() -> Void)?

    static func size(isDemo: Bool) -> CGSize {
        isDemo ? CGSize(width: 460, height: 560) : CGSize(width: 460, height: 420)
    }

    var body: some View {
        let size = Self.size(isDemo: runner.isDemo)
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: runner.result == nil ? "hourglass" : (runner.result == true ? "checkmark.seal.fill" : "xmark.seal.fill"))
                    .foregroundStyle(runner.result == false ? SessionStatus.errored.color : SessionStatus.done.color)
                    .font(.title2)
                Text(runner.current)
                    .font(.title3.weight(.semibold))
                    .accessibilityIdentifier("golden-path-result")
            }
            Text(runner.isDemo
                 ? "A made-up agent session plays in a temporary folder. Watch the island at the top of your screen: the session appears, works, waits for you, then finishes. If notifications are allowed, its two alerts show up for real. Nothing on your Mac is touched."
                 : "Test mode uses a temporary folder and a simulated agent. Nothing on your Mac is touched.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Divider()
            ForEach(runner.steps) { step in
                HStack(alignment: .top) {
                    Image(systemName: step.passed ? "checkmark.circle.fill" : "xmark.circle.fill")
                        .foregroundStyle(step.passed ? SessionStatus.done.color : SessionStatus.errored.color)
                    VStack(alignment: .leading, spacing: 1) {
                        if runner.isDemo {
                            Text(TestModeRunner.title(forStep: step.name)).font(.callout)
                        } else {
                            Text(step.name).font(.system(.callout, design: .monospaced))
                        }
                        Text(step.detail).font(.caption).foregroundStyle(.secondary).lineLimit(runner.isDemo ? 1 : 2)
                    }
                    Spacer()
                    Text(String(format: "%.1fs", step.seconds)).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("test-step-\(step.name)")
            }
            Spacer(minLength: 0)
            if let onDone {
                HStack {
                    Spacer()
                    Button(runner.result == nil ? "Stop Demo" : "Done", action: onDone)
                        .keyboardShortcut(.defaultAction)
                        .accessibilityIdentifier("demo-done")
                }
            }
        }
        .padding(20)
        .frame(width: size.width, height: size.height, alignment: .topLeading)
    }
}
