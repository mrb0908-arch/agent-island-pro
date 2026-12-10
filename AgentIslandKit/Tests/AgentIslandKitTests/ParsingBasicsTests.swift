import XCTest
@testable import AgentIslandKit

final class JSONLineScannerTests: XCTestCase {
    func testFindsTopLevelType() {
        let line = Data(#"{"parentUuid":null,"type":"assistant","message":{"type":"message","content":[{"type":"text"}]}}"#.utf8)
        XCTAssertEqual(JSONLineScanner.topLevelString("type", in: line), "assistant")
    }

    func testIgnoresNestedKeysWithTheSameName() {
        let line = Data(#"{"message":{"type":"message"},"attachment":{"type":"file"},"type":"attachment"}"#.utf8)
        XCTAssertEqual(JSONLineScanner.topLevelString("type", in: line), "attachment")
    }

    func testIgnoresKeyNamesInsideStringValues() {
        let line = Data(#"{"content":"\"type\":\"user\"","type":"system"}"#.utf8)
        XCTAssertEqual(JSONLineScanner.topLevelString("type", in: line), "system")
    }

    func testDecodesEscapedValues() {
        let line = Data(#"{"type":"a\"bé"}"#.utf8)
        XCTAssertEqual(JSONLineScanner.topLevelString("type", in: line), "a\"bé")
    }

    func testMissingKeyAndBadInput() {
        XCTAssertNil(JSONLineScanner.topLevelString("type", in: Data(#"{"kind":"x"}"#.utf8)))
        XCTAssertNil(JSONLineScanner.topLevelString("type", in: Data("not json".utf8)))
        XCTAssertNil(JSONLineScanner.topLevelString("type", in: Data(#"{"type":12}"#.utf8)))
        XCTAssertNil(JSONLineScanner.topLevelString("type", in: Data(#"{"type":"unterminated"#.utf8)))
        XCTAssertNil(JSONLineScanner.topLevelString("type", in: Data()))
    }

    func testHandlesWhitespace() {
        let line = Data("  { \"a\" : [1, {\"type\": \"no\"}] ,\n \"type\" :  \"yes\" }".utf8)
        XCTAssertEqual(JSONLineScanner.topLevelString("type", in: line), "yes")
    }
}

final class IncrementalFileReaderTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = try makeTemporaryDirectory()
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    private func read(_ url: URL, from cursor: FileCursor?, chunkSize: Int = 1 << 20) throws -> (lines: [String], result: IncrementalFileReader.Result) {
        var lines: [String] = []
        let result = try IncrementalFileReader.readNewLines(atPath: url.path, cursor: cursor, chunkSize: chunkSize) {
            lines.append(String(decoding: $0, as: UTF8.self))
        }
        return (lines, result)
    }

    private func append(_ text: String, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(text.utf8))
        try handle.close()
    }

    func testReadsOnlyNewCompleteLines() throws {
        let url = directory.appendingPathComponent("log.jsonl")
        try Data("one\ntwo\npart".utf8).write(to: url)

        let first = try read(url, from: nil)
        XCTAssertEqual(first.lines, ["one", "two"])
        XCTAssertEqual(first.result.cursor.offset, 8, "the unfinished last line is left for later")
        XCTAssertFalse(first.result.didReset)

        try append("ial\nthree\n", to: url)
        let second = try read(url, from: first.result.cursor)
        XCTAssertEqual(second.lines, ["partial", "three"])
        XCTAssertEqual(second.result.cursor.offset, UInt64(try Data(contentsOf: url).count))

        let third = try read(url, from: second.result.cursor)
        XCTAssertEqual(third.lines, [])
        XCTAssertEqual(third.result.bytesRead, 0, "nothing new means nothing is read")
    }

    func testSmallChunksAndEmptyLines() throws {
        let url = directory.appendingPathComponent("log.jsonl")
        let text = (1...50).map { "{\"n\":\($0),\"pad\":\"\(String(repeating: "x", count: $0))\"}" }.joined(separator: "\n\n") + "\n"
        try Data(text.utf8).write(to: url)
        let all = try read(url, from: nil, chunkSize: 7)
        XCTAssertEqual(all.lines.count, 50)
        XCTAssertEqual(all.lines.last, "{\"n\":50,\"pad\":\"\(String(repeating: "x", count: 50))\"}")
    }

    func testRestartsWhenFileIsReplacedOrTruncated() throws {
        let url = directory.appendingPathComponent("log.jsonl")
        try Data("a\nb\nc\n".utf8).write(to: url)
        let first = try read(url, from: nil)

        // Truncated in place.
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 0)
        try handle.close()
        try append("x\n", to: url)
        let afterTruncate = try read(url, from: first.result.cursor)
        XCTAssertTrue(afterTruncate.result.didReset)
        XCTAssertEqual(afterTruncate.lines, ["x"])

        // Replaced with a new file (new inode).
        let replacement = directory.appendingPathComponent("new.jsonl")
        try Data("y\nz\n".utf8).write(to: replacement)
        try FileManager.default.removeItem(at: url)
        try FileManager.default.moveItem(at: replacement, to: url)
        let afterReplace = try read(url, from: afterTruncate.result.cursor)
        XCTAssertTrue(afterReplace.result.didReset)
        XCTAssertEqual(afterReplace.lines, ["y", "z"])
    }

    func testMissingFileThrows() {
        XCTAssertThrowsError(try IncrementalFileReader.readNewLines(atPath: directory.appendingPathComponent("nope").path, cursor: nil) { _ in })
    }
}

final class LogTimeTests: XCTestCase {
    func testParsesRFC3339Variants() {
        let reference = Date(timeIntervalSince1970: 1_765_296_000) // 2025-12-09T16:00:00Z
        XCTAssertEqual(LogTime.parse("2025-12-09T16:00:00Z"), reference)
        XCTAssertEqual(LogTime.parse("2025-12-09T16:00:00.000Z"), reference)
        XCTAssertEqual(LogTime.parse("2025-12-09T11:00:00-05:00"), reference)
        XCTAssertEqual(LogTime.parse("2025-12-09T17:00:00+0100"), reference)
        XCTAssertEqual(LogTime.parse("2025-12-09 16:00:00Z"), reference)
        XCTAssertEqual(LogTime.parse("2025-12-09T16:00:00.250Z")!.timeIntervalSince1970, 1_765_296_000.25, accuracy: 0.0001)
    }

    func testMatchesFoundationParser() {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        for string in ["2024-02-29T23:59:59.999Z", "1999-01-01T00:00:00.000Z", "2026-12-09T20:59:26.123Z", "2100-03-01T12:00:00.500Z"] {
            let expected = formatter.date(from: string)!
            XCTAssertEqual(LogTime.parse(string)!.timeIntervalSince1970, expected.timeIntervalSince1970, accuracy: 0.001, string)
        }
    }

    func testRejectsGarbage() {
        XCTAssertNil(LogTime.parse(""))
        XCTAssertNil(LogTime.parse("yesterday"))
        XCTAssertNil(LogTime.parse("2025-13-01T00:00:00Z"))
        XCTAssertNil(LogTime.parse("2025-12-09"))
    }

    func testEpochNumbers() {
        XCTAssertEqual(LogTime.parse(any: 1_765_296_000), Date(timeIntervalSince1970: 1_765_296_000))
        XCTAssertEqual(LogTime.parse(any: 1_765_296_000_000), Date(timeIntervalSince1970: 1_765_296_000))
        XCTAssertEqual(LogTime.parse(any: "1765296000"), Date(timeIntervalSince1970: 1_765_296_000))
        XCTAssertNil(LogTime.parse(any: nil))
        XCTAssertNil(LogTime.parse(any: 0))
    }

    func testDayKeys() {
        let instant = LogTime.parse("2026-12-09T03:30:00Z")!
        XCTAssertEqual(LogTime.dayKey(instant, timeZone: TimeZone(identifier: "UTC")!), "2026-12-09")
        XCTAssertEqual(LogTime.dayKey(instant, timeZone: TimeZone(identifier: "America/New_York")!), "2026-12-08")
        XCTAssertEqual(LogTime.dayKey(instant, timeZone: TimeZone(identifier: "Asia/Tokyo")!), "2026-12-09")

        let calendar = Calendar.current
        let start = LogTime.date(fromDayKey: "2026-12-09")!
        XCTAssertEqual(calendar.component(.day, from: start), 9)
        XCTAssertEqual(LogTime.dayKey(start), "2026-12-09")
        XCTAssertNil(LogTime.date(fromDayKey: "bad"))
    }
}

final class FormatTests: XCTestCase {
    func testCost() {
        XCTAssertEqual(Format.cost(0), "$0.00")
        XCTAssertEqual(Format.cost(0.004), "<$0.01")
        XCTAssertEqual(Format.cost(4.214), "$4.21")
        XCTAssertEqual(Format.cost(1204.4), "$1,204")
    }

    func testTokens() {
        XCTAssertEqual(Format.tokens(980), "980")
        XCTAssertEqual(Format.tokens(12_400), "12K")
        XCTAssertEqual(Format.tokens(1_240), "1.2K")
        XCTAssertEqual(Format.tokens(3_100_000), "3.1M")
        XCTAssertEqual(Format.tokens(2_500_000_000), "2.5B")
    }

    func testDurations() {
        XCTAssertEqual(Format.duration(12), "12s")
        XCTAssertEqual(Format.duration(252), "4m 12s")
        XCTAssertEqual(Format.duration(25 * 60 + 3), "25m")
        XCTAssertEqual(Format.duration(4080), "1h 8m")
        XCTAssertEqual(Format.duration(3 * 86_400 + 7200), "3d 2h")
        XCTAssertEqual(Format.duration(-5), "0s")
        XCTAssertEqual(Format.clock(42), "0:42")
        XCTAssertEqual(Format.clock(3 * 3600 + 8 * 60 + 3), "3:08:03")
        let now = Date()
        XCTAssertEqual(Format.ago(now.addingTimeInterval(-10), now: now), "just now")
        XCTAssertEqual(Format.ago(now.addingTimeInterval(-252), now: now), "4m ago")
        XCTAssertEqual(Format.ago(nil, now: now), "—")
    }

    func testModelNames() {
        XCTAssertEqual(ModelNames.displayName(for: "claude-opus-5-5"), "Opus 5.5")
        XCTAssertEqual(ModelNames.displayName(for: "claude-sonnet-4-5-20250929"), "Sonnet 4.5")
        XCTAssertEqual(ModelNames.displayName(for: "claude-haiku-5-5"), "Haiku 5.5")
        XCTAssertEqual(ModelNames.displayName(for: "gpt-5.5"), "GPT-5.5")
        XCTAssertEqual(ModelNames.displayName(for: "gpt-5.3-codex"), "GPT-5.3 Codex")
        XCTAssertEqual(ModelNames.displayName(for: "gemini-3.1-pro"), "Gemini 3.1 Pro")
        XCTAssertEqual(ModelNames.displayName(for: "gemini-2.5-flash-lite"), "Gemini 2.5 Flash Lite")
    }
}
