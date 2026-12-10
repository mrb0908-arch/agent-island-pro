import AgentIslandKit
import SwiftUI

enum MainSection: String, CaseIterable, Identifiable, Hashable {
    case overview, history, costs

    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .history: return "History"
        case .costs: return "Costs"
        }
    }

    var symbol: String {
        switch self {
        case .overview: return "gauge.with.dots.needle.50percent"
        case .history: return "clock.arrow.circlepath"
        case .costs: return "chart.bar.xaxis"
        }
    }
}

/// Navigation state of the main window, shared so notifications and the island can open a session.
@MainActor
@Observable
final class MainWindowState {
    var section: MainSection = .overview
    var selectedSessionID: String?
    var searchText = ""

    func show(sessionID: String) {
        section = .history
        selectedSessionID = sessionID
        searchText = ""
    }
}

private struct RenderingScreenshotKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// True while the app draws its own screenshots off screen.
    var isRenderingScreenshot: Bool {
        get { self[RenderingScreenshotKey.self] }
        set { self[RenderingScreenshotKey.self] = newValue }
    }
}

struct MainView: View {
    let model: AppModel
    @Bindable var state: MainWindowState
    var fixedNow: Date?
    @Environment(\.isRenderingScreenshot) private var isRenderingScreenshot

    var body: some View {
        NavigationSplitView {
            Group {
                if isRenderingScreenshot {
                    ScreenshotSidebar(selection: state.section)
                } else {
                    List(selection: $state.section) {
                        ForEach(MainSection.allCases) { section in
                            Label(section.title, systemImage: section.symbol)
                                .tag(section)
                                .accessibilityIdentifier("sidebar-\(section.rawValue)")
                        }
                    }
                }
            }
            .navigationSplitViewColumnWidth(min: 170, ideal: 190, max: 240)
            .safeAreaInset(edge: .bottom) {
                SidebarFooter(model: model, now: fixedNow ?? Date())
            }
        } detail: {
            switch state.section {
            case .overview:
                OverviewView(model: model, state: state, fixedNow: fixedNow)
            case .history:
                HistoryView(model: model, state: state, fixedNow: fixedNow)
            case .costs:
                CostsView(model: model, fixedNow: fixedNow)
            }
        }
        .frame(minWidth: 1040, minHeight: 620)
    }
}

/// The sidebar as drawn in screenshots. The system's selection highlight is a
/// live material that off-screen drawing can't capture (it comes out black),
/// so screenshots draw the same rows with a plain accent-colored highlight.
private struct ScreenshotSidebar: View {
    let selection: MainSection
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            ForEach(MainSection.allCases) { section in
                let selected = section == selection
                HStack(spacing: 7) {
                    Image(systemName: section.symbol)
                        .foregroundStyle(selected ? Color.white : Color.accentColor)
                        .frame(width: 20)
                    // Fixed colors: the sidebar's vibrant text can't be drawn off screen.
                    Text(section.title)
                        .foregroundStyle(selected ? Color.white : Color(white: colorScheme == .dark ? 0.92 : 0.1))
                }
                .font(.body)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(selected ? Color.accentColor : Color.clear)
                )
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.top, 10)
    }
}

private struct SidebarFooter: View {
    let model: AppModel
    let now: Date
    @Environment(\.isRenderingScreenshot) private var isRenderingScreenshot
    @Environment(\.colorScheme) private var colorScheme

    // Screenshots use fixed colors; vibrant text can't be drawn off screen.
    private var primaryText: Color {
        isRenderingScreenshot ? Color(white: colorScheme == .dark ? 0.92 : 0.1) : .primary
    }

    private var secondaryText: Color {
        isRenderingScreenshot ? Color(white: colorScheme == .dark ? 0.62 : 0.42) : .secondary
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if !model.progress.isComplete {
                ProgressView(value: model.progress.fraction) {
                    Text("Reading history…").font(.caption)
                }
                .controlSize(.small)
            }
            if model.isMuted(at: now), let until = model.settings.mutedUntil {
                Label("Muted until \(until.formatted(date: .omitted, time: .shortened))", systemImage: "bell.slash.fill")
                    .font(.caption)
                    .foregroundStyle(SessionStatus.waiting.color)
            }
            HStack {
                Text("Today").font(.caption).foregroundStyle(secondaryText)
                Spacer()
                Text(Format.cost(model.cost(on: now))).font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(primaryText)
            }
        }
        .padding(12)
    }
}
