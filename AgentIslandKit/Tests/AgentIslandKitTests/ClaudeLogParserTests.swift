import XCTest
@testable import AgentIslandKit

final class ClaudeLogParserTests: XCTestCase {
    private let pricing = Fixtures.pricing

    private func parseFixture() -> SessionRecord {
        var record = SessionRecord(id: "claude:\(Fixtures.claudeSessionID)", agent: .claude, sessionId: Fixtures.claudeSessionID, sourcePath: "/x/\(Fixtures.claudeSessionID).jsonl")
        let parser = ClaudeLogParser(pricing: pricing)
        for line in Fixtures.lines("\(Fixtures.claudeSessionID).jsonl") {
            parser.consume(line, into: &record)
        }
        return record
    }

    private func newRecord() -> SessionRecord {
        SessionRecord(id: "claude:s", agent: .claude, sessionId: "s", sourcePath: "/x/s.jsonl")
    }

    private func user(_ content: Any, at time: String, extra: [String: Any] = [:]) -> Data {
        var object: [String: Any] = [
            "type": "user", "timestamp": time, "cwd": "/Users/demo/Projects/app", "sessionId": "s",
            "message": ["role": "user", "content": content],
        ]
        object.merge(extra) { $1 }
        return jsonLine(object)
    }

    private func assistant(id: String, content: [[String: Any]], stop: String?, at time: String, model: String = "claude-opus-5-5", usage: [String: Any]? = nil, extra: [String: Any] = [:]) -> Data {
        var message: [String: Any] = ["id": id, "model": model, "role": "assistant", "content": content]
        message["stop_reason"] = stop ?? NSNull()
        message["usage"] = usage ?? ["input_tokens": 10, "output_tokens": 10, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 0]
        var object: [String: Any] = ["type": "assistant", "timestamp": time, "sessionId": "s", "message": message]
        object.merge(extra) { $1 }
        return jsonLine(object)
    }

    // MARK: - Full session

    func testProjectTitleAndPrompts() {
        let record = parseFixture()
        XCTAssertEqual(record.projectName, "weather-app")
        XCTAssertEqual(record.projectPath, "/Users/demo/Projects/weather-app")
        XCTAssertEqual(record.gitBranch, "main")
        XCTAssertEqual(record.aiTitle, "Fix flaky login test")
        XCTAssertEqual(record.displayTitle, "Fix flaky login test")
        XCTAssertEqual(record.firstPrompt, "Fix the flaky login test", "system reminders are removed and spaces collapsed")
        XCTAssertEqual(record.turnCount, 1)
        XCTAssertEqual(record.lastAssistantText, "Fixed the race in LoginTests by injecting a test clock.")
        XCTAssertEqual(record.currentModel, "claude-opus-5-5")
    }

    func testTimes() {
        let record = parseFixture()
        XCTAssertEqual(record.startedAt, date("2026-12-01T15:00:00.500Z"), "queue bookkeeping lines do not move the start")
        XCTAssertEqual(record.lastActivityAt, date("2026-12-01T15:00:30.100Z"))
        XCTAssertEqual(record.turnStartedAt, date("2026-12-01T15:00:00.500Z"))
    }

    func testTokensAreCountedOncePerMessage() {
        let record = parseFixture()
        let usage = record.ledger.total
        // msg_01 appears on two lines; only its final usage counts.
        XCTAssertEqual(usage.input, 10 + 5 + 4 + 3)
        XCTAssertEqual(usage.output, 120 + 300 + 150 + 200)
        XCTAssertEqual(usage.cacheWrite5m, 5000 + 800 + 600 + 400)
        XCTAssertEqual(usage.cacheRead, 0 + 5000 + 5800 + 6000)
        XCTAssertEqual(usage.webSearches, 2)
    }

    func testCostMatchesListPrices() {
        let record = parseFixture()
        let breakdown = pricing.cost(of: record.ledger)
        // Opus 5.5: $4 in, $20 out, $5 cache write (5m), $0.20 cache read per million; $0.01 per web search.
        let expected = dollars([(22, 4), (770, 20), (6800, 5), (16_800, 0.2)]) + 2 * 0.01
        XCTAssertEqual(breakdown.total, expected, accuracy: 1e-9)
        XCTAssertEqual(breakdown.byModel["claude-opus-5-5"] ?? 0, expected, accuracy: 1e-9)
        XCTAssertEqual(breakdown.byDay[LogTime.dayKey(date("2026-12-01T15:00:03Z"))] ?? 0, expected, accuracy: 1e-9)
        XCTAssertTrue(breakdown.unpricedModels.isEmpty)
        XCTAssertFalse(breakdown.usesEstimates)
    }

    func testToolsAndFiles() {
        let record = parseFixture()
        XCTAssertEqual(record.toolCounts, ["Bash": 1, "Edit": 1, "Write": 1])
        XCTAssertEqual(record.filesChanged.map(\.path), [
            "/Users/demo/Projects/weather-app/Tests/LoginTests.swift",
            "/Users/demo/Projects/weather-app/Tests/Helpers/TestClock.swift",
        ])
    }

    func testEndsWaitingForInput() {
        let record = parseFixture()
        XCTAssertEqual(record.phase, .turnEnded)
        XCTAssertTrue(record.pendingTools.isEmpty)
        let status = StatusEngine.derive(record, liveness: .alive, now: date("2026-12-01T15:01:00Z"))
        XCTAssertEqual(status.status, .waiting)
    }

    func testPhasesStepByStep() {
        var record = newRecord()
        let parser = ClaudeLogParser(pricing: pricing)
        var phases: [ActivityPhase] = []
        for line in Fixtures.lines("\(Fixtures.claudeSessionID).jsonl") {
            if parser.consume(line, into: &record) { phases.append(record.phase) }
        }
        // prompt -> thinking -> Bash -> result -> Edit -> result -> Write -> result -> reply -> turn end
        let distinct = phases.reduce(into: [ActivityPhase]()) { if $0.last != $1 { $0.append($1) } }
        XCTAssertEqual(distinct, [.unknown, .awaitingModel, .streaming, .toolRunning, .awaitingModel, .toolRunning, .awaitingModel, .toolRunning, .awaitingModel, .turnEnded])
    }

    func testIrrelevantLinesAreSkipped() {
        var record = newRecord()
        let parser = ClaudeLogParser(pricing: pricing)
        let attachment = jsonLine(["type": "attachment", "timestamp": "2026-12-01T15:00:00Z", "attachment": ["type": "file", "content": String(repeating: "x", count: 10_000)]])
        XCTAssertFalse(parser.consume(attachment, into: &record))
        XCTAssertFalse(parser.consume(jsonLine(["type": "file-history-snapshot", "messageId": "m"]), into: &record))
        XCTAssertFalse(parser.consume(Data("{broken".utf8), into: &record))
        XCTAssertNil(record.lastActivityAt)
    }

    // MARK: - Status-relevant events

    func testApiErrorMessage() {
        var record = newRecord()
        let parser = ClaudeLogParser(pricing: pricing)
        parser.consume(user("Deploy it", at: "2026-12-01T10:00:00Z"), into: &record)
        let error = assistant(id: "e1", content: [["type": "text", "text": "API Error: 529 Overloaded"]], stop: "stop_sequence", at: "2026-12-01T10:00:30Z", model: "<synthetic>", extra: ["isApiErrorMessage": true])
        parser.consume(error, into: &record)
        XCTAssertEqual(record.phase, .apiError)
        XCTAssertEqual(record.lastErrorText, "API Error: 529 Overloaded")
        XCTAssertTrue(record.ledger.isEmpty, "synthetic messages cost nothing")

        let status = StatusEngine.derive(record, liveness: .alive, now: date("2026-12-01T10:01:00Z"))
        XCTAssertEqual(status.status, .errored)
        XCTAssertEqual(status.finishReason, .error)

        // A new prompt clears the error.
        parser.consume(user("Try again", at: "2026-12-01T10:02:00Z"), into: &record)
        XCTAssertEqual(record.phase, .awaitingModel)
        XCTAssertNil(record.lastErrorText)
    }

    func testInterruptedByUser() {
        var record = newRecord()
        let parser = ClaudeLogParser(pricing: pricing)
        parser.consume(user("Refactor everything", at: "2026-12-01T10:00:00Z"), into: &record)
        parser.consume(assistant(id: "a1", content: [["type": "tool_use", "id": "t1", "name": "Bash", "input": ["command": "make"]]], stop: "tool_use", at: "2026-12-01T10:00:05Z"), into: &record)
        parser.consume(user([["type": "text", "text": "[Request interrupted by user for tool use]"]], at: "2026-12-01T10:00:09Z"), into: &record)
        XCTAssertEqual(record.phase, .interrupted)
        XCTAssertTrue(record.pendingTools.isEmpty)
        XCTAssertEqual(record.turnCount, 1, "the interruption marker is not a prompt")
        let status = StatusEngine.derive(record, liveness: .alive, now: date("2026-12-01T10:00:20Z"))
        XCTAssertEqual(status.status, .waiting)
        XCTAssertEqual(status.detail, "Interrupted")
    }

    func testRejectedToolCountsAsInterrupted() {
        var record = newRecord()
        let parser = ClaudeLogParser(pricing: pricing)
        parser.consume(assistant(id: "a1", content: [["type": "tool_use", "id": "t1", "name": "Write", "input": ["file_path": "/a/b.txt"]]], stop: "tool_use", at: "2026-12-01T10:00:05Z"), into: &record)
        let rejection = user([["type": "tool_result", "tool_use_id": "t1", "is_error": true, "content": "The user doesn't want to proceed with this tool use. The tool use was rejected."]], at: "2026-12-01T10:00:10Z")
        parser.consume(rejection, into: &record)
        XCTAssertEqual(record.phase, .interrupted)
    }

    func testAskUserQuestionIsWaiting() {
        var record = newRecord()
        let parser = ClaudeLogParser(pricing: pricing)
        parser.consume(user("Set up the database", at: "2026-12-01T10:00:00Z"), into: &record)
        let ask = assistant(id: "a1", content: [["type": "tool_use", "id": "q1", "name": "AskUserQuestion", "input": ["questions": []]]], stop: "tool_use", at: "2026-12-01T10:00:05Z")
        parser.consume(ask, into: &record)
        XCTAssertEqual(record.phase, .askingUser)
        let status = StatusEngine.derive(record, liveness: .alive, now: date("2026-12-01T10:00:06Z"))
        XCTAssertEqual(status.status, .waiting)
        XCTAssertEqual(status.detail, "Asked you a question")
    }

    func testSlashCommandsAndLocalOutput() {
        var record = newRecord()
        let parser = ClaudeLogParser(pricing: pricing)
        parser.consume(user("<command-name>/review</command-name>\n<command-message>review</command-message>", at: "2026-12-01T10:00:00Z"), into: &record)
        XCTAssertEqual(record.phase, .awaitingModel)
        XCTAssertEqual(record.turnCount, 0)
        parser.consume(user("<local-command-stdout>Compacted</local-command-stdout>", at: "2026-12-01T10:00:01Z"), into: &record)
        XCTAssertEqual(record.phase, .turnEnded)
    }

    func testMetaPromptsAreIgnored() {
        var record = newRecord()
        let parser = ClaudeLogParser(pricing: pricing)
        parser.consume(user("Caveat: generated by a hook", at: "2026-12-01T10:00:00Z", extra: ["isMeta": true]), into: &record)
        XCTAssertEqual(record.turnCount, 0)
        XCTAssertNil(record.firstPrompt)
    }

    func testCustomTitleWinsOverAITitle() {
        var record = newRecord()
        let parser = ClaudeLogParser(pricing: pricing)
        parser.consume(jsonLine(["type": "ai-title", "aiTitle": "Generated", "sessionId": "s"]), into: &record)
        parser.consume(jsonLine(["type": "custom-title", "customTitle": "My title", "sessionId": "s"]), into: &record)
        XCTAssertEqual(record.displayTitle, "My title")
    }

    func testCacheWriteSplitAndLongContextTier() {
        var record = newRecord()
        let parser = ClaudeLogParser(pricing: pricing)
        let usage: [String: Any] = [
            "input_tokens": 2, "output_tokens": 1000,
            "cache_creation_input_tokens": 150_000, "cache_read_input_tokens": 0,
            "cache_creation": ["ephemeral_5m_input_tokens": 100_000, "ephemeral_1h_input_tokens": 50_000],
        ]
        parser.consume(assistant(id: "h1", content: [["type": "text", "text": "Hi"]], stop: "end_turn", at: "2026-12-01T10:00:00Z", model: "claude-haiku-5-5", usage: usage), into: &record)
        let entries = record.ledger.entries()
        XCTAssertEqual(entries.count, 1)
        XCTAssertEqual(entries.first?.tier, .long, "Haiku 5.5 prompts over 100K tokens bill at the long-context rate")
        XCTAssertEqual(entries.first?.usage.cacheWrite5m, 100_000)
        XCTAssertEqual(entries.first?.usage.cacheWrite1h, 50_000)
        let expected = dollars([(2, 0.5), (1000, 2.5), (100_000, 0.625), (50_000, 1.0)])
        XCTAssertEqual(pricing.cost(of: record.ledger).total, expected, accuracy: 1e-9)
    }

    func testFastModeTier() {
        var record = newRecord()
        let parser = ClaudeLogParser(pricing: pricing)
        let usage: [String: Any] = ["input_tokens": 1000, "output_tokens": 1000, "cache_creation_input_tokens": 0, "cache_read_input_tokens": 0, "speed": "fast"]
        parser.consume(assistant(id: "f1", content: [["type": "text", "text": "Hi"]], stop: "end_turn", at: "2026-12-01T10:00:00Z", usage: usage), into: &record)
        XCTAssertEqual(record.ledger.entries().first?.tier, .fast)
        XCTAssertEqual(pricing.cost(of: record.ledger).total, dollars([(1000, 4), (1000, 20)]) * 2, accuracy: 1e-9)
    }

    func testSubagentTranscriptOnlyAddsUsage() {
        var record = parseFixture()
        let before = record
        let parser = ClaudeLogParser(pricing: pricing, isAuxiliary: true)
        let line = assistant(id: "sub1", content: [["type": "tool_use", "id": "st1", "name": "Edit", "input": ["file_path": "/Users/demo/Projects/weather-app/README.md"]]], stop: "tool_use", at: "2026-12-01T15:05:00Z", extra: ["isSidechain": true, "cwd": "/somewhere/else"])
        parser.consume(line, into: &record)
        XCTAssertEqual(record.phase, before.phase, "sub-agent lines never change the parent's phase")
        XCTAssertEqual(record.startedAt, before.startedAt)
        XCTAssertEqual(record.cwd, before.cwd)
        XCTAssertEqual(record.toolCounts["Edit"], 2)
        XCTAssertEqual(record.ledger.total.output, before.ledger.total.output + 10)
    }

    func testPromptCleaning() {
        XCTAssertEqual(PromptText.clean("<system-reminder>x</system-reminder>  Hello\n\nworld "), "Hello world")
        XCTAssertEqual(PromptText.clean("<command-message>init</command-message>\n<command-name>/init</command-name>"), "/init")
        XCTAssertEqual(PromptText.clean("<system-reminder>only</system-reminder>"), "")
    }
}
