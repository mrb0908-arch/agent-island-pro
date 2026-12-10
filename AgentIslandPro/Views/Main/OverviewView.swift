import AgentIslandKit
import Charts
import SwiftUI

struct OverviewView: View {
    let model: AppModel
    let state: MainWindowState
    var fixedNow: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = fixedNow ?? context.date
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    tiles(now: now)
                    runningSection(now: now)
                    trendSection(now: now)
                    recentSection(now: now)
                }
                .padding(24)
                .frame(maxWidth: 1100, alignment: .leading)
            }
        }
        .navigationTitle("Overview")
    }

    private func tiles(now: Date) -> some View {
        let week = model.dailyCosts(days: 7, now: now).reduce(0) { $0 + $1.cost }
        let todayKey = LogTime.dayKey(now)
        let todaysSessions = model.visibleSessions.filter { $0.costByDay[todayKey] != nil || ($0.lastActivityAt.map { LogTime.dayKey($0) } == todayKey) }
        return HStack(spacing: 12) {
            StatTile(title: "Running now", value: "\(model.activeCount)", caption: "\(model.workingCount) working · \(model.waitingCount) waiting", symbol: "bolt.horizontal.circle")
            StatTile(title: "Spent today", value: Format.cost(model.cost(on: now)), caption: "\(todaysSessions.count) session\(todaysSessions.count == 1 ? "" : "s") today", symbol: "dollarsign.circle")
            StatTile(title: "Last 7 days", value: Format.cost(week), caption: "about \(Format.cost(week / 7)) a day", symbol: "calendar")
            StatTile(title: "All sessions", value: Format.grouped(model.visibleSessions.count), caption: "found on this Mac", symbol: "tray.full")
        }
    }

    @ViewBuilder
    private func runningSection(now: Date) -> some View {
        let active = model.activeSessions
        VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Running now", subtitle: active.isEmpty ? nil : "Click a session to jump to its window")
            if active.isEmpty {
                HStack(spacing: 12) {
                    Image(systemName: "moon.zzz").font(.title2).foregroundStyle(.tertiary)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("No agents running").font(.headline)
                        Text("Start Claude Code, Codex or Gemini in a terminal. New sessions show up within a second.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .cardStyle()
            } else {
                VStack(spacing: 0) {
                    ForEach(active) { session in
                        HStack {
                            Button { model.jump(to: session) } label: {
                                SessionRow(session: session, now: now, subagentCount: session.subagentCount)
                            }
                            .buttonStyle(MenuRowButtonStyle())
                            .help("Jump to this session")
                            Button {
                                state.show(sessionID: session.id)
                            } label: {
                                Image(systemName: "info.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("Show details")
                        }
                        if session.id != active.last?.id { Divider().padding(.leading, 48) }
                    }
                }
                .cardStyle()
            }
        }
    }

    private func trendSection(now: Date) -> some View {
        let points = model.dailyCosts(days: 14, now: now)
        return VStack(alignment: .leading, spacing: 10) {
            SectionHeader(title: "Last 14 days", subtitle: "Estimated spend per day")
            if points.isEmpty {
                Text("No costs recorded in the last two weeks.")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .cardStyle()
            } else {
                DailyCostChart(points: points, days: 14, now: now, compact: true)
                    .frame(height: 150)
                    .cardStyle()
            }
        }
    }

    @ViewBuilder
    private func recentSection(now: Date) -> some View {
        let recent = model.visibleSessions.filter { $0.status.isFinished }.prefix(6)
        if !recent.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionHeader(title: "Recently finished", subtitle: nil)
                VStack(spacing: 0) {
                    ForEach(Array(recent)) { session in
                        Button { state.show(sessionID: session.id) } label: {
                            HStack {
                                SessionRow(session: session, now: now)
                                if session.summaryPath != nil {
                                    Image(systemName: "doc.text")
                                        .foregroundStyle(.secondary)
                                        .help("A summary was written for this session")
                                }
                            }
                        }
                        .buttonStyle(MenuRowButtonStyle())
                        if session.id != recent.last?.id { Divider().padding(.leading, 48) }
                    }
                }
                .cardStyle()
            }
        }
    }
}

struct SectionHeader: View {
    let title: String
    var subtitle: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.title3.weight(.semibold))
            if let subtitle {
                Text(subtitle).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
        }
    }
}
