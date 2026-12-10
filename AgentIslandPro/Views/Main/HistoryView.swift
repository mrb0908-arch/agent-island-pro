import AgentIslandKit
import SwiftUI

/// One row of the history table (non-optional values so columns can sort).
struct HistoryRow: Identifiable, Hashable {
    let id: String
    let project: String
    let title: String
    let agent: AgentKind
    let agentName: String
    let status: SessionStatus
    let statusRank: Int
    let started: Date
    let lastActivity: Date
    let duration: TimeInterval
    let tokens: Int
    let cost: Double
    let hasSummary: Bool

    init(_ session: SessionSnapshot, now: Date) {
        id = session.id
        project = session.projectName
        title = session.title
        agent = session.agent
        agentName = session.agent.displayName
        status = session.status
        statusRank = session.status.sortRank
        started = session.startedAt ?? session.lastActivityAt ?? .distantPast
        lastActivity = session.lastActivityAt ?? started
        duration = session.duration(now: now)
        tokens = session.usage.total
        cost = session.cost
        hasSummary = session.summaryPath != nil
    }
}

enum HistoryFilter: String, CaseIterable, Identifiable {
    case all, active, finished, errored
    var id: String { rawValue }
    var title: String {
        switch self {
        case .all: return "All"
        case .active: return "Running"
        case .finished: return "Finished"
        case .errored: return "Errors"
        }
    }

    func includes(_ status: SessionStatus) -> Bool {
        switch self {
        case .all: return true
        case .active: return status.isActive
        case .finished: return status == .done
        case .errored: return status == .errored
        }
    }
}

struct HistoryView: View {
    let model: AppModel
    @Bindable var state: MainWindowState
    var fixedNow: Date?
    @State private var filter: HistoryFilter = .all
    @State private var agent: AgentKind?
    @State private var sortOrder = [KeyPathComparator(\HistoryRow.lastActivity, order: .reverse)]

    var body: some View {
        let now = fixedNow ?? Date()
        let rows = filteredRows(now: now)
        HStack(spacing: 0) {
            VStack(spacing: 0) {
                filterBar(count: rows.count)
                Divider()
                if rows.isEmpty {
                    EmptyStateView(
                        symbol: "clock.arrow.circlepath",
                        title: state.searchText.isEmpty ? "No sessions yet" : "No matches",
                        message: state.searchText.isEmpty
                            ? "Sessions from Claude Code, Codex and Gemini appear here as soon as they run."
                            : "Nothing matches “\(state.searchText)”. Try a project name or words from the first prompt."
                    )
                } else {
                    table(rows: rows, now: now)
                }
            }
            .frame(minWidth: 420, maxWidth: .infinity)

            Divider()

            Group {
                if let session = model.session(id: state.selectedSessionID) {
                    SessionDetailView(model: model, session: session, now: now)
                } else {
                    EmptyStateView(symbol: "sidebar.right", title: "Select a session", message: "Pick a session to see its tokens, cost, files changed and summary.")
                }
            }
            .frame(width: 410)
            .frame(maxHeight: .infinity)
        }
        .searchable(text: $state.searchText, placement: .toolbar, prompt: "Search projects and prompts")
        .navigationTitle("History")
    }

    private func filterBar(count: Int) -> some View {
        // Drops the count first when the window is narrow.
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                filterControls
                Spacer(minLength: 8)
                Text("\(Format.grouped(count)) session\(count == 1 ? "" : "s")")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize()
            }
            HStack(spacing: 10) {
                filterControls
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var filterControls: some View {
        HStack(spacing: 10) {
            Picker("Status", selection: $filter) {
                ForEach(HistoryFilter.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .fixedSize()
            Picker("Agent", selection: $agent) {
                Text("All agents").tag(AgentKind?.none)
                ForEach(AgentKind.allCases) { Text($0.displayName).tag(AgentKind?.some($0)) }
            }
            .labelsHidden()
            .fixedSize()
        }
    }

    /// "10:18 AM" today, "Dec 8" this year, "Dec 8, 2025" before that.
    static func startedText(_ date: Date, now: Date) -> String {
        guard date != .distantPast else { return "—" }
        let calendar = Calendar.current
        if calendar.isDate(date, inSameDayAs: now) {
            return date.formatted(date: .omitted, time: .shortened)
        }
        if calendar.isDate(date, equalTo: now, toGranularity: .year) {
            return date.formatted(.dateTime.month(.abbreviated).day())
        }
        return date.formatted(.dateTime.month(.abbreviated).day().year())
    }

    private func table(rows: [HistoryRow], now: Date) -> some View {
        Table(rows, selection: $state.selectedSessionID, sortOrder: $sortOrder) {
            TableColumn("Project", value: \.project) { row in
                HStack(spacing: 8) {
                    AgentGlyph(agent: row.agent, size: 20)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(row.project).fontWeight(.medium).lineLimit(1)
                        Text(row.title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
            }
            .width(min: 160, ideal: 220)
            TableColumn("Status", value: \.statusRank) { row in
                HStack(spacing: 5) {
                    StatusDot(status: row.status, size: 7)
                    Text(row.status.shortLabel)
                    if row.hasSummary {
                        Image(systemName: "doc.text").foregroundStyle(.secondary).help("Summary written")
                    }
                }
            }
            .width(min: 86, ideal: 96)
            TableColumn("Started", value: \.started) { row in
                Text(Self.startedText(row.started, now: now))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .width(min: 60, ideal: 72)
            TableColumn("Time", value: \.duration) { row in
                Text(Format.duration(row.duration)).monospacedDigit().lineLimit(1)
            }
            .width(min: 52, ideal: 60)
            TableColumn("Cost", value: \.cost) { row in
                Text(Format.cost(row.cost)).monospacedDigit().fontWeight(.medium).lineLimit(1)
            }
            .width(min: 54, ideal: 62)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if let id = ids.first, let session = model.session(id: id) {
                Button("Jump to Session") { model.jump(to: session) }
                Button("Write Summary") { _ = try? model.writeSummary(for: session) }
                Button("Show Log in Finder") {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: session.sourcePath)])
                }
            }
        } primaryAction: { ids in
            if let id = ids.first, let session = model.session(id: id) { model.jump(to: session) }
        }
    }

    private func filteredRows(now: Date) -> [HistoryRow] {
        let query = state.searchText.trimmingCharacters(in: .whitespaces).lowercased()
        let sessions = model.visibleSessions.filter { session in
            guard filter.includes(session.status) else { return false }
            if let agent, session.agent != agent { return false }
            guard !query.isEmpty else { return true }
            return session.projectName.lowercased().contains(query)
                || session.title.lowercased().contains(query)
                || (session.firstPrompt?.lowercased().contains(query) ?? false)
                || (session.gitBranch?.lowercased().contains(query) ?? false)
        }
        return sessions.map { HistoryRow($0, now: now) }.sorted(using: sortOrder)
    }
}
