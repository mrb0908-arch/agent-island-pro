import Foundation

/// A folder Agent Island watches for agent logs.
public struct WatchedRoot: Codable, Hashable, Identifiable, Sendable {
    public var id: String { path }
    /// Absolute path (a leading `~` is expanded when used).
    public var path: String
    /// The agent whose logs live here, or nil to detect from file names.
    public var agent: AgentKind?
    public var isEnabled: Bool
    public var isBuiltIn: Bool

    public init(path: String, agent: AgentKind?, isEnabled: Bool = true, isBuiltIn: Bool = false) {
        self.path = path
        self.agent = agent
        self.isEnabled = isEnabled
        self.isBuiltIn = isBuiltIn
    }

    public var expandedPath: String {
        (path as NSString).expandingTildeInPath
    }

    public var exists: Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: expandedPath, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    /// The standard log folders of Claude Code, Codex and Gemini.
    public static func defaults(home: String = NSHomeDirectory()) -> [WatchedRoot] {
        [
            WatchedRoot(path: home + "/.claude/projects", agent: .claude, isBuiltIn: true),
            WatchedRoot(path: home + "/.config/claude/projects", agent: .claude, isBuiltIn: true),
            WatchedRoot(path: home + "/.codex/sessions", agent: .codex, isBuiltIn: true),
            WatchedRoot(path: home + "/.codex/archived_sessions", agent: .codex, isBuiltIn: true),
            WatchedRoot(path: home + "/.gemini/tmp", agent: .gemini, isBuiltIn: true),
            WatchedRoot(path: home + "/.gemini/antigravity-cli", agent: .gemini, isBuiltIn: true),
        ]
    }
}

/// One log file and how to read it.
public struct LogSource: Hashable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case claudeSession
        case claudeSubagent
        case codexRollout
        case geminiChat
        case antigravityHistory
    }

    public let kind: Kind
    public let path: String
    /// Record id for single-session files (`agent:session`).
    public let recordID: String?
    public let sessionID: String?
    /// For sub-agent transcripts: the parent session's id.
    public let parentSessionID: String?

    public var agent: AgentKind {
        switch kind {
        case .claudeSession, .claudeSubagent: return .claude
        case .codexRollout: return .codex
        case .geminiChat, .antigravityHistory: return .gemini
        }
    }

    /// Decides whether a path is a log Agent Island can read.
    /// `rootAgent` is the agent configured for the watched folder, if any.
    public static func classify(path: String, rootAgent: AgentKind? = nil) -> LogSource? {
        let url = URL(fileURLWithPath: path)
        let ext = url.pathExtension.lowercased()
        let name = url.lastPathComponent
        let stem = url.deletingPathExtension().lastPathComponent
        let parent = url.deletingLastPathComponent().lastPathComponent
        let components = url.pathComponents

        if ext == "jsonl" {
            if name == "history.jsonl" {
                if components.contains(where: { $0.lowercased().contains("antigravity") }) || rootAgent == .gemini {
                    return LogSource(kind: .antigravityHistory, path: path, recordID: nil, sessionID: nil, parentSessionID: nil)
                }
                return nil
            }
            if name.hasPrefix("rollout-") || rootAgent == .codex {
                let id = codexSessionID(fromStem: stem)
                return LogSource(kind: .codexRollout, path: path, recordID: "codex:\(id)", sessionID: id, parentSessionID: nil)
            }
            if rootAgent == .gemini { return nil }
            if parent == "subagents" {
                let parentSession = url.deletingLastPathComponent().deletingLastPathComponent().lastPathComponent
                guard !parentSession.isEmpty else { return nil }
                let id = "\(parentSession)/\(stem)"
                return LogSource(kind: .claudeSubagent, path: path, recordID: "claude:\(id)", sessionID: id, parentSessionID: parentSession)
            }
            if rootAgent == .claude || components.contains(".claude") || isUUID(stem) {
                // Only top-level session files: <root>/<project>/<session>.jsonl
                guard !components.contains("tool-results"), !components.contains("memory") else { return nil }
                return LogSource(kind: .claudeSession, path: path, recordID: "claude:\(stem)", sessionID: stem, parentSessionID: nil)
            }
            return nil
        }

        if ext == "json", parent == "chats", name.hasPrefix("session-") {
            return LogSource(kind: .geminiChat, path: path, recordID: "gemini:\(stem)", sessionID: stem, parentSessionID: nil)
        }
        return nil
    }

    /// `rollout-2026-12-09T15-59-26-01a25c9a-...-925d44dbd140` -> the trailing UUID.
    static func codexSessionID(fromStem stem: String) -> String {
        let parts = stem.split(separator: "-").map(String.init)
        if parts.count >= 5 {
            let candidate = parts.suffix(5).joined(separator: "-")
            if isUUID(candidate) { return candidate }
        }
        return stem
    }

    static func isUUID(_ string: String) -> Bool {
        guard string.count == 36 else { return false }
        return UUID(uuidString: string) != nil
    }

    /// Lists every readable log under a watched folder.
    public static func enumerate(root: WatchedRoot) -> [LogSource] {
        let base = root.expandedPath
        guard root.isEnabled, root.exists else { return [] }
        let skip: Set<String> = ["tool-results", "memory", "node_modules", "cache", "bin", "builtin", "lib", "daemon", "crashes", ".git"]
        guard let enumerator = FileManager.default.enumerator(
            at: URL(fileURLWithPath: base, isDirectory: true),
            includingPropertiesForKeys: [.isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        ) else { return [] }

        var sources: [LogSource] = []
        for case let url as URL in enumerator {
            let name = url.lastPathComponent
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true {
                if skip.contains(name) { enumerator.skipDescendants() }
                continue
            }
            if let source = classify(path: url.path, rootAgent: root.agent) {
                sources.append(source)
            }
        }
        return sources
    }
}
