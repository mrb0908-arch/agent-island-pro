import Foundation

/// Parses Claude Code session logs (`~/.claude/projects/<project>/<session>.jsonl`).
///
/// Each call handles one line and updates the session record in place.
/// Sub-agent transcripts (`<session>/subagents/agent-*.jsonl`) are parsed with
/// `isAuxiliary = true`: they add usage, tools and files but never change the
/// session's phase, prompts or start time.
public struct ClaudeLogParser {
    public let pricing: PricingTable
    public let isAuxiliary: Bool

    public init(pricing: PricingTable, isAuxiliary: Bool = false) {
        self.pricing = pricing
        self.isAuxiliary = isAuxiliary
    }

    /// Tools whose input names the file they create or edit.
    static let fileTools: [String: (key: String, kind: FileChange.Kind)] = [
        "Edit": ("file_path", .edited),
        "MultiEdit": ("file_path", .edited),
        "Write": ("file_path", .edited),
        "NotebookEdit": ("notebook_path", .edited),
    ]

    private static let interestingTypes: Set<String> = [
        "user", "assistant", "system", "ai-title", "custom-title", "summary", "queue-operation",
    ]

    /// Returns true if the line changed the record.
    @discardableResult
    public func consume(_ line: Data, into record: inout SessionRecord) -> Bool {
        guard let type = JSONLineScanner.topLevelString("type", in: line),
              Self.interestingTypes.contains(type),
              let object = JSONLineScanner.object(line)
        else { return false }

        let timestamp = object.string("timestamp").flatMap(LogTime.parse)

        switch type {
        case "ai-title":
            guard !isAuxiliary, let title = object.string("aiTitle"), !title.isEmpty else { return false }
            record.aiTitle = title.clipped(160)
            return true
        case "custom-title":
            guard !isAuxiliary, let title = object.string("customTitle"), !title.isEmpty else { return false }
            record.customTitle = title.clipped(160)
            return true
        case "summary":
            guard !isAuxiliary, record.aiTitle == nil, let title = object.string("summary"), !title.isEmpty else { return false }
            record.aiTitle = title.clipped(160)
            return true
        case "queue-operation":
            record.touch(timestamp, isAuxiliary: true)
            return true
        default:
            break
        }

        noteContext(object, timestamp: timestamp, record: &record)
        let sidechain = isAuxiliary || object.bool("isSidechain")

        switch type {
        case "assistant": handleAssistant(object, timestamp: timestamp, sidechain: sidechain, record: &record)
        case "user": handleUser(object, timestamp: timestamp, sidechain: sidechain, record: &record)
        case "system": handleSystem(object, timestamp: timestamp, sidechain: sidechain, record: &record)
        default: break
        }
        return true
    }

    private func noteContext(_ object: [String: Any], timestamp: Date?, record: inout SessionRecord) {
        record.touch(timestamp, isAuxiliary: isAuxiliary)
        guard !isAuxiliary else { return }
        if let cwd = object.string("cwd"), !cwd.isEmpty {
            if record.launchCwd == nil { record.launchCwd = cwd }
            record.cwd = cwd
        }
        if let branch = object.string("gitBranch"), !branch.isEmpty {
            record.gitBranch = branch
        }
    }

    // MARK: - Assistant

    private func handleAssistant(_ object: [String: Any], timestamp: Date?, sidechain: Bool, record: inout SessionRecord) {
        guard let message = object.dict("message") else { return }
        let model = message.string("model")
        let stopReason = message.string("stop_reason")
        let content = message.array("content") ?? []

        if model == "<synthetic>" {
            guard !sidechain else { return }
            if object.bool("isApiErrorMessage") {
                record.lastErrorText = (Self.firstText(in: content) ?? "The agent stopped on an API error.").clipped(300)
                record.pendingTools.removeAll()
                record.setPhase(.apiError, at: timestamp)
            } else {
                record.pendingTools.removeAll()
                record.setPhase(.turnEnded, at: timestamp)
            }
            return
        }

        if let model, !model.isEmpty, !sidechain {
            record.currentModel = model
        }

        if let usageObject = message.dict("usage"), let model, !model.isEmpty {
            let usage = Self.usage(from: usageObject)
            let fast = usageObject.string("speed") == "fast"
            let tier = pricing.tier(for: model, promptTokens: usage.promptTokens, fast: fast)
            let day = LogTime.dayKey(timestamp ?? record.lastActivityAt ?? Date())
            let messageID = message.string("id") ?? object.string("requestId") ?? object.string("uuid") ?? UUID().uuidString
            record.recordMessageUsage(id: messageID, usage: usage, model: model, day: day, tier: tier)
        }

        var sawToolUse = false
        for case let block as [String: Any] in content {
            switch block.string("type") {
            case "tool_use", "server_tool_use":
                sawToolUse = true
                let name = block.string("name") ?? "tool"
                let id = block.string("id")
                let isNew = record.countTool(name, id: id)
                if isNew, let spec = Self.fileTools[name], let input = block.dict("input"), let path = input.string(spec.key) {
                    record.noteFileChange(path: path, kind: spec.kind)
                }
                if !sidechain, block.string("type") == "tool_use",
                   !record.pendingTools.contains(where: { $0.id == (id ?? "") }) {
                    record.pendingTools.append(PendingTool(id: id ?? UUID().uuidString, name: name, since: timestamp))
                }
            case "text":
                if !sidechain, let text = block.string("text"), !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    record.lastAssistantText = text.clipped(1200)
                }
            default:
                break
            }
        }

        guard !sidechain else { return }
        let asking = record.pendingTools.contains { StatusEngine.askingTools.contains($0.name) }
        switch stopReason {
        case "tool_use":
            record.setPhase(asking ? .askingUser : .toolRunning, at: timestamp)
        case "end_turn", "stop_sequence", "max_tokens", "refusal", "model_context_window_exceeded":
            if sawToolUse {
                record.setPhase(asking ? .askingUser : .toolRunning, at: timestamp)
            } else {
                record.pendingTools.removeAll()
                record.setPhase(.turnEnded, at: timestamp)
            }
        default:
            // nil (still streaming) or pause_turn: the reply continues.
            record.setPhase(sawToolUse ? (asking ? .askingUser : .toolRunning) : .streaming, at: timestamp)
        }
    }

    static func usage(from object: [String: Any]) -> TokenUsage {
        var usage = TokenUsage()
        usage.input = object.int("input_tokens")
        usage.output = object.int("output_tokens")
        let cacheCreation = object.int("cache_creation_input_tokens")
        if let split = object.dict("cache_creation") {
            let fiveMinute = split.int("ephemeral_5m_input_tokens")
            let oneHour = split.int("ephemeral_1h_input_tokens")
            if fiveMinute + oneHour > 0 {
                usage.cacheWrite5m = fiveMinute
                usage.cacheWrite1h = oneHour
            } else {
                usage.cacheWrite5m = cacheCreation
            }
        } else {
            usage.cacheWrite5m = cacheCreation
        }
        usage.cacheRead = object.int("cache_read_input_tokens")
        usage.webSearches = object.dict("server_tool_use")?.int("web_search_requests") ?? 0
        usage.reasoning = object.dict("output_tokens_details")?.int("thinking_tokens") ?? 0
        return usage
    }

    static func firstText(in content: [Any]) -> String? {
        for case let block as [String: Any] in content where block.string("type") == "text" {
            if let text = block.string("text"), !text.isEmpty { return text }
        }
        return nil
    }

    // MARK: - User

    private func handleUser(_ object: [String: Any], timestamp: Date?, sidechain: Bool, record: inout SessionRecord) {
        guard !sidechain, let message = object.dict("message") else { return }
        var promptText: String?
        var toolResults: [(id: String, isError: Bool, text: String)] = []

        if let text = message["content"] as? String {
            promptText = text
        } else if let blocks = message["content"] as? [Any] {
            for case let block as [String: Any] in blocks {
                switch block.string("type") {
                case "tool_result":
                    toolResults.append((block.string("tool_use_id") ?? "", block.bool("is_error"), Self.toolResultText(block)))
                case "text":
                    if let text = block.string("text") {
                        promptText = promptText.map { $0 + "\n" + text } ?? text
                    }
                default:
                    break
                }
            }
        }

        if !toolResults.isEmpty {
            let ids = Set(toolResults.map(\.id))
            record.pendingTools.removeAll { ids.contains($0.id) }
            let rejected = toolResults.contains { $0.isError && ($0.text.contains("doesn't want to proceed") || $0.text.contains("tool use was rejected")) }
            if rejected {
                record.pendingTools.removeAll()
                record.setPhase(.interrupted, at: timestamp)
            } else if record.pendingTools.isEmpty {
                record.setPhase(.awaitingModel, at: timestamp)
            } else {
                let asking = record.pendingTools.contains { StatusEngine.askingTools.contains($0.name) }
                record.setPhase(asking ? .askingUser : .toolRunning, at: timestamp)
            }
            return
        }

        guard let raw = promptText?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return }

        if raw.hasPrefix("[Request interrupted by user") {
            record.pendingTools.removeAll()
            record.setPhase(.interrupted, at: timestamp)
            return
        }
        if object.bool("isMeta") { return }
        if raw.contains("<local-command-stdout>") || raw.contains("<local-command-stderr>") || raw.hasPrefix("<local-command") {
            record.setPhase(.turnEnded, at: timestamp)
            return
        }
        if raw.hasPrefix("<command-name>") || raw.hasPrefix("<command-message>") {
            record.turnStartedAt = timestamp ?? record.turnStartedAt
            record.setPhase(.awaitingModel, at: timestamp)
            return
        }

        let cleaned = PromptText.clean(raw)
        guard !cleaned.isEmpty else { return }
        record.turnCount += 1
        if record.firstPrompt == nil { record.firstPrompt = cleaned.clipped(600) }
        record.lastPrompt = cleaned.clipped(600)
        record.pendingTools.removeAll()
        record.lastErrorText = nil
        record.turnStartedAt = timestamp ?? record.turnStartedAt
        record.setPhase(.awaitingModel, at: timestamp)
    }

    static func toolResultText(_ block: [String: Any]) -> String {
        if let text = block["content"] as? String { return String(text.prefix(400)) }
        if let parts = block["content"] as? [Any] {
            for case let part as [String: Any] in parts {
                if let text = part.string("text") { return String(text.prefix(400)) }
            }
        }
        return ""
    }

    // MARK: - System

    private func handleSystem(_ object: [String: Any], timestamp: Date?, sidechain: Bool, record: inout SessionRecord) {
        guard !sidechain else { return }
        switch object.string("subtype") {
        case "turn_duration", "stop_hook_summary":
            // Written when a turn ends. If a hook makes the agent continue,
            // the next assistant line moves the phase on again.
            guard record.phase != .apiError, record.phase != .interrupted else { return }
            record.pendingTools.removeAll()
            record.setPhase(.turnEnded, at: timestamp)
        case "local_command":
            record.setPhase(.turnEnded, at: timestamp)
        case "api_error":
            let message = object.dict("error")?.string("message") ?? object.string("content") ?? "API error, retrying"
            record.lastErrorText = message.clipped(300)
        default:
            break
        }
    }
}

/// Cleans prompt text for display.
public enum PromptText {
    private static let blockTags = ["system-reminder", "command-message", "command-args", "local-command-caveat", "user-prompt-submit-hook"]

    public static func clean(_ text: String) -> String {
        var result = text
        for tag in blockTags {
            while let open = result.range(of: "<\(tag)>"),
                  let close = result.range(of: "</\(tag)>", range: open.upperBound..<result.endIndex) {
                result.removeSubrange(open.lowerBound..<close.upperBound)
            }
        }
        if let open = result.range(of: "<command-name>"), let close = result.range(of: "</command-name>", range: open.upperBound..<result.endIndex) {
            result = String(result[open.upperBound..<close.lowerBound])
        }
        let collapsed = result
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        return collapsed
    }
}
