import Foundation

/// An immutable, UI-ready view of one session at one moment.
public struct SessionSnapshot: Identifiable, Hashable, Sendable {
    public let id: String
    public let agent: AgentKind
    public let sessionId: String
    public let projectName: String
    public let projectPath: String?
    public let title: String
    public let status: SessionStatus
    public let statusDetail: String?
    public let finishReason: FinishReason?
    public let liveness: Liveness
    public let processID: Int32?

    public let startedAt: Date?
    public let lastActivityAt: Date?
    public let turnStartedAt: Date?
    /// When the current phase began (for example when the agent started waiting).
    public let phaseSince: Date?
    public let finishedAt: Date?

    public let model: String?
    public let models: [String]
    public let usage: TokenUsage
    public let cost: Double
    public let costByDay: [String: Double]
    public let costByModel: [String: Double]
    public let unpricedModels: [String]
    public let usesEstimatedPrices: Bool

    public let turnCount: Int
    public let toolCounts: [String: Int]
    public let filesChanged: [FileChange]
    public let firstPrompt: String?
    public let lastMessage: String?
    public let lastError: String?
    public let gitBranch: String?

    public let isSubagent: Bool
    public let parentSessionId: String?
    /// True for a sub-agent whose cost is already included in its parent session.
    public let countedInParent: Bool
    public let subagentCount: Int
    public let summaryPath: String?
    public let sourcePath: String

    public init(
        id: String, agent: AgentKind, sessionId: String, projectName: String, projectPath: String?,
        title: String, status: SessionStatus, statusDetail: String?, finishReason: FinishReason?,
        liveness: Liveness, processID: Int32?, startedAt: Date?, lastActivityAt: Date?,
        turnStartedAt: Date?, phaseSince: Date?, finishedAt: Date?, model: String?, models: [String],
        usage: TokenUsage, cost: Double, costByDay: [String: Double], costByModel: [String: Double],
        unpricedModels: [String], usesEstimatedPrices: Bool, turnCount: Int, toolCounts: [String: Int],
        filesChanged: [FileChange], firstPrompt: String?, lastMessage: String?, lastError: String?,
        gitBranch: String?, isSubagent: Bool, parentSessionId: String?, countedInParent: Bool = false,
        subagentCount: Int, summaryPath: String?, sourcePath: String
    ) {
        self.id = id
        self.agent = agent
        self.sessionId = sessionId
        self.projectName = projectName
        self.projectPath = projectPath
        self.title = title
        self.status = status
        self.statusDetail = statusDetail
        self.finishReason = finishReason
        self.liveness = liveness
        self.processID = processID
        self.startedAt = startedAt
        self.lastActivityAt = lastActivityAt
        self.turnStartedAt = turnStartedAt
        self.phaseSince = phaseSince
        self.finishedAt = finishedAt
        self.model = model
        self.models = models
        self.usage = usage
        self.cost = cost
        self.costByDay = costByDay
        self.costByModel = costByModel
        self.unpricedModels = unpricedModels
        self.usesEstimatedPrices = usesEstimatedPrices
        self.turnCount = turnCount
        self.toolCounts = toolCounts
        self.filesChanged = filesChanged
        self.firstPrompt = firstPrompt
        self.lastMessage = lastMessage
        self.lastError = lastError
        self.gitBranch = gitBranch
        self.isSubagent = isSubagent
        self.parentSessionId = parentSessionId
        self.countedInParent = countedInParent
        self.subagentCount = subagentCount
        self.summaryPath = summaryPath
        self.sourcePath = sourcePath
    }

    /// Total length of the session: first to last activity (or now while it runs).
    public func duration(now: Date) -> TimeInterval {
        guard let start = startedAt else { return 0 }
        let end = status.isActive ? now : (finishedAt.map { min($0, lastActivityAt ?? $0) } ?? lastActivityAt ?? now)
        return max(0, end.timeIntervalSince(start))
    }

    /// The live timer shown in the island: turn time while working, wait time while waiting.
    public func liveElapsed(now: Date) -> TimeInterval {
        switch status {
        case .working:
            let start = turnStartedAt ?? phaseSince ?? startedAt ?? now
            return max(0, now.timeIntervalSince(start))
        case .waiting:
            let start = phaseSince ?? lastActivityAt ?? now
            return max(0, now.timeIntervalSince(start))
        case .done, .errored:
            return duration(now: now)
        }
    }

    public var shortSessionID: String {
        String(sessionId.replacingOccurrences(of: "-", with: "").prefix(8))
    }

    /// The display name of the main model ("claude-opus-5-5" -> "Opus 5.5").
    public var modelDisplayName: String? {
        model.map(ModelNames.displayName(for:))
    }
}

/// Friendly model names for display.
public enum ModelNames {
    public static func displayName(for model: String) -> String {
        let lower = model.lowercased()
        let families = ["fable", "mythos", "opus", "sonnet", "haiku"]
        if lower.hasPrefix("claude-") {
            let parts = lower.dropFirst("claude-".count).split(separator: "-").map(String.init)
            if let family = parts.first, families.contains(family) {
                let numbers = parts.dropFirst().prefix { $0.allSatisfy(\.isNumber) && $0.count < 3 }
                let version = numbers.joined(separator: ".")
                return version.isEmpty ? family.capitalized : "\(family.capitalized) \(version)"
            }
            // Older naming: claude-3-5-sonnet
            if let family = parts.first(where: { families.contains($0) }) {
                let version = parts.prefix { $0.allSatisfy(\.isNumber) && $0.count < 3 }.joined(separator: ".")
                return version.isEmpty ? family.capitalized : "\(family.capitalized) \(version)"
            }
        }
        if lower.hasPrefix("gpt-") {
            // gpt-5.3-codex → GPT-5.3 Codex
            let parts = lower.dropFirst("gpt-".count).split(separator: "-").map(String.init)
            guard let version = parts.first else { return model }
            return (["GPT-" + version] + parts.dropFirst().map(word)).joined(separator: " ")
        }
        if lower.hasPrefix("gemini-") {
            // gemini-3.1-pro → Gemini 3.1 Pro
            let parts = lower.dropFirst("gemini-".count).split(separator: "-").map(String.init)
            return (["Gemini"] + parts.map(word)).joined(separator: " ")
        }
        return model
    }

    private static func word(_ part: String) -> String {
        part.first?.isLetter == true ? part.capitalized : part
    }
}
