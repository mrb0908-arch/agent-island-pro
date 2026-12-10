import AgentIslandKit
import SwiftUI

/// The island's shape: flush with the top of the screen, rounded at the bottom.
struct IslandShape: Shape {
    var bottomRadius: CGFloat
    var topRadius: CGFloat = 0

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(bottomRadius, topRadius) }
        set { bottomRadius = newValue.first; topRadius = newValue.second }
    }

    func path(in rect: CGRect) -> Path {
        UnevenRoundedRectangle(
            topLeadingRadius: topRadius,
            bottomLeadingRadius: bottomRadius,
            bottomTrailingRadius: bottomRadius,
            topTrailingRadius: topRadius,
            style: .continuous
        )
        .path(in: rect)
    }
}

/// Everything inside the island panel.
struct IslandRootView: View {
    let model: AppModel
    let state: IslandState
    var onToggle: () -> Void
    var onSelect: (SessionSnapshot) -> Void
    var onOpenApp: () -> Void
    var onOpenSettings: () -> Void
    var onRowsChanged: ((Int) -> Void)?
    /// Screenshots render a fixed moment.
    var fixedNow: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            content(now: fixedNow ?? context.date)
        }
    }

    @ViewBuilder
    private func content(now: Date) -> some View {
        let geometry = state.geometry
        let sessions = model.islandSessions(now: now)
        let size = state.isExpanded ? geometry.expandedSize(rows: sessions.count, showsProgress: !model.progress.isComplete) : geometry.collapsedSize
        ZStack(alignment: .top) {
            IslandShape(bottomRadius: state.isExpanded ? Theme.islandCorner : size.height / 2, topRadius: geometry.hasNotch || state.isExpanded ? 0 : size.height / 2)
                .fill(Theme.islandBackground)
                .shadow(color: .black.opacity(state.isExpanded ? 0.35 : 0), radius: 18, y: 8)

            if state.isExpanded {
                ExpandedIslandView(
                    model: model, state: state, sessions: sessions, now: now,
                    onSelect: onSelect, onOpenApp: onOpenApp, onOpenSettings: onOpenSettings, onCollapse: onToggle
                )
                .transition(.opacity.combined(with: .scale(scale: 0.96, anchor: .top)))
            } else {
                CollapsedIslandView(model: model, geometry: geometry, sessions: sessions, now: now)
                    .contentShape(Rectangle())
                    .onTapGesture(perform: onToggle)
                    .transition(.opacity)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .clipShape(IslandShape(bottomRadius: state.isExpanded ? Theme.islandCorner : size.height / 2, topRadius: geometry.hasNotch || state.isExpanded ? 0 : size.height / 2))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
        .onChange(of: sessions.count) { _, count in onRowsChanged?(count) }
        .onChange(of: model.progress.isComplete) { _, _ in onRowsChanged?(sessions.count) }
    }
}

/// The small pill: how many agents run, and whether one is waiting.
struct CollapsedIslandView: View {
    let model: AppModel
    let geometry: IslandGeometry
    let sessions: [SessionSnapshot]
    let now: Date

    private var working: Int { sessions.filter { $0.status == .working }.count }
    private var waiting: Int { sessions.filter { $0.status == .waiting }.count }
    private var active: Int { working + waiting }
    private var leadStatus: SessionStatus? {
        if waiting > 0 { return .waiting }
        if working > 0 { return .working }
        return sessions.first?.status
    }

    var body: some View {
        Group {
            if geometry.hasNotch {
                HStack(spacing: 0) {
                    leftWing
                        .frame(width: IslandGeometry.wingWidth, alignment: .leading)
                        .padding(.leading, 14)
                    Spacer(minLength: geometry.notchWidth - 14)
                    rightWing
                        .frame(width: IslandGeometry.wingWidth, alignment: .trailing)
                        .padding(.trailing, 14)
                }
            } else {
                HStack(spacing: 8) {
                    leftWing
                    Spacer(minLength: 4)
                    rightWing
                }
                .padding(.horizontal, 12)
            }
        }
        .frame(height: geometry.collapsedSize.height)
        .foregroundStyle(.white)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("island-collapsed")
        .accessibilityLabel(accessibilitySummary)
    }

    private var leftWing: some View {
        HStack(spacing: 6) {
            if let lead = leadStatus, lead.isActive {
                StatusDot(status: lead, size: 7)
            } else {
                Image("menubar.island")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 16, height: 10)
                    .foregroundStyle(.white.opacity(0.45))
            }
            Text(active == 0 ? "Idle" : "\(active)")
                .font(Theme.monospacedDigits(12, weight: .semibold))
                .foregroundStyle(active == 0 ? .white.opacity(0.45) : .white)
            if !geometry.hasNotch, active > 0 {
                Text(active == 1 ? "agent" : "agents")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
            }
        }
    }

    @ViewBuilder
    private var rightWing: some View {
        if waiting > 0 {
            HStack(spacing: 4) {
                Image("status.waiting")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 11, height: 11)
                Text(geometry.hasNotch ? "\(waiting)" : "\(waiting) waiting")
                    .font(Theme.monospacedDigits(12, weight: .semibold))
            }
            .foregroundStyle(SessionStatus.waiting.color)
        } else if let longest = sessions.filter({ $0.status == .working }).max(by: { $0.liveElapsed(now: now) < $1.liveElapsed(now: now) }) {
            Text(Format.clock(longest.liveElapsed(now: now)))
                .font(Theme.monospacedDigits(12, weight: .medium))
                .foregroundStyle(.white.opacity(0.85))
        } else {
            Text(Format.cost(model.cost(on: now)))
                .font(Theme.monospacedDigits(11, weight: .medium))
                .foregroundStyle(.white.opacity(0.45))
        }
    }

    private var accessibilitySummary: String {
        if active == 0 { return "Agent Island: no agents running" }
        return "Agent Island: \(working) working, \(waiting) waiting"
    }
}

/// The open island: every current session with live status, time and cost.
struct ExpandedIslandView: View {
    let model: AppModel
    let state: IslandState
    let sessions: [SessionSnapshot]
    let now: Date
    var onSelect: (SessionSnapshot) -> Void
    var onOpenApp: () -> Void
    var onOpenSettings: () -> Void
    var onCollapse: () -> Void
    @State private var hovered: String?

    var body: some View {
        VStack(spacing: 0) {
            if state.geometry.hasNotch {
                // Keep the notch area clear; the header sits on the wings.
                header
                    .frame(height: state.geometry.barHeight)
                    .padding(.horizontal, 18)
                Color.clear.frame(height: state.geometry.expandedHeaderHeight - state.geometry.barHeight)
            } else {
                header
                    .frame(height: state.geometry.expandedHeaderHeight)
                    .padding(.horizontal, 16)
            }
            VStack(spacing: 0) {
                summaryLine
                    .frame(height: 18)
                    .padding(.horizontal, 18)
                    .padding(.bottom, 6)
                Rectangle().fill(.white.opacity(0.08)).frame(height: 0.5).padding(.horizontal, 12)
            }
            .frame(height: IslandGeometry.summaryHeight)
            list
            footer
        }
        .foregroundStyle(.white)
        .accessibilityIdentifier("island-expanded")
    }

    private var header: some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image("menubar.island")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 18, height: 11)
                Text("Agent Island")
                    .font(.system(size: 12, weight: .semibold))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if state.geometry.hasNotch {
                Spacer(minLength: state.geometry.notchWidth)
            }
            HStack(spacing: 4) {
                IslandIconButton(symbol: model.isMuted(at: now) ? "bell.slash.fill" : "bell", help: model.isMuted(at: now) ? "Notifications muted. Click to unmute." : "Mute notifications for 1 hour") {
                    if model.isMuted(at: now) { model.unmute() } else { model.muteForOneHour() }
                }
                .accessibilityIdentifier("island-mute")
                IslandIconButton(symbol: "macwindow", help: "Open Agent Island Pro", action: onOpenApp)
                IslandIconButton(symbol: "gearshape", help: "Settings", action: onOpenSettings)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
        }
    }

    private var summaryLine: some View {
        let working = sessions.filter { $0.status == .working }.count
        let waiting = sessions.filter { $0.status == .waiting }.count
        return HStack(spacing: 10) {
            Text(working == 0 && waiting == 0 ? "No agents running" : "\(working) working · \(waiting) waiting")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.white.opacity(0.7))
            if let until = model.settings.mutedUntil, until > now {
                Label("Muted until \(until.formatted(date: .omitted, time: .shortened))", systemImage: "bell.slash")
                    .font(.system(size: 10))
                    .foregroundStyle(SessionStatus.waiting.color.opacity(0.9))
            }
            Spacer()
            Text("Today \(Format.cost(model.cost(on: now)))")
                .font(Theme.monospacedDigits(11, weight: .semibold))
                .foregroundStyle(.white.opacity(0.85))
        }
    }

    @ViewBuilder
    private var list: some View {
        if !model.progress.isComplete {
            HStack(spacing: 8) {
                ProgressView(value: model.progress.fraction)
                    .progressViewStyle(.linear)
                    .tint(.white.opacity(0.7))
                Text("Reading session history…")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.6))
            }
            .padding(.horizontal, 18)
            .frame(height: IslandGeometry.progressHeight)
        }
        if sessions.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "moon.zzz")
                    .font(.system(size: 20, weight: .light))
                    .foregroundStyle(.white.opacity(0.4))
                Text("No agents running")
                    .font(.system(size: 12, weight: .semibold))
                Text("Start Claude Code, Codex or Gemini in a terminal and it appears here.")
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.55))
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 24)
            .frame(maxWidth: .infinity)
            .frame(height: IslandGeometry.emptyListHeight)
        } else {
            ScrollView(.vertical, showsIndicators: sessions.count > IslandGeometry.maxVisibleRows) {
                VStack(spacing: IslandGeometry.rowSpacing) {
                    ForEach(sessions) { session in
                        Button { onSelect(session) } label: {
                            SessionRow(session: session, now: now, style: .island, subagentCount: session.subagentCount)
                                .frame(height: IslandGeometry.rowHeight)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(.white.opacity(hovered == session.id ? 0.09 : 0))
                                )
                        }
                        .buttonStyle(.plain)
                        .onHover { inside in hovered = inside ? session.id : (hovered == session.id ? nil : hovered) }
                        .help("Jump to this session")
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, IslandGeometry.listPadding)
            }
            .scrollDisabled(sessions.count <= IslandGeometry.maxVisibleRows)
            .frame(height: IslandGeometry.listHeight(rows: sessions.count))
        }
    }

    private var footer: some View {
        HStack {
            if let message = state.jumpMessage {
                Label(message, systemImage: "arrow.up.forward.app")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.75))
                    .lineLimit(1)
            } else {
                Text("Click a session to jump to it · ⌘⇧A hides the island")
                    .font(.system(size: 10.5))
                    .foregroundStyle(.white.opacity(0.4))
            }
            Spacer()
        }
        .padding(.horizontal, 18)
        .frame(height: IslandGeometry.footerHeight)
    }
}

/// A small round icon button for the island header.
struct IslandIconButton: View {
    let symbol: String
    let help: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .medium))
                .frame(width: 24, height: 22)
                .background(Circle().fill(.white.opacity(hovering ? 0.16 : 0.08)))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(help)
    }
}
