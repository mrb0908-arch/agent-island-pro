import Foundation

/// Parses Codex rollout logs (`~/.codex/sessions/YYYY/MM/DD/rollout-*.jsonl`).
///
/// Token usage comes from per-response `token_usage_record` lines when the
/// log has them (each response counted once, by response id). Older logs
/// without those lines fall back to the `last_token_usage` of `token_count`
/// events. Cumulative totals are not used: they reset between context windows.
public struct CodexLogParser {
    public let pricing: PricingTable

    public init(pricing: PricingTable) {
        self.pricing = pricing
    }

    private static let interestingTypes: Set<String> = [
        "session_meta", "turn_context", "event_msg", "response_item", "token_usage_record",
        // Flat items written by early Codex versions.
        "message", "function_call", "function_call_output", "custom_tool_call", "custom_tool_call_output",
    ]

    @discardableResult
    public func consume(_ line: Data, into record: inout SessionRecord) -> Bool {
        guard let type = JSONLineScanner.topLevelString("type", in: line),
              Self.interestingTypes.contains(type),
              let object = JSONLineScanner.object(line)
        else { return false }

        let timestamp = LogTime.parse(any: object["timestamp"])
        record.touch(timestamp)
        let payload = object.dict("payload") ?? object

        switch type {
        case "session_meta":
            handleSessionMeta(payload, timestamp: timestamp, record: &record)
        case "turn_context":
            if let model = payload.string("model"), !model.isEmpty { record.currentModel = model }
            if let cwd = payload.string("cwd"), !cwd.isEmpty {
                if record.launchCwd == nil { record.launchCwd = cwd }
                record.cwd = cwd
            }
        case "event_msg":
            handleEvent(payload, timestamp: timestamp, record: &record)
        case "token_usage_record":
            handleUsageRecord(payload, timestamp: timestamp, record: &record)
        default:
            handleItem(payload, timestamp: timestamp, record: &record)
        }
        return true
    }

    // MARK: - Session metadata

    private func handleSessionMeta(_ payload: [String: Any], timestamp: Date?, record: inout SessionRecord) {
        if let started = LogTime.parse(any: payload["timestamp"]) {
            record.startedAt = min(record.startedAt ?? started, started)
        }
        if let cwd = payload.string("cwd"), !cwd.isEmpty {
            if record.launchCwd == nil { record.launchCwd = cwd }
            record.cwd = record.cwd ?? cwd
        }
        if let branch = payload.dict("git")?.string("branch"), !branch.isEmpty {
            record.gitBranch = branch
        }
        if let parent = payload.string("parent_thread_id"), !parent.isEmpty {
            record.isSubagent = true
            record.parentSessionId = parent
        } else if payload.dict("source")?["subagent"] != nil {
            record.isSubagent = true
        }
        if let nickname = payload.string("agent_nickname"), !nickname.isEmpty, record.customTitle == nil {
            record.customTitle = nickname.clipped(80)
        }
    }

    // MARK: - Events

    private func handleEvent(_ payload: [String: Any], timestamp: Date?, record: inout SessionRecord) {
        switch payload.string("type") {
        case "task_started":
            record.pendingTools.removeAll()
            record.lastErrorText = nil
            record.turnStartedAt = timestamp ?? record.turnStartedAt
            record.setPhase(.awaitingModel, at: timestamp)
        case "task_complete":
            record.pendingTools.removeAll()
            if let text = payload.string("last_agent_message"), !text.isEmpty {
                record.lastAssistantText = text.clipped(1200)
            }
            record.setPhase(.turnEnded, at: timestamp)
        case "turn_aborted":
            record.pendingTools.removeAll()
            record.setPhase(.interrupted, at: timestamp)
        case "token_count":
            guard let last = payload.dict("info")?.dict("last_token_usage") else { return }
            let usage = Self.usage(from: last)
            let model = record.currentModel ?? "gpt-6"
            let day = LogTime.dayKey(timestamp ?? record.lastActivityAt ?? Date())
            let tier = pricing.tier(for: model, promptTokens: usage.promptTokens, fast: false)
            record.fallbackLedger.add(usage, model: model, day: day, tier: tier)
        case "item_completed":
            if let item = payload.dict("item") { handleCompletedItem(item, timestamp: timestamp, record: &record) }
        case "user_message":
            if let text = payload.string("message") { notePrompt(text, timestamp: timestamp, record: &record) }
        case "agent_message":
            if let text = payload.string("message"), !text.isEmpty { record.lastAssistantText = text.clipped(1200) }
        case "error":
            record.lastErrorText = (payload.string("message") ?? "Codex reported an error.").clipped(300)
            record.pendingTools.removeAll()
            record.setPhase(.apiError, at: timestamp)
        case "stream_error":
            record.lastErrorText = (payload.string("message") ?? "Connection problem, retrying").clipped(300)
        case "exec_approval_request", "apply_patch_approval_request", "request_user_input", "elicitation_request":
            record.setPhase(.askingUser, at: timestamp)
        case "exec_command_begin":
            record.setPhase(.toolRunning, at: timestamp)
        case "exec_command_end", "patch_apply_end":
            record.setPhase(.awaitingModel, at: timestamp)
        default:
            break
        }
    }

    private func handleCompletedItem(_ item: [String: Any], timestamp: Date?, record: inout SessionRecord) {
        switch item.string("type") {
        case "UserMessage":
            if let text = Self.text(of: item) { notePrompt(text, timestamp: timestamp, record: &record) }
        case "AgentMessage":
            if let text = Self.text(of: item), !text.isEmpty { record.lastAssistantText = text.clipped(1200) }
        case "FileChange":
            guard let changes = item.dict("changes") else { return }
            for (path, value) in changes.sorted(by: { $0.key < $1.key }) {
                let kind: FileChange.Kind
                switch (value as? [String: Any])?.string("type") {
                case "add": kind = .created
                case "delete": kind = .deleted
                default: kind = .edited
                }
                record.noteFileChange(path: path, kind: kind)
            }
        default:
            break
        }
    }

    private func notePrompt(_ raw: String, timestamp: Date?, record: inout SessionRecord) {
        let cleaned = PromptText.clean(raw)
        guard !cleaned.isEmpty else { return }
        record.turnCount += 1
        if record.firstPrompt == nil { record.firstPrompt = cleaned.clipped(600) }
        record.lastPrompt = cleaned.clipped(600)
    }

    static func text(of item: [String: Any]) -> String? {
        if let text = item.string("text") { return text }
        guard let content = item.array("content") else { return nil }
        let parts = content.compactMap { ($0 as? [String: Any])?.string("text") }
        return parts.isEmpty ? nil : parts.joined(separator: "\n")
    }

    // MARK: - Response items

    private func handleItem(_ payload: [String: Any], timestamp: Date?, record: inout SessionRecord) {
        switch payload.string("type") {
        case "function_call", "custom_tool_call", "local_shell_call":
            let name = payload.string("name") ?? (payload.string("type") == "local_shell_call" ? "shell" : "tool")
            let callID = payload.string("call_id") ?? payload.string("id")
            let isNew = record.countTool(name, id: callID)
            if isNew, name == "apply_patch" {
                let patch = payload.string("input") ?? payload.string("arguments") ?? ""
                for change in Self.filesInPatch(patch) { record.noteFileChange(path: change.path, kind: change.kind) }
            }
            if !record.pendingTools.contains(where: { $0.id == (callID ?? "") }) {
                record.pendingTools.append(PendingTool(id: callID ?? UUID().uuidString, name: name, since: timestamp))
            }
            let asking = StatusEngine.askingTools.contains(name) || name.hasPrefix("request_user_input")
            record.setPhase(asking ? .askingUser : .toolRunning, at: timestamp)
        case "function_call_output", "custom_tool_call_output", "local_shell_call_output":
            if let callID = payload.string("call_id") {
                record.pendingTools.removeAll { $0.id == callID }
            }
            if record.pendingTools.isEmpty {
                record.setPhase(.awaitingModel, at: timestamp)
            }
        case "message":
            guard payload.string("role") == "assistant", let content = payload.array("content") else { return }
            let text = content.compactMap { ($0 as? [String: Any])?.string("text") }.joined(separator: "\n")
            if !text.isEmpty { record.lastAssistantText = text.clipped(1200) }
        default:
            break
        }
    }

    private func handleUsageRecord(_ payload: [String: Any], timestamp: Date?, record: inout SessionRecord) {
        guard let usageObject = payload.dict("usage") else { return }
        let usage = Self.usage(from: usageObject)
        let model = payload.string("model") ?? record.currentModel ?? "gpt-6"
        let day = LogTime.dayKey(timestamp ?? record.lastActivityAt ?? Date())
        let tier = pricing.tier(for: model, promptTokens: usage.promptTokens, fast: false)
        let id = payload.string("response_id") ?? "\(payload.string("turn_id") ?? "turn")-\(timestamp?.timeIntervalSince1970 ?? 0)"
        record.recordMessageUsage(id: id, usage: usage, model: model, day: day, tier: tier)
    }

    /// OpenAI usage counts cached input inside `input_tokens`; split it out.
    static func usage(from object: [String: Any]) -> TokenUsage {
        let input = object.int("input_tokens")
        let cached = object.int("cached_input_tokens")
        let cacheWrite = object.int("cache_write_input_tokens")
        return TokenUsage(
            input: max(0, input - cached - cacheWrite),
            output: object.int("output_tokens"),
            cacheWrite5m: cacheWrite,
            cacheWrite1h: 0,
            cacheRead: cached,
            reasoning: object.int("reasoning_output_tokens"),
            webSearches: 0
        )
    }

    /// File paths named in an `apply_patch` body.
    static func filesInPatch(_ patch: String) -> [(path: String, kind: FileChange.Kind)] {
        var result: [(String, FileChange.Kind)] = []
        // Function-call arguments arrive JSON-encoded; unescape newlines first.
        let text = patch.contains("\\n") && !patch.contains("\n") ? patch.replacingOccurrences(of: "\\n", with: "\n") : patch
        for line in text.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("*** Add File: ") {
                result.append((String(trimmed.dropFirst("*** Add File: ".count)), .created))
            } else if trimmed.hasPrefix("*** Update File: ") {
                result.append((String(trimmed.dropFirst("*** Update File: ".count)), .edited))
            } else if trimmed.hasPrefix("*** Delete File: ") {
                result.append((String(trimmed.dropFirst("*** Delete File: ".count)), .deleted))
            } else if trimmed.hasPrefix("*** Move to: ") {
                result.append((String(trimmed.dropFirst("*** Move to: ".count)), .created))
            }
        }
        return result.map { (path: $0.0.trimmingCharacters(in: CharacterSet(charactersIn: "\"' ")), kind: $0.1) }
    }
}
