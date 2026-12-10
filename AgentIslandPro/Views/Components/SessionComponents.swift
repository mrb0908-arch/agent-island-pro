import AgentIslandKit
import SwiftUI

/// A colored status dot that pulses while the agent works.
struct StatusDot: View {
    let status: SessionStatus
    var size: CGFloat = 8
    @State private var pulse = false

    var body: some View {
        Circle()
            .fill(status.color)
            .frame(width: size, height: size)
            .overlay {
                if status == .working || status == .waiting {
                    Circle()
                        .stroke(status.color.opacity(0.6), lineWidth: 1.5)
                        .scaleEffect(pulse ? 2.2 : 1)
                        .opacity(pulse ? 0 : 0.9)
                }
            }
            .onAppear {
                guard status == .working || status == .waiting else { return }
                withAnimation(.easeOut(duration: status == .waiting ? 1.1 : 1.6).repeatForever(autoreverses: false)) {
                    pulse = true
                }
            }
            .accessibilityHidden(true)
    }
}

/// Status icon and words, for example "Waiting for input · Needs approval".
struct StatusBadge: View {
    let status: SessionStatus
    var detail: String?
    var compact = false
    var onDark = false

    var body: some View {
        HStack(spacing: 5) {
            Image(status.iconName)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: 11, height: 11)
                .foregroundStyle(status.color)
            Text(compact ? status.shortLabel : status.label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(status.color)
            if !compact, let detail, !detail.isEmpty, detail != status.label {
                Text(detail)
                    .font(.system(size: 11))
                    .foregroundStyle(onDark ? Color.white.opacity(0.55) : Color.secondary)
                    .lineLimit(1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("status-badge")
    }
}

/// The agent's icon in a tinted rounded square.
struct AgentGlyph: View {
    let agent: AgentKind
    var size: CGFloat = 26

    var body: some View {
        RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
            .fill(agent.tint.gradient)
            .frame(width: size, height: size)
            .overlay {
                Image(agent.iconName)
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.white)
                    .padding(size * 0.22)
            }
            .help(agent.displayName)
            .accessibilityLabel(agent.displayName)
    }
}

/// Elapsed time that matters right now: turn time while working, wait time while waiting.
struct LiveTimerText: View {
    let session: SessionSnapshot
    let now: Date

    var body: some View {
        Text(session.status.isActive ? Format.clock(session.liveElapsed(now: now)) : Format.duration(session.duration(now: now)))
            .font(Theme.monospacedDigits(11))
    }
}

/// One session in a list (island, menu bar or main window).
struct SessionRow: View {
    enum Style { case island, standard }

    let session: SessionSnapshot
    let now: Date
    var style: Style = .standard
    var subagentCount: Int = 0

    @ViewBuilder
    private var subagentText: some View {
        if subagentCount > 0 {
            Text("+\(subagentCount) sub-agent\(subagentCount == 1 ? "" : "s")")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(secondary)
                .lineLimit(1)
                .fixedSize()
        }
    }

    @ViewBuilder
    private var branchLabel: some View {
        if let branch = session.gitBranch, style == .standard {
            Label(branch, systemImage: "arrow.triangle.branch")
                .labelStyle(.titleAndIcon)
                .font(.system(size: 10))
                .foregroundStyle(secondary)
                .lineLimit(1)
                .fixedSize()
        }
    }

    private var primary: Color { style == .island ? .white : .primary }
    private var secondary: Color { style == .island ? .white.opacity(0.55) : .secondary }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            AgentGlyph(agent: session.agent, size: style == .island ? 26 : 28)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(session.projectName)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(primary)
                        .lineLimit(1)
                        .layoutPriority(2)
                    // The branch is dropped first when space is short.
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 6) {
                            subagentText
                            branchLabel
                        }
                        subagentText
                    }
                }
                Text(session.title)
                    .font(.system(size: 11))
                    .foregroundStyle(secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                StatusBadge(status: session.status, detail: nil, compact: true, onDark: style == .island)
                HStack(spacing: 6) {
                    LiveTimerText(session: session, now: now)
                        .foregroundStyle(secondary)
                    Text(Format.cost(session.cost))
                        .font(Theme.monospacedDigits(11, weight: .semibold))
                        .foregroundStyle(primary)
                }
            }
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 10)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("session-row-\(session.sessionId)")
        .accessibilityLabel("\(session.projectName), \(session.status.label), \(Format.cost(session.cost))")
        .accessibilityValue(session.status.label)
    }
}

/// A friendly empty state with an SF Symbol, a title and a hint.
struct EmptyStateView: View {
    let symbol: String
    let title: String
    let message: String
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: symbol)
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.headline)
            Text(message)
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 360)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .padding(.top, 4)
            }
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// A small headline number with a caption, used for totals.
struct StatTile: View {
    let title: String
    let value: String
    var caption: String?
    var symbol: String
    var tint: Color = .accentColor

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.secondary)
            Text(value)
                .font(.system(size: 24, weight: .semibold, design: .rounded).monospacedDigit())
                .foregroundStyle(tint == .accentColor ? .primary : tint)
            if let caption {
                Text(caption)
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }
}
