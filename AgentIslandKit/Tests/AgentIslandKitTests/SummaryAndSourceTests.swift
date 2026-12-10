import XCTest
@testable import AgentIslandKit

final class SummaryWriterTests: XCTestCase {
    private func finishedSession() -> SessionSnapshot {
        let start = date("2026-12-01T15:00:00Z")
        return SessionSnapshot(
            id: "claude:3f2a8c1e-9b4d-4c7a-8e21-5d6f7a8b9c0d", agent: .claude, sessionId: "3f2a8c1e-9b4d-4c7a-8e21-5d6f7a8b9c0d",
            projectName: "weather-app", projectPath: "/Users/demo/Projects/weather-app", title: "Fix flaky login test",
            status: .done, statusDetail: "Agent exited", finishReason: .processExited, liveness: .dead, processID: nil,
            startedAt: start, lastActivityAt: start.addingTimeInterval(754), turnStartedAt: nil, phaseSince: nil,
            finishedAt: start.addingTimeInterval(754), model: "claude-opus-5-5", models: ["claude-opus-5-5"],
            usage: TokenUsage(input: 22, output: 770, cacheWrite5m: 6800, cacheRead: 16_800, reasoning: 0, webSearches: 2),
            cost: 0.072848, costByDay: ["2026-12-01": 0.072848], costByModel: ["claude-opus-5-5": 0.072848],
            unpricedModels: [], usesEstimatedPrices: false, turnCount: 1, toolCounts: ["Bash": 3, "Edit": 1],
            filesChanged: [
                FileChange(path: "/Users/demo/Projects/weather-app/Tests/LoginTests.swift", kind: .edited, edits: 2),
                FileChange(path: "/tmp/outside.txt", kind: .created),
            ],
            firstPrompt: "Fix the flaky login test", lastMessage: "Fixed the race.", lastError: nil, gitBranch: "main",
            isSubagent: false, parentSessionId: nil, subagentCount: 1, summaryPath: nil, sourcePath: "/x.jsonl"
        )
    }

    func testMarkdownContainsTheEssentials() {
        let markdown = SummaryWriter(directory: URL(fileURLWithPath: "/tmp")).markdown(for: finishedSession(), generatedAt: date("2026-12-01T16:00:00Z"))
        XCTAssertTrue(markdown.hasPrefix("# weather-app: Fix flaky login test\n"))
        XCTAssertTrue(markdown.contains("| Agent | Claude Code |"))
        XCTAssertTrue(markdown.contains("| Duration | 12m |"))
        XCTAssertTrue(markdown.contains("| Branch | main |"))
        XCTAssertTrue(markdown.contains("| Sub-agents | 1 |"))
        XCTAssertTrue(markdown.contains("| Output | 770 |"))
        XCTAssertTrue(markdown.contains("| **Total** | **24,392** |"))
        XCTAssertTrue(markdown.contains("| Web searches | 2 |"))
        XCTAssertTrue(markdown.contains("## Estimated cost: $0.07"))
        XCTAssertTrue(markdown.contains("## Files changed (2)"))
        XCTAssertTrue(markdown.contains("- `Tests/LoginTests.swift` (edited ×2)"), "paths inside the project are shown relative")
        XCTAssertTrue(markdown.contains("- `/tmp/outside.txt` (created)"))
        XCTAssertTrue(markdown.contains("Bash ×3 · Edit ×1"))
        XCTAssertTrue(markdown.contains("> Fix the flaky login test"))
        XCTAssertTrue(markdown.contains("nothing left this Mac"))
        XCTAssertFalse(markdown.contains("## Error"))
    }

    func testWritesFileWithStableName() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let writer = SummaryWriter(directory: directory.appendingPathComponent("Summaries"))
        let url = try writer.write(finishedSession())
        XCTAssertTrue(url.lastPathComponent.hasSuffix("_weather-app_3f2a8c1e.md"))
        XCTAssertTrue(url.lastPathComponent.hasPrefix("2026-12-0"))
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.contains("Fix flaky login test"))
        // Writing again replaces the same file.
        XCTAssertEqual(try writer.write(finishedSession()), url)
    }

    func testSlugs() {
        XCTAssertEqual(SummaryWriter.slug("My App (v2)!"), "my-app-v2")
        XCTAssertEqual(SummaryWriter.slug("///"), "session")
    }
}

final class LogSourceTests: XCTestCase {
    func testClassifiesKnownLayouts() {
        let session = LogSource.classify(path: "/Users/me/.claude/projects/-Users-me-app/3f2a8c1e-9b4d-4c7a-8e21-5d6f7a8b9c0d.jsonl", rootAgent: .claude)
        XCTAssertEqual(session?.kind, .claudeSession)
        XCTAssertEqual(session?.recordID, "claude:3f2a8c1e-9b4d-4c7a-8e21-5d6f7a8b9c0d")

        let sub = LogSource.classify(path: "/Users/me/.claude/projects/-Users-me-app/3f2a8c1e/subagents/agent-a1b2.jsonl", rootAgent: .claude)
        XCTAssertEqual(sub?.kind, .claudeSubagent)
        XCTAssertEqual(sub?.parentSessionID, "3f2a8c1e")
        XCTAssertEqual(sub?.recordID, "claude:3f2a8c1e/agent-a1b2")

        let codex = LogSource.classify(path: "/Users/me/.codex/sessions/2026/12/02/\(Fixtures.codexFileName)", rootAgent: .codex)
        XCTAssertEqual(codex?.kind, .codexRollout)
        XCTAssertEqual(codex?.sessionID, Fixtures.codexSessionID)

        let gemini = LogSource.classify(path: "/Users/me/.gemini/tmp/abc/chats/\(Fixtures.geminiChatFileName)", rootAgent: .gemini)
        XCTAssertEqual(gemini?.kind, .geminiChat)

        let history = LogSource.classify(path: "/Users/me/.gemini/antigravity-cli/history.jsonl", rootAgent: .gemini)
        XCTAssertEqual(history?.kind, .antigravityHistory)
    }

    func testIgnoresOtherFiles() {
        XCTAssertNil(LogSource.classify(path: "/Users/me/.claude/projects/p/tool-results/x.jsonl", rootAgent: .claude))
        XCTAssertNil(LogSource.classify(path: "/Users/me/.claude/projects/p/notes.txt", rootAgent: .claude))
        XCTAssertNil(LogSource.classify(path: "/Users/me/.gemini/tmp/abc/logs.json", rootAgent: .gemini))
        XCTAssertNil(LogSource.classify(path: "/Users/me/random/data.jsonl", rootAgent: nil))
    }

    func testEnumerateSkipsNoise() throws {
        let root = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let project = root.appendingPathComponent("-Users-demo-app")
        try FileManager.default.createDirectory(at: project.appendingPathComponent("s1/subagents"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: project.appendingPathComponent("s1/tool-results"), withIntermediateDirectories: true)
        try Data().write(to: project.appendingPathComponent("s1.jsonl"))
        try Data().write(to: project.appendingPathComponent("s1/subagents/agent-x.jsonl"))
        try Data().write(to: project.appendingPathComponent("s1/tool-results/big.jsonl"))
        try Data().write(to: project.appendingPathComponent("readme.md"))

        let sources = LogSource.enumerate(root: WatchedRoot(path: root.path, agent: .claude))
        XCTAssertEqual(Set(sources.map(\.kind)), [.claudeSession, .claudeSubagent])
        XCTAssertEqual(sources.count, 2)
        XCTAssertTrue(LogSource.enumerate(root: WatchedRoot(path: root.path, agent: .claude, isEnabled: false)).isEmpty)
    }

    func testDefaultRoots() {
        let roots = WatchedRoot.defaults(home: "/Users/demo")
        XCTAssertTrue(roots.contains { $0.path == "/Users/demo/.claude/projects" && $0.agent == .claude })
        XCTAssertTrue(roots.contains { $0.path == "/Users/demo/.codex/sessions" && $0.agent == .codex })
        XCTAssertTrue(roots.contains { $0.path == "/Users/demo/.gemini/tmp" && $0.agent == .gemini })
        XCTAssertTrue(roots.allSatisfy(\.isBuiltIn))
    }

    func testProcessScannerSeesThisProcess() throws {
        // The scanner must work without special permissions.
        let me = getpid()
        XCTAssertNotNil(ProcessScanner.executablePath(of: me))
        XCTAssertEqual(ProcessScanner.workingDirectory(of: me), FileManager.default.currentDirectoryPath)
        let info = try XCTUnwrap(ProcessScanner.bsdInfo(of: me))
        XCTAssertEqual(info.parent, getppid())
        XCTAssertLessThan(info.started.timeIntervalSinceNow, 1)
        XCTAssertFalse(ProcessScanner.arguments(of: me).isEmpty)
        XCTAssertNotNil(ProcessScanner.scan(), "listing processes works")
    }

    func testProcessTableFallbackListsProcesses() throws {
        // The sysctl table is what the App Store (sandboxed) version uses.
        let table = try XCTUnwrap(ProcessScanner.processTableIDs())
        XCTAssertTrue(table.contains(getpid()))
        XCTAssertTrue(table.contains(getppid()))
        let all = try XCTUnwrap(ProcessScanner.allProcessIDs())
        XCTAssertTrue(all.contains(getpid()))
    }

    func testUserHomeExpandsAndAbbreviates() {
        let home = "/Users/demo"
        XCTAssertEqual(UserHome.expandingTilde("~/.claude/projects", home: home), "/Users/demo/.claude/projects")
        XCTAssertEqual(UserHome.expandingTilde("~", home: home), "/Users/demo")
        XCTAssertEqual(UserHome.expandingTilde("/opt/logs", home: home), "/opt/logs")
        XCTAssertEqual(UserHome.abbreviating("/Users/demo/Projects/app", home: home), "~/Projects/app")
        XCTAssertEqual(UserHome.abbreviating("/Users/demo", home: home), "~")
        XCTAssertEqual(UserHome.abbreviating("/Users/demonstration/app", home: home), "/Users/demonstration/app")
        // Outside the sandbox the real home folder and NSHomeDirectory() agree.
        XCTAssertEqual(UserHome.path, NSHomeDirectory())
    }
}
