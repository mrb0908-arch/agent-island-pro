import CryptoKit
import XCTest
@testable import AgentIslandKit

final class CodexLogParserTests: XCTestCase {
    private let pricing = Fixtures.pricing

    private func parseFixture(upTo count: Int? = nil) -> SessionRecord {
        var record = SessionRecord(id: "codex:\(Fixtures.codexSessionID)", agent: .codex, sessionId: Fixtures.codexSessionID, sourcePath: "/x/\(Fixtures.codexFileName)")
        let parser = CodexLogParser(pricing: pricing)
        let lines = Fixtures.lines(Fixtures.codexFileName)
        for line in lines.prefix(count ?? lines.count) {
            parser.consume(line, into: &record)
        }
        return record
    }

    func testSessionDetails() {
        let record = parseFixture()
        XCTAssertEqual(record.projectName, "api-server")
        XCTAssertEqual(record.gitBranch, "feature/rate-limit")
        XCTAssertEqual(record.currentModel, "gpt-5.5")
        XCTAssertEqual(record.firstPrompt, "Add rate limiting to the /login endpoint")
        XCTAssertEqual(record.turnCount, 1)
        XCTAssertEqual(record.lastAssistantText, "Added a sliding-window rate limiter to /login.")
        XCTAssertEqual(record.startedAt, date("2026-12-02T14:00:00Z"))
        XCTAssertFalse(record.isSubagent)
    }

    func testUsageIsCountedOncePerResponse() {
        let record = parseFixture()
        let usage = record.effectiveLedger.total
        // Cached input is split out of input_tokens.
        XCTAssertEqual(usage.input, (12_000 - 8_000) + (15_000 - 12_000))
        XCTAssertEqual(usage.cacheRead, 8_000 + 12_000)
        XCTAssertEqual(usage.output, 400 + 900)
        XCTAssertEqual(usage.reasoning, 150 + 300)

        let expected = dollars([(7_000, 5), (20_000, 0.5), (1_300, 30)])
        XCTAssertEqual(pricing.cost(of: record.effectiveLedger).total, expected, accuracy: 1e-9)
    }

    func testFallsBackToTokenCountEvents() {
        var record = SessionRecord(id: "codex:old", agent: .codex, sessionId: "old", sourcePath: "/x/old.jsonl")
        let parser = CodexLogParser(pricing: pricing)
        for line in Fixtures.lines(Fixtures.codexFileName) where JSONLineScanner.topLevelString("type", in: line) != "token_usage_record" {
            parser.consume(line, into: &record)
        }
        XCTAssertTrue(record.ledger.isEmpty)
        XCTAssertEqual(record.effectiveLedger.total.input, 3_000)
        XCTAssertEqual(record.effectiveLedger.total.cacheRead, 12_000)
        XCTAssertEqual(record.effectiveLedger.total.output, 900)
    }

    func testFilesFromPatches() {
        let record = parseFixture()
        XCTAssertEqual(record.filesChanged.map(\.path), ["src/routes/login.ts", "src/middleware/rateLimit.ts"])
        XCTAssertEqual(record.filesChanged.map(\.kind), [.edited, .created])
        XCTAssertEqual(record.toolCounts, ["shell": 1, "apply_patch": 1])
    }

    func testPhases() {
        XCTAssertEqual(parseFixture(upTo: 4).phase, .awaitingModel)
        XCTAssertEqual(parseFixture(upTo: 5).phase, .toolRunning)
        XCTAssertEqual(parseFixture(upTo: 6).phase, .awaitingModel)
        let finished = parseFixture()
        XCTAssertEqual(finished.phase, .turnEnded)
        XCTAssertEqual(StatusEngine.derive(finished, liveness: .alive, now: date("2026-12-02T14:01:00Z")).status, .waiting)
    }

    func testApprovalRequestAndErrors() {
        var record = parseFixture(upTo: 4)
        let parser = CodexLogParser(pricing: pricing)
        parser.consume(jsonLine(["timestamp": "2026-12-02T14:00:03Z", "type": "event_msg", "payload": ["type": "exec_approval_request", "command": ["rm", "-rf", "build"]]]), into: &record)
        XCTAssertEqual(record.phase, .askingUser)
        XCTAssertEqual(StatusEngine.derive(record, liveness: .alive, now: date("2026-12-02T14:00:04Z")).status, .waiting)

        parser.consume(jsonLine(["timestamp": "2026-12-02T14:00:05Z", "type": "event_msg", "payload": ["type": "error", "message": "Rate limit reached"]]), into: &record)
        XCTAssertEqual(record.phase, .apiError)
        XCTAssertEqual(StatusEngine.derive(record, liveness: .alive, now: date("2026-12-02T14:00:06Z")).status, .errored)

        parser.consume(jsonLine(["timestamp": "2026-12-02T14:00:07Z", "type": "event_msg", "payload": ["type": "turn_aborted", "reason": "interrupted"]]), into: &record)
        XCTAssertEqual(record.phase, .interrupted)
    }

    func testSubagentSessions() {
        var record = SessionRecord(id: "codex:child", agent: .codex, sessionId: "child", sourcePath: "/x/child.jsonl")
        CodexLogParser(pricing: pricing).consume(jsonLine([
            "timestamp": "2026-12-02T14:00:00Z", "type": "session_meta",
            "payload": ["id": "child", "cwd": "/p", "parent_thread_id": "parent-1", "agent_nickname": "Reviewer"],
        ]), into: &record)
        XCTAssertTrue(record.isSubagent)
        XCTAssertEqual(record.parentSessionId, "parent-1")
        XCTAssertEqual(record.displayTitle, "Reviewer")
    }

    func testPatchParsing() {
        let patch = "*** Begin Patch\\n*** Update File: a.swift\\n*** Delete File: b.swift\\n*** Update File: c.swift\\n*** Move to: d.swift\\n*** End Patch"
        let files = CodexLogParser.filesInPatch(patch)
        XCTAssertEqual(files.map(\.path), ["a.swift", "b.swift", "c.swift", "d.swift"])
        XCTAssertEqual(files.map(\.kind), [.edited, .deleted, .edited, .created])
    }
}

final class GeminiLogParserTests: XCTestCase {
    private let pricing = Fixtures.pricing

    func testChatFile() {
        var record = SessionRecord(id: "gemini:s", agent: .gemini, sessionId: "s", sourcePath: "/x/\(Fixtures.geminiChatFileName)")
        let projectPath = "/Users/demo/Projects/site"
        let hash = SHA256.hash(data: Data(projectPath.utf8)).map { String(format: "%02x", $0) }.joined()
        GeminiLogParser(pricing: pricing).parseChat(Fixtures.data(Fixtures.geminiChatFileName), into: &record) { $0 == hash ? projectPath : nil }

        XCTAssertEqual(record.projectName, "site")
        XCTAssertEqual(record.firstPrompt, "Make the hero section responsive")
        XCTAssertEqual(record.turnCount, 1)
        XCTAssertEqual(record.currentModel, "gemini-3.1-pro-preview")
        XCTAssertEqual(record.phase, .turnEnded)
        XCTAssertEqual(record.filesChanged.map(\.path), ["\(projectPath)/styles.css"])
        XCTAssertEqual(record.startedAt, date("2026-12-03T16:00:00Z"))
        XCTAssertEqual(record.lastActivityAt, date("2026-12-03T16:01:00Z"))

        let usage = record.ledger.total
        XCTAssertEqual(usage.input, 5_000 + 500)
        XCTAssertEqual(usage.cacheRead, 4_000 + 9_000)
        XCTAssertEqual(usage.output, 300 + 120 + 200)

        let breakdown = pricing.cost(of: record.ledger)
        XCTAssertTrue(breakdown.usesEstimates, "Gemini 3.1 Pro prices are marked as estimates")
        XCTAssertEqual(breakdown.total, dollars([(5_500, 2), (13_000, 0.2), (620, 12)]), accuracy: 1e-9)
    }

    func testUnknownProjectHashGetsALabel() {
        var record = SessionRecord(id: "gemini:s", agent: .gemini, sessionId: "s", sourcePath: "/x/chats/\(Fixtures.geminiChatFileName)")
        GeminiLogParser(pricing: pricing).parseChat(Fixtures.data(Fixtures.geminiChatFileName), into: &record)
        XCTAssertNil(record.projectPath)
        XCTAssertEqual(record.projectName, "Gemini project c73940")
    }

    func testReparsingDoesNotDoubleCount() {
        var record = SessionRecord(id: "gemini:s", agent: .gemini, sessionId: "s", sourcePath: "/x/\(Fixtures.geminiChatFileName)")
        let parser = GeminiLogParser(pricing: pricing)
        parser.parseChat(Fixtures.data(Fixtures.geminiChatFileName), into: &record)
        parser.parseChat(Fixtures.data(Fixtures.geminiChatFileName), into: &record)
        XCTAssertEqual(record.turnCount, 1)
        XCTAssertEqual(record.ledger.total.output, 620)
    }

    func testToolAwaitingApprovalIsWaiting() {
        let chat: [String: Any] = [
            "sessionId": "s", "startTime": "2026-12-03T16:00:00Z", "lastUpdated": "2026-12-03T16:00:10Z",
            "messages": [
                ["id": "1", "type": "user", "content": "Delete the build folder", "timestamp": "2026-12-03T16:00:00Z"],
                ["id": "2", "type": "gemini", "content": "", "timestamp": "2026-12-03T16:00:10Z", "model": "gemini-3-flash",
                 "toolCalls": [["id": "t", "name": "run_shell_command", "status": "awaiting_approval"]]],
            ],
        ]
        var record = SessionRecord(id: "gemini:s", agent: .gemini, sessionId: "s", sourcePath: "/x/a.json")
        GeminiLogParser(pricing: pricing).parseChat(jsonLine(chat), into: &record)
        XCTAssertEqual(record.phase, .askingUser)
        XCTAssertEqual(StatusEngine.derive(record, liveness: .alive, now: date("2026-12-03T16:00:20Z")).status, .waiting)
    }

    func testAntigravityHistory() {
        var records: [String: SessionRecord] = [:]
        for line in Fixtures.lines("history.jsonl") {
            guard let entry = GeminiLogParser.historyEntry(from: line) else { continue }
            var record = records[entry.conversationID] ?? SessionRecord(id: "gemini:\(entry.conversationID)", agent: .gemini, sessionId: entry.conversationID, sourcePath: "/x/history.jsonl")
            GeminiLogParser.apply(entry, to: &record)
            records[entry.conversationID] = record
        }
        XCTAssertEqual(records.count, 2)
        let first = records["conv-1"]!
        XCTAssertEqual(first.turnCount, 2)
        XCTAssertEqual(first.firstPrompt, "Refactor the auth module")
        XCTAssertEqual(first.lastPrompt, "Now add tests")
        XCTAssertEqual(first.projectName, "auth")
        XCTAssertFalse(first.hasCompletionSignals)

        // Prompt-only logs: working right after a prompt, then waiting.
        let prompt = first.lastActivityAt!
        XCTAssertEqual(StatusEngine.derive(first, liveness: .alive, now: prompt.addingTimeInterval(30)).status, .working)
        XCTAssertEqual(StatusEngine.derive(first, liveness: .alive, now: prompt.addingTimeInterval(600)).status, .waiting)
    }
}
