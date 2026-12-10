import AgentIslandKit
import AppKit
import Observation
import SwiftUI

/// The menu bar icon (with a count of running agents) and its popover.
@MainActor
final class StatusItemController: NSObject, NSPopoverDelegate {
    private let model: AppModel
    private let statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    private let popover = NSPopover()
    var onOpenMainWindow: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onToggleIsland: (() -> Void)?
    var onRunDemo: (() -> Void)?
    var isIslandVisible: () -> Bool = { false }

    init(model: AppModel) {
        self.model = model
        super.init()
        if let button = statusItem.button {
            button.image = NSImage(named: "menubar.island")
            button.image?.isTemplate = true
            button.imagePosition = .imageLeading
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.setAccessibilityLabel("Agent Island")
            button.setAccessibilityIdentifier("agent-island-status-item")
        }
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self
        popover.contentViewController = NSHostingController(rootView: MenuBarContentView(
            model: model,
            onSelect: { [weak self] session in
                self?.popover.performClose(nil)
                self?.model.jump(to: session)
            },
            onOpenMainWindow: { [weak self] in self?.popover.performClose(nil); self?.onOpenMainWindow?() },
            onOpenSettings: { [weak self] in self?.popover.performClose(nil); self?.onOpenSettings?() },
            onToggleIsland: { [weak self] in self?.onToggleIsland?() },
            isIslandVisible: { [weak self] in self?.isIslandVisible() ?? false },
            onRunDemo: { [weak self] in self?.popover.performClose(nil); self?.onRunDemo?() },
            onAllowAccess: { [weak self] in
                self?.popover.performClose(nil)
                DispatchQueue.main.async { self?.model.askForHomeFolderAccess() }
            }
        ))
        observeCount()
    }

    /// Removes the menu bar icon (the demo session swaps in its own).
    func tearDown() {
        popover.performClose(nil)
        NSStatusBar.system.removeStatusItem(statusItem)
    }

    /// Keeps the "3" next to the icon in sync with the number of running agents.
    private func observeCount() {
        withObservationTracking {
            updateTitle(active: model.activeCount, waiting: model.waitingCount)
        } onChange: { [weak self] in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.observeCount() }
            }
        }
    }

    private func updateTitle(active: Int, waiting: Int) {
        guard let button = statusItem.button else { return }
        if active == 0 {
            button.attributedTitle = NSAttributedString(string: "")
            button.imagePosition = .imageOnly
        } else {
            let font = NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)
            let color: NSColor = waiting > 0 ? (NSColor(named: "WaitingColor") ?? .systemOrange) : .labelColor
            button.attributedTitle = NSAttributedString(string: " \(active)", attributes: [.font: font, .foregroundColor: color])
            button.imagePosition = .imageLeading
        }
        button.toolTip = active == 0 ? "Agent Island: no agents running" : "Agent Island: \(active) running, \(waiting) waiting"
    }

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown {
            popover.performClose(sender)
        } else if let button = statusItem.button {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
            popover.contentViewController?.view.window?.makeKey()
        }
    }
}

/// The popover under the menu bar icon: the same session list as the island.
struct MenuBarContentView: View {
    static let rowHeight: CGFloat = 48
    static let rowSpacing: CGFloat = 2
    static let maxVisibleRows = 7

    static func listHeight(rows: Int) -> CGFloat {
        let visible = CGFloat(min(rows, maxVisibleRows))
        return 12 + visible * rowHeight + max(0, visible - 1) * rowSpacing
    }

    let model: AppModel
    var onSelect: (SessionSnapshot) -> Void
    var onOpenMainWindow: () -> Void
    var onOpenSettings: () -> Void
    var onToggleIsland: () -> Void
    var isIslandVisible: () -> Bool
    var onRunDemo: () -> Void = {}
    var onAllowAccess: () -> Void = {}
    var fixedNow: Date?

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let now = fixedNow ?? context.date
            let sessions = model.islandSessions(now: now)
            VStack(spacing: 0) {
                header(now: now)
                Divider()
                if !model.progress.isComplete {
                    ProgressView(value: model.progress.fraction) {
                        Text("Reading session history…").font(.caption)
                    }
                    .padding(12)
                }
                if sessions.isEmpty {
                    if model.folderAccess.needsHomeAccess {
                        EmptyStateView(
                            symbol: "lock.open",
                            title: "Allow access to your agent logs",
                            message: "Agent Island reads the logs Claude Code, Codex and Gemini keep in your home folder. macOS needs your OK once.",
                            actionTitle: "Allow Access…",
                            action: onAllowAccess
                        )
                        .frame(height: 236)
                    } else {
                        EmptyStateView(
                            symbol: "moon.zzz",
                            title: "No agents running",
                            message: "Start Claude Code, Codex or Gemini in a terminal and it shows up here.",
                            actionTitle: "Try a Demo Session",
                            action: onRunDemo
                        )
                        .frame(height: 216)
                    }
                } else {
                    ScrollView {
                        VStack(spacing: Self.rowSpacing) {
                            ForEach(sessions) { session in
                                Button { onSelect(session) } label: {
                                    SessionRow(session: session, now: now, subagentCount: session.subagentCount)
                                        .frame(height: Self.rowHeight)
                                }
                                .buttonStyle(MenuRowButtonStyle())
                                .help("Jump to this session")
                            }
                        }
                        .padding(6)
                    }
                    .scrollDisabled(sessions.count <= Self.maxVisibleRows)
                    .frame(height: Self.listHeight(rows: sessions.count))
                }
                Divider()
                footer(now: now)
            }
            .frame(width: 380)
        }
    }

    private func header(now: Date) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Agent Island").font(.headline)
                Text(model.activeCount == 0 ? "No agents running" : "\(model.workingCount) working · \(model.waitingCount) waiting")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text(Format.cost(model.cost(on: now)))
                    .font(.system(size: 15, weight: .semibold, design: .rounded).monospacedDigit())
                Text("today").font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(12)
    }

    private func footer(now: Date) -> some View {
        HStack(spacing: 6) {
            Button {
                if model.isMuted(at: now) { model.unmute() } else { model.muteForOneHour() }
            } label: {
                Label(model.isMuted(at: now) ? "Unmute" : "Mute 1 hour", systemImage: model.isMuted(at: now) ? "bell.slash.fill" : "bell")
            }
            .help(model.isMuted(at: now) ? "Notifications are muted. Click to turn them back on." : "Pause notifications for one hour")
            Button {
                onToggleIsland()
            } label: {
                Label(isIslandVisible() ? "Hide island" : "Show island", systemImage: "capsule.tophalf.filled")
            }
            .help("Show or hide the island (⌘⇧A)")
            Spacer()
            Button(action: onOpenMainWindow) { Image(systemName: "macwindow") }
                .help("Open Agent Island Pro")
            Button(action: onOpenSettings) { Image(systemName: "gearshape") }
                .help("Settings")
            Button { NSApp.terminate(nil) } label: { Image(systemName: "power") }
                .help("Quit Agent Island Pro")
        }
        .buttonStyle(.borderless)
        .labelStyle(.titleAndIcon)
        .font(.system(size: 12))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }
}

/// A list row that highlights on hover and press.
struct MenuRowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        RowBody(configuration: configuration)
    }

    private struct RowBody: View {
        let configuration: ButtonStyleConfiguration
        @State private var hovering = false

        var body: some View {
            configuration.label
                .background(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.primary.opacity(configuration.isPressed ? 0.12 : (hovering ? 0.06 : 0)))
                )
                .onHover { hovering = $0 }
        }
    }
}
