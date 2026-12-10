import AgentIslandKit
import AppKit
import Observation
import SwiftUI

/// UI state of the island shared between the panel controller and its SwiftUI view.
@MainActor
@Observable
final class IslandState {
    var isExpanded = false
    /// Expanded by a click (stays open until clicked again or the mouse leaves after a while).
    var isPinned = false
    var geometry: IslandGeometry
    var jumpMessage: String?

    init(geometry: IslandGeometry) {
        self.geometry = geometry
    }
}

/// A borderless panel that floats over the menu bar and never takes focus.
final class IslandPanel: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .statusBar
        collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        isOpaque = false
        backgroundColor = .clear
        hasShadow = false
        hidesOnDeactivate = false
        isMovable = false
        isReleasedWhenClosed = false
        animationBehavior = .none
        setAccessibilityIdentifier("agent-island")
        setAccessibilityLabel("Agent Island")
    }

    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Hosting view that reports mouse enter/exit even while another app is active.
final class IslandHostingView<Content: View>: NSHostingView<Content> {
    var onHoverChange: ((Bool) -> Void)?
    private var trackingArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea { removeTrackingArea(trackingArea) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        super.mouseEntered(with: event)
        onHoverChange?(true)
    }

    override func mouseExited(with event: NSEvent) {
        super.mouseExited(with: event)
        onHoverChange?(false)
    }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns the island panel: placement at the notch, expand/collapse, show/hide.
@MainActor
final class IslandController {
    private let model: AppModel
    private let panel = IslandPanel()
    let state: IslandState
    private var hostingView: IslandHostingView<IslandRootView>!
    private var hoverWork: DispatchWorkItem?
    private var shrinkWork: DispatchWorkItem?
    private var observers: [NSObjectProtocol] = []
    var onOpenMainWindow: (() -> Void)?
    var onOpenSettings: (() -> Void)?

    init(model: AppModel) {
        self.model = model
        let screen = IslandGeometry.preferredScreen()
        state = IslandState(geometry: screen.map(IslandGeometry.init(screen:)) ?? IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1440, height: 900), hasNotch: false, notchWidth: 0, barHeight: 24))

        let root = IslandRootView(
            model: model,
            state: state,
            onToggle: { [weak self] in self?.toggleExpandedByClick() },
            onSelect: { [weak self] session in self?.select(session) },
            onOpenApp: { [weak self] in self?.collapse(); self?.onOpenMainWindow?() },
            onOpenSettings: { [weak self] in self?.collapse(); self?.onOpenSettings?() },
            onRowsChanged: { [weak self] _ in
                guard let self, self.state.isExpanded else { return }
                self.applyFrame(expanded: true)
            }
        )
        hostingView = IslandHostingView(rootView: root)
        hostingView.onHoverChange = { [weak self] inside in self?.hoverChanged(inside) }
        panel.contentView = hostingView
        applyFrame(expanded: false)

        observers.append(NotificationCenter.default.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.screenChanged() }
        })
    }

    var isVisible: Bool { panel.isVisible }

    func show() {
        screenChanged()
        panel.orderFrontRegardless()
    }

    func hide() {
        collapse()
        panel.orderOut(nil)
    }

    /// Removes the island for good (the demo session swaps in its own).
    func tearDown() {
        hoverWork?.cancel()
        shrinkWork?.cancel()
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers.removeAll()
        panel.orderOut(nil)
        panel.contentView = nil
    }

    func toggleVisibility() {
        if panel.isVisible {
            hide()
            model.settings.showIsland = false
        } else {
            model.settings.showIsland = true
            show()
        }
    }

    // MARK: Expand and collapse

    private func hoverChanged(_ inside: Bool) {
        hoverWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if inside {
                if self.model.settings.expandIslandOnHover { self.expand() }
            } else if !self.state.isPinned {
                self.collapse()
            } else {
                // A pinned island closes once the pointer has been away for a while.
                self.state.isPinned = false
                self.collapse()
            }
        }
        hoverWork = work
        let delay = inside ? 0.12 : (state.isPinned ? 1.2 : 0.35)
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func toggleExpandedByClick() {
        if state.isExpanded {
            state.isPinned = false
            collapse()
        } else {
            state.isPinned = true
            expand()
        }
    }

    func expand() {
        guard !state.isExpanded else { return }
        shrinkWork?.cancel()
        applyFrame(expanded: true)
        withAnimation(.spring(response: 0.38, dampingFraction: 0.82)) {
            state.isExpanded = true
        }
    }

    func collapse() {
        guard state.isExpanded else { return }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.9)) {
            state.isExpanded = false
        }
        let work = DispatchWorkItem { [weak self] in
            guard let self, !self.state.isExpanded else { return }
            self.applyFrame(expanded: false)
        }
        shrinkWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    /// Opens the island and keeps it open (used by test mode so it can be observed).
    func expandPinned() {
        state.isPinned = true
        expand()
    }

    private func select(_ session: SessionSnapshot) {
        let outcome = model.jump(to: session)
        state.jumpMessage = outcome.message
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5) { [weak self] in
            self?.state.jumpMessage = nil
        }
        if outcome.result != .nothingFound, outcome.result != .demo {
            state.isPinned = false
            collapse()
        }
    }

    // MARK: Placement

    /// The panel is grown before the SwiftUI shape expands inside it, and
    /// shrunk after it collapses, so it never blocks clicks it does not need.
    private func applyFrame(expanded: Bool) {
        let geometry = state.geometry
        let rows = model.islandSessions(now: Date()).count
        let size = expanded ? geometry.expandedSize(rows: rows, showsProgress: !model.progress.isComplete) : geometry.collapsedSize
        panel.setFrame(geometry.topCenteredFrame(size: size), display: true)
    }

    private func screenChanged() {
        guard let screen = IslandGeometry.preferredScreen() else { return }
        let geometry = IslandGeometry(screen: screen)
        if geometry != state.geometry {
            state.geometry = geometry
        }
        applyFrame(expanded: state.isExpanded)
    }
}
