import Foundation

/// Writes a Markdown summary of a finished session.
public struct SummaryWriter: Sendable {
    public var directory: URL

    public init(directory: URL) {
        self.directory = directory
    }

    /// `~/Documents/AgentIsland/Summaries`
    public static var defaultDirectory: URL {
        let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Documents")
        return documents.appendingPathComponent("AgentIsland/Summaries", isDirectory: true)
    }

    public func fileName(for session: SessionSnapshot) -> String {
        let date = session.startedAt ?? session.lastActivityAt ?? Date()
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd_HHmm"
        return "\(formatter.string(from: date))_\(Self.slug(session.projectName))_\(session.shortSessionID).md"
    }

    static func slug(_ text: String) -> String {
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        let mapped = text.lowercased().unicodeScalars.map { allowed.contains($0) ? Character($0) : "-" }
        let collapsed = String(mapped).split(separator: "-", omittingEmptySubsequences: true).joined(separator: "-")
        return collapsed.isEmpty ? "session" : String(collapsed.prefix(48))
    }

    /// Writes (or rewrites) the summary and returns its location.
    @discardableResult
    public func write(_ session: SessionSnapshot, now: Date = Date()) throws -> URL {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent(fileName(for: session))
        try markdown(for: session, generatedAt: now).write(to: url, atomically: true, encoding: .utf8)
        return url
    }

    public func markdown(for s: SessionSnapshot, generatedAt now: Date) -> String {
        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyy-MM-dd HH:mm"
        func when(_ date: Date?) -> String { date.map(dateFormatter.string(from:)) ?? "—" }

        var lines: [String] = []
        lines.append("# \(s.projectName): \(s.title.replacingOccurrences(of: "\n", with: " "))")
        lines.append("")
        lines.append("| | |")
        lines.append("|---|---|")
        lines.append("| Agent | \(s.agent.displayName) |")
        lines.append("| Status | \(s.status.label)\(s.statusDetail.map { " (\($0))" } ?? "") |")
        let modelList = s.models.isEmpty ? (s.model ?? "—") : s.models.joined(separator: ", ")
        lines.append("| Model | \(modelList) |")
        lines.append("| Project | `\(Format.abbreviatedPath(s.projectPath))` |")
        if let branch = s.gitBranch { lines.append("| Branch | \(branch) |") }
        lines.append("| Session | `\(s.sessionId)` |")
        lines.append("| Started | \(when(s.startedAt)) |")
        lines.append("| Ended | \(when(s.finishedAt ?? s.lastActivityAt)) |")
        lines.append("| Duration | \(Format.duration(s.duration(now: now))) |")
        lines.append("| Prompts | \(s.turnCount) |")
        if s.subagentCount > 0 { lines.append("| Sub-agents | \(s.subagentCount) |") }
        lines.append("")

        lines.append("## Tokens")
        lines.append("")
        lines.append("| Type | Tokens |")
        lines.append("|---|---:|")
        lines.append("| Input | \(Format.grouped(s.usage.input)) |")
        lines.append("| Output | \(Format.grouped(s.usage.output)) |")
        if s.usage.reasoning > 0 { lines.append("| of which reasoning | \(Format.grouped(s.usage.reasoning)) |") }
        lines.append("| Cache write | \(Format.grouped(s.usage.cacheWrite)) |")
        lines.append("| Cache read | \(Format.grouped(s.usage.cacheRead)) |")
        lines.append("| **Total** | **\(Format.grouped(s.usage.total))** |")
        if s.usage.webSearches > 0 { lines.append("| Web searches | \(s.usage.webSearches) |") }
        lines.append("")

        lines.append("## Estimated cost: \(Format.cost(s.cost))")
        lines.append("")
        if !s.costByModel.isEmpty {
            lines.append("| Model | Cost |")
            lines.append("|---|---:|")
            for (model, cost) in s.costByModel.sorted(by: { $0.value > $1.value }) {
                lines.append("| \(model) | \(Format.cost(cost)) |")
            }
            lines.append("")
        }
        var notes = ["Estimated from the local pricing table"]
        if s.usesEstimatedPrices { notes.append("some prices are estimates") }
        if !s.unpricedModels.isEmpty { notes.append("no price for \(s.unpricedModels.joined(separator: ", "))") }
        lines.append("_\(notes.joined(separator: "; "))._")
        lines.append("")

        lines.append("## Files changed (\(s.filesChanged.count))")
        lines.append("")
        if s.filesChanged.isEmpty {
            lines.append("No file edits were recorded in the log.")
        } else {
            for change in s.filesChanged.prefix(200) {
                let path = Self.relative(change.path, to: s.projectPath)
                let edits = change.edits > 1 ? " ×\(change.edits)" : ""
                lines.append("- `\(path)` (\(change.kind.rawValue)\(edits))")
            }
            if s.filesChanged.count > 200 { lines.append("- …and \(s.filesChanged.count - 200) more") }
        }
        lines.append("")

        if !s.toolCounts.isEmpty {
            lines.append("## Tools used")
            lines.append("")
            let tools = s.toolCounts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            lines.append(tools.prefix(20).map { "\($0.key) ×\($0.value)" }.joined(separator: " · "))
            lines.append("")
        }

        if let prompt = s.firstPrompt, !prompt.isEmpty {
            lines.append("## First request")
            lines.append("")
            lines.append("> " + prompt.clipped(500).replacingOccurrences(of: "\n", with: "\n> "))
            lines.append("")
        }
        if let last = s.lastMessage, !last.isEmpty {
            lines.append("## Last message from the agent")
            lines.append("")
            lines.append("> " + last.clipped(700).replacingOccurrences(of: "\n", with: "\n> "))
            lines.append("")
        }
        if s.status == .errored, let error = s.lastError {
            lines.append("## Error")
            lines.append("")
            lines.append("> " + error)
            lines.append("")
        }

        lines.append("---")
        lines.append("_Generated by Agent Island Pro on \(dateFormatter.string(from: now)). Built from the local session log; nothing left this Mac._")
        lines.append("")
        return lines.joined(separator: "\n")
    }

    static func relative(_ path: String, to base: String?) -> String {
        guard let base, !base.isEmpty else { return Format.abbreviatedPath(path) }
        let prefix = base.hasSuffix("/") ? base : base + "/"
        if path.hasPrefix(prefix) { return String(path.dropFirst(prefix.count)) }
        return Format.abbreviatedPath(path)
    }
}
