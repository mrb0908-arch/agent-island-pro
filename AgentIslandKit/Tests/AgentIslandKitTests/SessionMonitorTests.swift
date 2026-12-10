import XCTest
@testable import AgentIslandKit

/// End-to-end tests: real files, the real file watcher, a fake process list and a hand-moved clock.
final class SessionMonitorTests: XCTestCase {
    private var root: URL!
    private var projects: URL!
    private var clock: TestClock!
    private var processes: Locked<[AgentProcess]>!
    private var updates: Locked<[MonitorUpdate]>!
    private var monitor: SessionMonitor?

    private let t0 = date("2026-12-09T15:00:00Z")

    override func setUpWithError() throws {
        root = try makeTemporaryDirectory()
        projects = root.appendingPathComponent("projects", isDirectory: true)
        try FileManager.default.createDirectory(at: projects, withIntermediateDirectories: true)
        clock = TestClock(t0)
        processes = Locked([])
        updates = Locked([])
    }

    override func tearDownWithError() throws {
        monitor?.stop()
        monitor = nil
        try? FileManager.default.removeItem(at: root)
    }

    private func makeMonitor(roots: [WatchedRoot]? = nil, pricing: PricingTable = Fixtures.pricing, rules: NotificationRules = NotificationRules()) -> SessionMonitor {
        let configuration = SessionMonitor.Configuration(
            roots: roots ?? [WatchedRoot(path: projects.path, agent: .claude)],
            indexURL: root.appendingPathComponent("index.plist"),
            tickInterval: 0.5,
            processScanInterval: 0,
            emitInterval: 0
        )
        let processes = self.processes!
        let clock = self.clock!
        let monitor = SessionMonitor(
            configuration: configuration,
            pricing: pricing,
            rules: rules,
            processProvider: { processes.get() },
            clock: { clock.now }
        )
        let updates = self.updates!
        monitor.onUpdate = { update in updates.mutate { $0.append(update) } }
        self.monitor = monitor
        return monitor
    }

    private var notifications: [NotificationIntent] { updates.get().flatMap(\.notifications) }
    private var finished: [SessionSnapshot] { updates.get().flatMap(\.finished) }

    // MARK: - Golden path

    func testGoldenPath() throws {
        let script = GoldenPathScript(projectsRoot: projects)
        let monitor = makeMonitor()
        monitor.start()
        monitor.sync()
        XCTAssertTrue(monitor.currentSnapshots().isEmpty)
        XCTAssertTrue(updates.get().last?.progress.isComplete ?? false)

        // 1. A session appears (picked up by the file watcher) and is working.
        processes.set([script.process(startedAt: t0.addingTimeInterval(-5))])
        try script.writeStart(at: t0)
        clock.set(t0.addingTimeInterval(3))
        waitUntil("session appears", poll: { monitor.tickNow() }) { monitor.snapshot(id: script.recordID) != nil }
        var session = try XCTUnwrap(monitor.snapshot(id: script.recordID))
        XCTAssertEqual(session.status, .working)
        XCTAssertEqual(session.statusDetail, "Running a command")
        XCTAssertEqual(session.projectName, "island-demo")
        XCTAssertEqual(session.liveness, .alive)
        XCTAssertEqual(session.processID, 424_242)
        XCTAssertEqual(session.model, "claude-opus-5-5")

        // 2. The agent finishes its turn: waiting for input.
        try script.writeTurnEnd(at: t0.addingTimeInterval(10))
        clock.set(t0.addingTimeInterval(14))
        waitUntil("status changes to waiting", poll: { monitor.tickNow() }) { monitor.snapshot(id: script.recordID)?.status == .waiting }
        session = try XCTUnwrap(monitor.snapshot(id: script.recordID))
        XCTAssertEqual(session.filesChanged.map(\.path), ["/Users/demo/Projects/island-demo/Sources/SettingsView.swift"])
        XCTAssertEqual(session.cost, GoldenPathScript.expectedCost(pricing: Fixtures.pricing), accuracy: 1e-9)
        XCTAssertTrue(notifications.isEmpty, "no notification for a short wait")

        // 3. Waiting over three minutes: one reminder.
        clock.set(t0.addingTimeInterval(13 + 181))
        monitor.tickNow()
        XCTAssertEqual(notifications.map(\.kind), [.waitingForInput])
        XCTAssertEqual(notifications.first?.title, "island-demo is waiting for you")
        clock.advance(60)
        monitor.tickNow()
        XCTAssertEqual(notifications.count, 1, "still one reminder")

        // 4. The agent exits: done, one finish notification, and a summary candidate.
        processes.set([])
        clock.advance(15)
        monitor.tickNow()
        session = try XCTUnwrap(monitor.snapshot(id: script.recordID))
        XCTAssertEqual(session.status, .done)
        XCTAssertEqual(session.finishReason, .processExited)
        XCTAssertEqual(notifications.map(\.kind), [.waitingForInput, .sessionFinished])
        XCTAssertEqual(notifications.last?.title, "island-demo finished")
        XCTAssertEqual(finished.map(\.id), [script.recordID])

        clock.advance(600)
        monitor.tickNow()
        XCTAssertEqual(notifications.count, 2, "nothing more after the end")
    }

    func testMutedNotificationsAreDropped() throws {
        let script = GoldenPathScript(projectsRoot: projects)
        var rules = NotificationRules()
        rules.muteForOneHour(from: t0)
        let monitor = makeMonitor(rules: rules)
        processes.set([script.process(startedAt: t0.addingTimeInterval(-5))])
        try script.writeStart(at: t0)
        try script.writeTurnEnd(at: t0.addingTimeInterval(10))
        monitor.start()
        monitor.sync()
        clock.set(t0.addingTimeInterval(14))
        monitor.tickNow()
        XCTAssertEqual(monitor.snapshot(id: script.recordID)?.status, .waiting)
        clock.set(t0.addingTimeInterval(400))
        monitor.tickNow()
        processes.set([])
        clock.advance(30)
        monitor.tickNow()
        XCTAssertEqual(monitor.snapshot(id: script.recordID)?.status, .done)
        XCTAssertTrue(notifications.isEmpty)
        XCTAssertEqual(finished.count, 1, "summaries are still written while muted")
    }

    func testSessionsThatExistedAtLaunchDoNotNotify() throws {
        let script = GoldenPathScript(projectsRoot: projects)
        try script.writeStart(at: t0.addingTimeInterval(-3600))
        try script.writeTurnEnd(at: t0.addingTimeInterval(-3590))
        processes.set([script.process(startedAt: t0.addingTimeInterval(-3700))])
        let monitor = makeMonitor()
        monitor.start()
        monitor.sync()
        monitor.tickNow()
        XCTAssertEqual(monitor.snapshot(id: script.recordID)?.status, .waiting)
        clock.advance(600)
        monitor.tickNow()
        XCTAssertTrue(notifications.isEmpty, "the wait started before the app launched")
    }

    // MARK: - Incremental reading

    func testRestartContinuesFromSavedOffsets() throws {
        let script = GoldenPathScript(projectsRoot: projects)
        try script.writeStart(at: t0)
        var monitor = makeMonitor()
        monitor.start()
        monitor.sync()
        XCTAssertEqual(monitor.snapshot(id: script.recordID)?.turnCount, 1)
        monitor.stop()

        // New lines arrive while the app is closed.
        try script.append([[
            "type": "user", "sessionId": script.sessionID, "cwd": script.projectPath,
            "timestamp": "2026-12-09T15:05:00.000Z", "message": ["role": "user", "content": "Also add a test"],
        ]])

        monitor = makeMonitor()
        monitor.start()
        monitor.sync()
        let session = try XCTUnwrap(monitor.snapshot(id: script.recordID))
        XCTAssertEqual(session.turnCount, 2, "old lines are not counted twice")
        XCTAssertEqual(session.usage.output, 340, "usage is not counted twice")
        XCTAssertEqual(session.firstPrompt, "Add a dark mode toggle to the settings screen")
    }

    func testReplacedFileIsReadAgain() throws {
        let script = GoldenPathScript(projectsRoot: projects)
        try script.writeStart(at: t0)
        try script.writeTurnEnd(at: t0.addingTimeInterval(10))
        let monitor = makeMonitor()
        monitor.start()
        monitor.sync()
        XCTAssertEqual(monitor.snapshot(id: script.recordID)?.toolCounts["Edit"], 1)

        // Rewrite the file with fewer lines (for example after a manual edit).
        try FileManager.default.removeItem(at: script.fileURL)
        try script.writeStart(at: t0)
        clock.advance(5)
        waitUntil("file re-read", poll: { monitor.tickNow() }) { monitor.snapshot(id: script.recordID)?.toolCounts["Edit"] == nil }
        XCTAssertEqual(monitor.snapshot(id: script.recordID)?.turnCount, 1)
    }

    // MARK: - Families, pricing, other agents

    func testSubagentCostIsIncludedInParent() throws {
        let script = GoldenPathScript(projectsRoot: projects)
        try script.writeStart(at: t0)
        let subagentFile = script.projectDirectory
            .appendingPathComponent(script.sessionID)
            .appendingPathComponent("subagents/agent-a1b2c3.jsonl")
        try FileManager.default.createDirectory(at: subagentFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        let line: [String: Any] = [
            "type": "assistant", "isSidechain": true, "sessionId": script.sessionID, "timestamp": "2026-12-09T15:00:05.000Z",
            "message": ["id": "msg_sub_1", "model": "claude-haiku-5-5", "role": "assistant", "stop_reason": "end_turn",
                        "content": [["type": "text", "text": "Found 3 call sites."]],
                        "usage": ["input_tokens": 80_000, "output_tokens": 10_000, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 0]],
        ]
        try (jsonLine(line) + Data([0x0A])).write(to: subagentFile)

        let monitor = makeMonitor()
        monitor.start()
        monitor.sync()
        let parent = try XCTUnwrap(monitor.snapshot(id: script.recordID))
        let child = try XCTUnwrap(monitor.snapshot(id: "claude:\(script.sessionID)/agent-a1b2c3"))
        XCTAssertTrue(child.isSubagent)
        XCTAssertTrue(child.countedInParent)
        XCTAssertEqual(child.projectName, "island-demo")
        XCTAssertEqual(parent.subagentCount, 1)
        // Haiku 5.5: $0.10 in, $0.50 out per million.
        let childCost = dollars([(80_000, 0.1), (10_000, 0.5)])
        XCTAssertEqual(child.cost, childCost, accuracy: 1e-9)
        let parentOnly = Fixtures.pricing.cost(of: TokenUsage(input: 1_200, output: 340, cacheWrite5m: 18_000), model: "claude-opus-5-5")!
        XCTAssertEqual(parent.cost, parentOnly + childCost, accuracy: 1e-9)
        XCTAssertTrue(parent.models.contains("claude-haiku-5-5"))
    }

    func testEditingPricesUpdatesCosts() throws {
        let script = GoldenPathScript(projectsRoot: projects)
        try script.writeStart(at: t0)
        let monitor = makeMonitor()
        monitor.start()
        monitor.sync()
        let before = try XCTUnwrap(monitor.snapshot(id: script.recordID)).cost

        var edited = Fixtures.pricing
        let index = try XCTUnwrap(edited.models.firstIndex { $0.id == "claude-opus-5-5" })
        edited.models[index].output *= 2
        monitor.updatePricing(edited)
        monitor.sync()
        let after = try XCTUnwrap(monitor.snapshot(id: script.recordID)).cost
        XCTAssertEqual(after - before, dollars([(340, 20)]), accuracy: 1e-9)
    }

    func testCodexAndGeminiFolders() throws {
        let codexRoot = root.appendingPathComponent("codex/sessions/2026/12/02", isDirectory: true)
        try FileManager.default.createDirectory(at: codexRoot, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Fixtures.url(Fixtures.codexFileName), to: codexRoot.appendingPathComponent(Fixtures.codexFileName))

        let geminiChats = root.appendingPathComponent("gemini/tmp/abcdef/chats", isDirectory: true)
        try FileManager.default.createDirectory(at: geminiChats, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: Fixtures.url(Fixtures.geminiChatFileName), to: geminiChats.appendingPathComponent(Fixtures.geminiChatFileName))

        let monitor = makeMonitor(roots: [
            WatchedRoot(path: projects.path, agent: .claude),
            WatchedRoot(path: root.appendingPathComponent("codex/sessions").path, agent: .codex),
            WatchedRoot(path: root.appendingPathComponent("gemini/tmp").path, agent: .gemini),
            WatchedRoot(path: root.appendingPathComponent("missing").path, agent: .gemini),
        ])
        monitor.start()
        monitor.sync()
        let codex = try XCTUnwrap(monitor.snapshot(id: "codex:\(Fixtures.codexSessionID)"))
        XCTAssertEqual(codex.projectName, "api-server")
        XCTAssertEqual(codex.agent, .codex)
        XCTAssertGreaterThan(codex.cost, 0)
        let gemini = try XCTUnwrap(monitor.snapshot(id: "gemini:session-2026-12-03T16-00-1a2b3c4d"))
        XCTAssertEqual(gemini.agent, .gemini)
        XCTAssertEqual(gemini.turnCount, 1)

        // Turning a folder off drops its sessions.
        monitor.updateRoots([
            WatchedRoot(path: projects.path, agent: .claude),
            WatchedRoot(path: root.appendingPathComponent("codex/sessions").path, agent: .codex, isEnabled: false),
            WatchedRoot(path: root.appendingPathComponent("gemini/tmp").path, agent: .gemini),
        ])
        monitor.sync()
        XCTAssertNil(monitor.snapshot(id: "codex:\(Fixtures.codexSessionID)"))
        XCTAssertNotNil(monitor.snapshot(id: "gemini:session-2026-12-03T16-00-1a2b3c4d"))
    }

    func testIndexSurvivesRestartWithoutLogs() throws {
        let script = GoldenPathScript(projectsRoot: projects)
        try script.writeStart(at: t0)
        try script.writeTurnEnd(at: t0.addingTimeInterval(10))
        var monitor = makeMonitor()
        monitor.start()
        monitor.sync()
        monitor.setSummaryPath("/tmp/summary.md", for: script.recordID)
        monitor.sync()
        monitor.stop()

        // History stays even if the log is deleted later.
        try FileManager.default.removeItem(at: script.fileURL)
        monitor = makeMonitor()
        monitor.start()
        monitor.sync()
        let session = try XCTUnwrap(monitor.snapshot(id: script.recordID))
        XCTAssertEqual(session.summaryPath, "/tmp/summary.md")
        XCTAssertEqual(session.turnCount, 1)
    }
}
