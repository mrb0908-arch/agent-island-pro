import AgentIslandKit
import SwiftUI

struct SessionDetailView: View {
    let model: AppModel
    let session: SessionSnapshot
    let now: Date
    @State private var summaryText: String?
    @State private var problem: String?
    @State private var jumpMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                header
                actions
                facts
                tokens
                if !session.filesChanged.isEmpty { files }
                summary
                conversation
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task(id: "\(session.id)|\(session.summaryPath ?? "")") { loadSummary() }
        .accessibilityIdentifier("session-detail")
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            AgentGlyph(agent: session.agent, size: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text(session.projectName).font(.title2.weight(.semibold))
                Text(session.title).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                StatusBadge(status: session.status, detail: session.statusDetail)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(Format.cost(session.cost)).font(.system(size: 22, weight: .semibold, design: .rounded).monospacedDigit())
                Text(session.usesEstimatedPrices ? "estimated · some prices guessed" : "estimated cost")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var existingSummaryPath: String? {
        guard let path = session.summaryPath, FileManager.default.fileExists(atPath: path) else { return nil }
        return path
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button {
                    jumpMessage = model.jump(to: session).message
                } label: {
                    Label("Jump to Session", systemImage: "arrow.up.forward.app")
                }
                .buttonStyle(.borderedProminent)
                if let path = existingSummaryPath {
                    Button {
                        NSWorkspace.shared.open(URL(fileURLWithPath: path))
                    } label: {
                        Label("Open Summary", systemImage: "doc.text")
                    }
                } else {
                    Button {
                        writeSummary()
                    } label: {
                        Label("Write Summary", systemImage: "square.and.pencil")
                    }
                }
                Menu {
                    if existingSummaryPath != nil {
                        Button("Rewrite Summary") { writeSummary() }
                    }
                    Button("Show Log in Finder") {
                        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: session.sourcePath)])
                    }
                    if let folder = session.projectPath, FileManager.default.fileExists(atPath: folder) {
                        Button("Show Project in Finder") {
                            NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder)])
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis")
                }
                .menuIndicator(.hidden)
                .fixedSize()
                .help("More actions")
            }
            .controlSize(.regular)
            if let message = jumpMessage ?? problem {
                Text(message).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var facts: some View {
        Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
            fact("Agent", session.agent.displayName)
            fact("Model", session.models.isEmpty ? (session.modelDisplayName ?? "—") : session.models.map(ModelNames.displayName(for:)).joined(separator: ", "))
            fact("Started", session.startedAt?.formatted(date: .abbreviated, time: .shortened) ?? "—")
            fact("Duration", Format.duration(session.duration(now: now)))
            fact("Last activity", Format.ago(session.lastActivityAt, now: now))
            if let branch = session.gitBranch { fact("Branch", branch) }
            fact("Folder", Format.abbreviatedPath(session.projectPath))
            fact("Prompts", "\(session.turnCount)")
            if session.subagentCount > 0 { fact("Sub-agents", "\(session.subagentCount) (included in totals)") }
            fact("Session", session.sessionId)
        }
        .font(.callout)
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func fact(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).foregroundStyle(.secondary).gridColumnAlignment(.trailing)
            Text(value).lineLimit(2)
        }
    }

    private var tokens: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Tokens").font(.headline)
            HStack(spacing: 18) {
                tokenFigure("Input", session.usage.input)
                tokenFigure("Output", session.usage.output)
                tokenFigure("Cache write", session.usage.cacheWrite)
                tokenFigure("Cache read", session.usage.cacheRead)
                tokenFigure("Total", session.usage.total, bold: true)
            }
            if session.costByModel.count > 1 || !session.unpricedModels.isEmpty {
                Divider()
                ForEach(session.costByModel.sorted { $0.value > $1.value }, id: \.key) { model, cost in
                    HStack {
                        Text(ModelNames.displayName(for: model))
                        Spacer()
                        Text(Format.cost(cost)).monospacedDigit()
                    }
                    .font(.callout)
                }
                if !session.unpricedModels.isEmpty {
                    Label("No price for \(session.unpricedModels.joined(separator: ", ")). Add it in Settings › Pricing.", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(SessionStatus.waiting.color)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func tokenFigure(_ title: String, _ value: Int, bold: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(Format.tokens(value)).font(.system(size: 15, weight: bold ? .bold : .medium, design: .rounded).monospacedDigit())
        }
    }

    private var files: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Files changed (\(session.filesChanged.count))").font(.headline)
            ForEach(session.filesChanged.prefix(25), id: \.path) { change in
                HStack(spacing: 6) {
                    Image(systemName: change.kind == .created ? "plus.circle.fill" : change.kind == .deleted ? "minus.circle.fill" : "pencil.circle.fill")
                        .foregroundStyle(change.kind == .created ? SessionStatus.done.color : change.kind == .deleted ? SessionStatus.errored.color : SessionStatus.working.color)
                        .help(change.kind == .created ? "Created" : change.kind == .deleted ? "Deleted" : "Edited")
                    Text(relative(change.path)).font(.system(.callout, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                    if change.edits > 1 { Text("×\(change.edits)").font(.caption).foregroundStyle(.secondary) }
                }
            }
            if session.filesChanged.count > 25 {
                Text("and \(session.filesChanged.count - 25) more").font(.caption).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    private func relative(_ path: String) -> String {
        guard let base = session.projectPath, path.hasPrefix(base + "/") else { return Format.abbreviatedPath(path) }
        return String(path.dropFirst(base.count + 1))
    }

    @ViewBuilder
    private var summary: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Summary").font(.headline)
            if let summaryText {
                MarkdownView(text: summaryText)
                    .textSelection(.enabled)
            } else if session.status.isActive {
                Text("A summary is written to your Summaries folder when this session finishes.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                Text("No summary yet. Summaries are written automatically for sessions that finish while Agent Island runs; use Write Summary for older ones.")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .cardStyle()
    }

    @ViewBuilder
    private var conversation: some View {
        if session.firstPrompt != nil || session.lastMessage != nil || session.lastError != nil {
            VStack(alignment: .leading, spacing: 10) {
                if let prompt = session.firstPrompt {
                    quote("First request", prompt)
                }
                if let last = session.lastMessage {
                    quote("Last message from the agent", last)
                }
                if let error = session.lastError, session.status == .errored {
                    quote("Error", error, tint: SessionStatus.errored.color)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .cardStyle()
        }
    }

    private func quote(_ title: String, _ text: String, tint: Color = .secondary) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 1).fill(tint.opacity(0.5)).frame(width: 3)
                Text(text.clipped(900)).font(.callout).textSelection(.enabled)
            }
        }
    }

    private func loadSummary() {
        guard let path = session.summaryPath else { summaryText = nil; return }
        summaryText = try? String(contentsOfFile: path, encoding: .utf8)
    }

    private func writeSummary() {
        do {
            let url = try model.writeSummary(for: session)
            summaryText = try? String(contentsOf: url, encoding: .utf8)
            problem = "Saved to \(Format.abbreviatedPath(url.path))"
        } catch {
            problem = "Could not write the summary: \(error.localizedDescription)"
        }
    }
}
