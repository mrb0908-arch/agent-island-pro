import Foundation

/// Writes a realistic Claude Code session log step by step.
///
/// Used by the tests and by the app's test mode to drive the golden path
/// (a session appears, its status changes, notifications fire) through the
/// real file watcher, parser and UI.
public struct GoldenPathScript: Sendable {
    public let projectsRoot: URL
    public let projectPath: String
    public let sessionID: String
    public let model: String

    public init(
        projectsRoot: URL,
        projectPath: String = "/Users/demo/Projects/island-demo",
        sessionID: String = "6f1c2a9e-5b7d-4e0a-9c3f-2d8e4b1a7c55",
        model: String = "claude-opus-5-5"
    ) {
        self.projectsRoot = projectsRoot
        self.projectPath = projectPath
        self.sessionID = sessionID
        self.model = model
    }

    public var recordID: String { "claude:\(sessionID)" }
    public var projectName: String { (projectPath as NSString).lastPathComponent }

    public var projectDirectory: URL {
        let encoded = projectPath.map { $0.isLetter || $0.isNumber ? String($0) : "-" }.joined()
        return projectsRoot.appendingPathComponent(encoded, isDirectory: true)
    }

    public var fileURL: URL {
        projectDirectory.appendingPathComponent("\(sessionID).jsonl")
    }

    /// A fake running `claude` process for this session.
    public func process(startedAt: Date) -> AgentProcess {
        AgentProcess(
            pid: 424_242,
            parentPID: 1,
            agent: .claude,
            executablePath: "/usr/local/bin/claude",
            arguments: ["claude"],
            workingDirectory: projectPath,
            startedAt: startedAt,
            ttyName: nil
        )
    }

    static func timestamp(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }

    private func base(_ type: String, _ date: Date) -> [String: Any] {
        [
            "type": type,
            "sessionId": sessionID,
            "cwd": projectPath,
            "gitBranch": "main",
            "timestamp": Self.timestamp(date),
            "uuid": UUID().uuidString.lowercased(),
            "isSidechain": false,
        ]
    }

    private func usage(input: Int, output: Int, cacheWrite: Int, cacheRead: Int) -> [String: Any] {
        [
            "input_tokens": input,
            "output_tokens": output,
            "cache_creation_input_tokens": cacheWrite,
            "cache_read_input_tokens": cacheRead,
            "cache_creation": ["ephemeral_5m_input_tokens": cacheWrite, "ephemeral_1h_input_tokens": 0],
            "service_tier": "standard",
        ]
    }

    /// Step 1: the user asks for something; the agent starts a command. Status: working.
    public func startLines(at date: Date) -> [[String: Any]] {
        var prompt = base("user", date)
        prompt["message"] = ["role": "user", "content": "Add a dark mode toggle to the settings screen"]

        var reply = base("assistant", date.addingTimeInterval(2))
        reply["requestId"] = "req_golden_1"
        reply["message"] = [
            "id": "msg_golden_1",
            "type": "message",
            "role": "assistant",
            "model": model,
            "stop_reason": "tool_use",
            "content": [
                ["type": "text", "text": "I'll look at the settings screen first."],
                ["type": "tool_use", "id": "toolu_golden_1", "name": "Bash", "input": ["command": "ls Sources"]],
            ],
            "usage": usage(input: 1_200, output: 340, cacheWrite: 18_000, cacheRead: 0),
        ] as [String: Any]
        return [prompt, reply]
    }

    /// Step 2: the command finishes, the agent edits a file and ends its turn. Status: waiting for input.
    public func turnEndLines(at date: Date) -> [[String: Any]] {
        var result = base("user", date)
        result["message"] = ["role": "user", "content": [
            ["type": "tool_result", "tool_use_id": "toolu_golden_1", "content": "App.swift\nSettingsView.swift"],
        ]]

        var edit = base("assistant", date.addingTimeInterval(1))
        edit["requestId"] = "req_golden_2"
        edit["message"] = [
            "id": "msg_golden_2",
            "type": "message",
            "role": "assistant",
            "model": model,
            "stop_reason": "tool_use",
            "content": [
                ["type": "tool_use", "id": "toolu_golden_2", "name": "Edit", "input": [
                    "file_path": projectPath + "/Sources/SettingsView.swift",
                    "old_string": "Form {",
                    "new_string": "Form {\n    Toggle(\"Dark mode\", isOn: $darkMode)",
                ]],
            ],
            "usage": usage(input: 900, output: 220, cacheWrite: 1_500, cacheRead: 18_000),
        ] as [String: Any]

        var editResult = base("user", date.addingTimeInterval(2))
        editResult["message"] = ["role": "user", "content": [
            ["type": "tool_result", "tool_use_id": "toolu_golden_2", "content": "The file was updated."],
        ]]

        var done = base("assistant", date.addingTimeInterval(3))
        done["requestId"] = "req_golden_3"
        done["message"] = [
            "id": "msg_golden_3",
            "type": "message",
            "role": "assistant",
            "model": model,
            "stop_reason": "end_turn",
            "content": [["type": "text", "text": "Added a Dark mode toggle to SettingsView. Want me to persist it with AppStorage?"]],
            "usage": usage(input: 400, output: 180, cacheWrite: 600, cacheRead: 19_500),
        ] as [String: Any]

        var duration = base("system", date.addingTimeInterval(3))
        duration["subtype"] = "turn_duration"
        duration["durationMs"] = 9_000
        duration["isMeta"] = true
        return [result, edit, editResult, done, duration]
    }

    public func writeStart(at date: Date = Date()) throws {
        try append(startLines(at: date))
    }

    public func writeTurnEnd(at date: Date = Date()) throws {
        try append(turnEndLines(at: date))
    }

    /// Appends JSON lines to the session file, creating it if needed.
    public func append(_ lines: [[String: Any]]) throws {
        try FileManager.default.createDirectory(at: projectDirectory, withIntermediateDirectories: true)
        var data = Data()
        for line in lines {
            data.append(try JSONSerialization.data(withJSONObject: line, options: [.sortedKeys]))
            data.append(0x0A)
        }
        if FileManager.default.fileExists(atPath: fileURL.path) {
            let handle = try FileHandle(forWritingTo: fileURL)
            defer { try? handle.close() }
            try handle.seekToEnd()
            try handle.write(contentsOf: data)
        } else {
            try data.write(to: fileURL)
        }
    }

    /// Expected estimated cost of the full script at the default prices.
    public static func expectedCost(pricing: PricingTable, model: String = "claude-opus-5-5") -> Double {
        let usage = TokenUsage(input: 2_500, output: 740, cacheWrite5m: 20_100, cacheWrite1h: 0, cacheRead: 37_500)
        return pricing.cost(of: usage, model: model) ?? 0
    }
}
