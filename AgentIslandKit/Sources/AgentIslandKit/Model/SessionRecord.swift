import Foundation

/// What the log says the agent is doing right now.
public enum ActivityPhase: String, Codable, Sendable {
    /// Nothing decisive seen yet.
    case unknown
    /// A prompt or tool result was sent; the model is producing its reply.
    case awaitingModel
    /// The model is mid-reply.
    case streaming
    /// A tool call was issued and has no result yet.
    case toolRunning
    /// The agent asked the user something (a question, a plan to approve, an approval prompt).
    case askingUser
    /// The agent finished its turn and is waiting for the next prompt.
    case turnEnded
    /// The user interrupted the turn.
    case interrupted
    /// The agent stopped on an API or account error.
    case apiError
}

/// A tool call that has been issued but has no result yet.
public struct PendingTool: Codable, Hashable, Sendable {
    public var id: String
    public var name: String
    public var since: Date?

    public init(id: String, name: String, since: Date?) {
        self.id = id
        self.name = name
        self.since = since
    }
}

/// A file the agent created, edited or deleted.
public struct FileChange: Codable, Hashable, Sendable, Identifiable {
    public enum Kind: String, Codable, Sendable {
        case created, edited, deleted
    }

    public var id: String { path }
    public var path: String
    public var kind: Kind
    public var edits: Int

    public init(path: String, kind: Kind, edits: Int = 1) {
        self.path = path
        self.kind = kind
        self.edits = edits
    }
}

/// Usage recorded for one model response, kept briefly so repeated log lines
/// for the same response are not counted twice.
public struct MessageUsage: Codable, Hashable, Sendable {
    public var id: String
    public var model: String
    public var day: String
    public var tier: PriceTier
    public var usage: TokenUsage
}

/// Everything Agent Island has learned about one session from its logs.
///
/// Records are value types, persisted between launches together with each
/// log file's read offset, so a log is never read from the start twice.
public struct SessionRecord: Codable, Sendable, Identifiable {
    public var id: String
    public var agent: AgentKind
    public var sessionId: String
    public var sourcePath: String

    public var cwd: String?
    public var launchCwd: String?
    /// Name to show when no project folder is known.
    public var projectLabel: String?
    public var gitBranch: String?
    public var customTitle: String?
    public var aiTitle: String?
    public var firstPrompt: String?
    public var lastPrompt: String?
    public var lastAssistantText: String?
    public var lastErrorText: String?

    public var startedAt: Date?
    public var lastActivityAt: Date?
    public var turnStartedAt: Date?

    public var phase: ActivityPhase
    public var phaseSince: Date?
    public var pendingTools: [PendingTool]

    /// Primary usage ledger.
    public var ledger: UsageLedger
    /// Secondary ledger used only when the primary one is empty (older Codex logs).
    public var fallbackLedger: UsageLedger
    public var currentModel: String?

    public var turnCount: Int
    public var toolCounts: [String: Int]
    public var filesChanged: [FileChange]

    public var isSubagent: Bool
    public var parentSessionId: String?
    /// False for sources that only log prompts (no completion events).
    public var hasCompletionSignals: Bool

    public var recentMessages: [MessageUsage]
    public var recentToolIDs: [String]

    // Maintained by the monitor.
    public var lastKnownStatus: SessionStatus?
    public var finishedAt: Date?
    public var summaryPath: String?

    public init(id: String, agent: AgentKind, sessionId: String, sourcePath: String) {
        self.id = id
        self.agent = agent
        self.sessionId = sessionId
        self.sourcePath = sourcePath
        self.phase = .unknown
        self.pendingTools = []
        self.ledger = UsageLedger()
        self.fallbackLedger = UsageLedger()
        self.turnCount = 0
        self.toolCounts = [:]
        self.filesChanged = []
        self.isSubagent = false
        self.hasCompletionSignals = true
        self.recentMessages = []
        self.recentToolIDs = []
    }

    public static let maxRecentMessages = 96
    public static let maxRecentToolIDs = 256
    public static let maxFilesTracked = 400

    /// The ledger that reflects this session's spend.
    public var effectiveLedger: UsageLedger {
        ledger.isEmpty ? fallbackLedger : ledger
    }

    public var projectPath: String? { launchCwd ?? cwd }

    public var projectName: String {
        if let path = projectPath, !path.isEmpty {
            let name = (path as NSString).lastPathComponent
            if !name.isEmpty, name != "/" { return name }
        }
        if let label = projectLabel, !label.isEmpty { return label }
        let parent = ((sourcePath as NSString).deletingLastPathComponent as NSString).lastPathComponent
        return parent.isEmpty ? agent.displayName : parent
    }

    public var displayTitle: String {
        if let title = customTitle, !title.isEmpty { return title }
        if let title = aiTitle, !title.isEmpty { return title }
        if let prompt = firstPrompt, !prompt.isEmpty { return prompt.clipped(80) }
        return projectName
    }

    // MARK: - Mutation helpers used by the parsers

    mutating func touch(_ date: Date?, isAuxiliary: Bool = false) {
        guard let date else { return }
        if let last = lastActivityAt { lastActivityAt = max(last, date) } else { lastActivityAt = date }
        guard !isAuxiliary else { return }
        if let start = startedAt { startedAt = min(start, date) } else { startedAt = date }
    }

    mutating func setPhase(_ newPhase: ActivityPhase, at date: Date?) {
        phase = newPhase
        if let date { phaseSince = date }
    }

    /// Adds usage for one model response. Repeated lines for the same response
    /// replace the earlier numbers instead of adding to them.
    mutating func recordMessageUsage(id: String, usage: TokenUsage, model: String, day: String, tier: PriceTier, intoFallback: Bool = false) {
        if let index = recentMessages.firstIndex(where: { $0.id == id }) {
            let old = recentMessages[index]
            if intoFallback {
                fallbackLedger.subtract(old.usage, model: old.model, day: old.day, tier: old.tier)
            } else {
                ledger.subtract(old.usage, model: old.model, day: old.day, tier: old.tier)
            }
            recentMessages[index] = MessageUsage(id: id, model: model, day: day, tier: tier, usage: usage)
        } else {
            recentMessages.append(MessageUsage(id: id, model: model, day: day, tier: tier, usage: usage))
            if recentMessages.count > Self.maxRecentMessages {
                recentMessages.removeFirst(recentMessages.count - Self.maxRecentMessages)
            }
        }
        if intoFallback {
            fallbackLedger.add(usage, model: model, day: day, tier: tier)
        } else {
            ledger.add(usage, model: model, day: day, tier: tier)
        }
    }

    /// Counts a tool call once, even if its log line appears twice.
    @discardableResult
    mutating func countTool(_ name: String, id: String?) -> Bool {
        if let id, !id.isEmpty {
            if recentToolIDs.contains(id) { return false }
            recentToolIDs.append(id)
            if recentToolIDs.count > Self.maxRecentToolIDs {
                recentToolIDs.removeFirst(recentToolIDs.count - Self.maxRecentToolIDs)
            }
        }
        toolCounts[name, default: 0] += 1
        return true
    }

    mutating func noteFileChange(path rawPath: String, kind: FileChange.Kind) {
        let path = rawPath.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !path.isEmpty else { return }
        if let index = filesChanged.firstIndex(where: { $0.path == path }) {
            filesChanged[index].edits += 1
            if kind == .deleted { filesChanged[index].kind = .deleted }
        } else if filesChanged.count < Self.maxFilesTracked {
            filesChanged.append(FileChange(path: path, kind: kind))
        }
    }

    mutating func resetForReparse() {
        let keepID = id, keepAgent = agent, keepSession = sessionId, keepSource = sourcePath
        let keepSummary = summaryPath, keepFinished = finishedAt, keepStatus = lastKnownStatus
        let keepSub = isSubagent, keepParent = parentSessionId, keepSignals = hasCompletionSignals
        self = SessionRecord(id: keepID, agent: keepAgent, sessionId: keepSession, sourcePath: keepSource)
        summaryPath = keepSummary
        finishedAt = keepFinished
        lastKnownStatus = keepStatus
        isSubagent = keepSub
        parentSessionId = keepParent
        hasCompletionSignals = keepSignals
    }
}

extension String {
    /// Trims whitespace and shortens to `limit` characters with an ellipsis.
    public func clipped(_ limit: Int) -> String {
        let trimmed = trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(max(0, limit - 1))).trimmingCharacters(in: .whitespaces) + "…"
    }
}
