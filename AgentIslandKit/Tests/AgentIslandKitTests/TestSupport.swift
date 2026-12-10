import Foundation
import XCTest
@testable import AgentIslandKit

enum Fixtures {
    static let claudeSessionID = "3f2a8c1e-9b4d-4c7a-8e21-5d6f7a8b9c0d"
    static let codexSessionID = "0199a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b"
    static let codexFileName = "rollout-2026-12-02T09-00-00-0199a1b2-c3d4-7e5f-8a9b-0c1d2e3f4a5b.jsonl"
    static let geminiChatFileName = "session-2026-12-03T16-00-1a2b3c4d.json"

    static func url(_ name: String) -> URL {
        let ext = (name as NSString).pathExtension
        let stem = (name as NSString).deletingPathExtension
        guard let url = Bundle.module.url(forResource: stem, withExtension: ext, subdirectory: "Fixtures") else {
            fatalError("Missing fixture \(name)")
        }
        return url
    }

    static func data(_ name: String) -> Data {
        // swiftlint:disable:next force_try
        try! Data(contentsOf: url(name))
    }

    static func lines(_ name: String) -> [Data] {
        data(name).split(separator: 0x0A).map { Data($0) }
    }

    static var pricing: PricingTable {
        // swiftlint:disable:next force_try
        try! PricingStore.bundledDefaults()
    }
}

/// Builds one JSON log line.
func jsonLine(_ object: [String: Any]) -> Data {
    // swiftlint:disable:next force_try
    try! JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])
}

/// Dollars for (tokens, dollars per million tokens) pairs.
func dollars(_ items: [(tokens: Double, perMillion: Double)]) -> Double {
    var total = 0.0
    for item in items { total += item.tokens * item.perMillion }
    return total / 1_000_000
}

func date(_ string: String) -> Date {
    guard let date = LogTime.parse(string) else { fatalError("Bad date \(string)") }
    return date
}

/// A clock tests can move by hand.
final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var current: Date

    init(_ start: Date) { current = start }

    var now: Date {
        lock.lock(); defer { lock.unlock() }
        return current
    }

    func set(_ date: Date) {
        lock.lock(); current = date; lock.unlock()
    }

    func advance(_ seconds: TimeInterval) {
        lock.lock(); current = current.addingTimeInterval(seconds); lock.unlock()
    }
}

/// Thread-safe box for values written from the monitor's queue.
final class Locked<Value>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Value

    init(_ value: Value) { self.value = value }

    func get() -> Value {
        lock.lock(); defer { lock.unlock() }
        return value
    }

    func set(_ newValue: Value) {
        lock.lock(); value = newValue; lock.unlock()
    }

    func mutate(_ body: (inout Value) -> Void) {
        lock.lock(); body(&value); lock.unlock()
    }
}

func makeTemporaryDirectory(_ name: String = "AgentIslandTests") throws -> URL {
    let url = FileManager.default.temporaryDirectory
        .appendingPathComponent(name)
        .appendingPathComponent(UUID().uuidString, isDirectory: true)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

/// A minimal snapshot for engine tests.
func makeSnapshot(
    id: String = "claude:s1",
    project: String = "weather-app",
    status: SessionStatus,
    finishReason: FinishReason? = nil,
    phaseSince: Date? = nil,
    startedAt: Date? = nil,
    lastActivityAt: Date? = nil,
    cost: Double = 1.25,
    isSubagent: Bool = false,
    statusDetail: String? = nil,
    lastError: String? = nil
) -> SessionSnapshot {
    SessionSnapshot(
        id: id,
        agent: .claude,
        sessionId: String(id.split(separator: ":").last ?? ""),
        projectName: project,
        projectPath: "/Users/demo/Projects/\(project)",
        title: "Test session",
        status: status,
        statusDetail: statusDetail,
        finishReason: finishReason,
        liveness: .unknown,
        processID: nil,
        startedAt: startedAt,
        lastActivityAt: lastActivityAt,
        turnStartedAt: nil,
        phaseSince: phaseSince,
        finishedAt: nil,
        model: "claude-opus-5-5",
        models: ["claude-opus-5-5"],
        usage: TokenUsage(),
        cost: cost,
        costByDay: [:],
        costByModel: [:],
        unpricedModels: [],
        usesEstimatedPrices: false,
        turnCount: 1,
        toolCounts: [:],
        filesChanged: [],
        firstPrompt: nil,
        lastMessage: nil,
        lastError: lastError,
        gitBranch: nil,
        isSubagent: isSubagent,
        parentSessionId: nil,
        subagentCount: 0,
        summaryPath: nil,
        sourcePath: "/tmp/\(id).jsonl"
    )
}

extension XCTestCase {
    /// Polls `condition` until it is true or the timeout passes.
    func waitUntil(
        timeout: TimeInterval = 10,
        _ message: @autoclosure () -> String = "condition",
        file: StaticString = #filePath,
        line: UInt = #line,
        poll: () -> Void = {},
        _ condition: () -> Bool
    ) {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            poll()
            if condition() { return }
            RunLoop.current.run(until: Date().addingTimeInterval(0.05))
        }
        XCTFail("Timed out waiting for \(message())", file: file, line: line)
    }
}
