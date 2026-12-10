import Foundation

/// Parses Gemini CLI logs.
///
/// Two layouts are supported:
/// - Gemini CLI chat files (`~/.gemini/tmp/<project-hash>/chats/session-*.json`).
///   These are single JSON documents that the CLI rewrites as it goes, so they
///   cannot be read incrementally; they are small and re-read when they change.
/// - Antigravity CLI prompt history (`~/.gemini/antigravity-cli/history.jsonl`),
///   read incrementally. It records prompts only (no tokens or replies), so
///   sessions from it show activity but no cost.
public struct GeminiLogParser {
    public let pricing: PricingTable

    public init(pricing: PricingTable) {
        self.pricing = pricing
    }

    /// Largest chat file that will be parsed.
    public static let maxChatFileSize = 48 << 20

    // MARK: - Gemini CLI chat files

    /// Rebuilds `record` from a whole chat file.
    ///
    /// Gemini identifies projects by a SHA-256 hash of the project folder;
    /// `resolveProjectHash` maps it back to a folder when one is known.
    public func parseChat(_ data: Data, into record: inout SessionRecord, resolveProjectHash: (String) -> String? = { _ in nil }) {
        guard let object = JSONLineScanner.object(data) else { return }
        record.resetForReparse()

        if let started = LogTime.parse(any: object["startTime"]) {
            record.startedAt = started
            record.touch(started)
        }
        if let updated = LogTime.parse(any: object["lastUpdated"]) {
            record.touch(updated)
        }
        if let hash = object.string("projectHash"), !hash.isEmpty {
            if let path = resolveProjectHash(hash) {
                record.launchCwd = path
                record.cwd = path
            } else {
                record.projectLabel = "Gemini project \(hash.prefix(6))"
            }
        }

        let messages = object.array("messages") ?? []
        for case let message as [String: Any] in messages {
            let timestamp = LogTime.parse(any: message["timestamp"])
            record.touch(timestamp)
            let text = Self.text(of: message["content"])
            switch message.string("type") {
            case "user":
                if let text, !text.isEmpty {
                    let cleaned = PromptText.clean(text)
                    record.turnCount += 1
                    if record.firstPrompt == nil { record.firstPrompt = cleaned.clipped(600) }
                    record.lastPrompt = cleaned.clipped(600)
                }
                record.lastErrorText = nil
                record.turnStartedAt = timestamp ?? record.turnStartedAt
                record.pendingTools.removeAll()
                record.setPhase(.awaitingModel, at: timestamp)
            case "gemini", "model", "assistant":
                handleModelMessage(message, text: text, timestamp: timestamp, record: &record)
            case "error":
                record.lastErrorText = (text ?? "Gemini reported an error.").clipped(300)
                record.setPhase(.apiError, at: timestamp)
            default:
                break
            }
        }
    }

    private func handleModelMessage(_ message: [String: Any], text: String?, timestamp: Date?, record: inout SessionRecord) {
        let model = message.string("model") ?? record.currentModel ?? "gemini"
        record.currentModel = model
        if let text, !text.isEmpty { record.lastAssistantText = text.clipped(1200) }

        if let tokens = message.dict("tokens") {
            let input = tokens.int("input") + tokens.int("tool")
            let cached = tokens.int("cached")
            let usage = TokenUsage(
                input: max(0, input - cached),
                output: tokens.int("output") + tokens.int("thoughts"),
                cacheRead: cached,
                reasoning: tokens.int("thoughts")
            )
            let day = LogTime.dayKey(timestamp ?? record.lastActivityAt ?? Date())
            let tier = pricing.tier(for: model, promptTokens: usage.promptTokens, fast: false)
            let id = message.string("id") ?? "\(timestamp?.timeIntervalSince1970 ?? 0)"
            record.recordMessageUsage(id: id, usage: usage, model: model, day: day, tier: tier)
        }

        var running = false
        var asking = false
        for case let call as [String: Any] in message.array("toolCalls") ?? [] {
            let name = call.string("name") ?? "tool"
            let id = call.string("id")
            if record.countTool(name, id: id), let args = call.dict("args") {
                if let path = args.string("file_path") ?? args.string("absolute_path") ?? args.string("path"),
                   ["write_file", "replace", "edit", "edit_file"].contains(name) {
                    record.noteFileChange(path: path, kind: name == "write_file" ? .created : .edited)
                }
            }
            switch call.string("status") {
            case "executing", "scheduled", "validating":
                running = true
            case "awaiting_approval":
                asking = true
            default:
                break
            }
        }
        if asking {
            record.setPhase(.askingUser, at: timestamp)
        } else if running {
            record.setPhase(.toolRunning, at: timestamp)
        } else {
            record.setPhase(.turnEnded, at: timestamp)
        }
    }

    static func text(of content: Any?) -> String? {
        if let text = content as? String { return text }
        if let parts = content as? [Any] {
            let texts = parts.compactMap { ($0 as? [String: Any])?.string("text") }
            return texts.isEmpty ? nil : texts.joined(separator: "\n")
        }
        return nil
    }

    // MARK: - Antigravity prompt history

    /// One prompt from `history.jsonl`.
    public struct HistoryEntry: Sendable {
        public var conversationID: String
        public var prompt: String
        public var timestamp: Date?
        public var workspace: String?
    }

    public static func historyEntry(from line: Data) -> HistoryEntry? {
        guard let object = JSONLineScanner.object(line),
              let conversation = object.string("conversationId") ?? object.string("sessionId"),
              !conversation.isEmpty
        else { return nil }
        let prompt = object.string("display") ?? object.string("prompt") ?? ""
        return HistoryEntry(
            conversationID: conversation,
            prompt: prompt,
            timestamp: LogTime.parse(any: object["timestamp"]),
            workspace: object.string("workspace") ?? object.string("cwd")
        )
    }

    public static func apply(_ entry: HistoryEntry, to record: inout SessionRecord) {
        record.hasCompletionSignals = false
        record.touch(entry.timestamp)
        if let workspace = entry.workspace, !workspace.isEmpty {
            if record.launchCwd == nil { record.launchCwd = workspace }
            record.cwd = workspace
        }
        let cleaned = PromptText.clean(entry.prompt)
        if !cleaned.isEmpty {
            record.turnCount += 1
            if record.firstPrompt == nil { record.firstPrompt = cleaned.clipped(600) }
            record.lastPrompt = cleaned.clipped(600)
        }
        record.turnStartedAt = entry.timestamp ?? record.turnStartedAt
        record.setPhase(.awaitingModel, at: entry.timestamp)
    }
}
