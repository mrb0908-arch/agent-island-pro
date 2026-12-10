import Foundation

/// The coding agents Agent Island understands.
public enum AgentKind: String, Codable, CaseIterable, Sendable, Identifiable, Comparable {
    case claude
    case codex
    case gemini

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claude: return "Claude Code"
        case .codex: return "Codex"
        case .gemini: return "Gemini"
        }
    }

    public var shortName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .gemini: return "Gemini"
        }
    }

    /// Exact (case-sensitive) executable names of the command-line agent.
    /// Desktop apps such as `Claude` or `Gemini` are deliberately not matched.
    public var executableNames: Set<String> {
        switch self {
        case .claude: return ["claude"]
        case .codex: return ["codex"]
        case .gemini: return ["gemini", "agy"]
        }
    }

    public static func < (lhs: AgentKind, rhs: AgentKind) -> Bool {
        let order = AgentKind.allCases
        return order.firstIndex(of: lhs)! < order.firstIndex(of: rhs)!
    }
}
