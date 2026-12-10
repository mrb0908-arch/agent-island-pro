import AgentIslandKit
import SwiftUI

extension SessionStatus {
    /// Status colors live in the asset catalog (with light and dark variants).
    var color: Color {
        switch self {
        case .working: return Color("WorkingColor")
        case .waiting: return Color("WaitingColor")
        case .done: return Color("DoneColor")
        case .errored: return Color("ErroredColor")
        }
    }

    /// Icon from the generated SF Symbols set in the asset catalog.
    var iconName: String { "status.\(rawValue)" }
}

extension AgentKind {
    var iconName: String { "agent.\(rawValue)" }

    var tint: Color {
        switch self {
        case .claude: return Color("ClaudeColor")
        case .codex: return Color("CodexColor")
        case .gemini: return Color("GeminiColor")
        }
    }
}

enum Theme {
    static let islandBackground = Color("IslandColor")
    static let islandCorner: CGFloat = 22
    static let cardCorner: CGFloat = 12

    static func monospacedDigits(_ size: CGFloat, weight: Font.Weight = .medium) -> Font {
        .system(size: size, weight: weight, design: .rounded).monospacedDigit()
    }
}

extension View {
    /// A soft card used across the main window.
    func cardStyle() -> some View {
        padding(16)
            .background(.background.secondary, in: RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.cardCorner, style: .continuous)
                    .strokeBorder(.separator.opacity(0.6), lineWidth: 0.5)
            )
    }
}
