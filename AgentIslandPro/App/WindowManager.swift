import AppKit
import SwiftUI

/// Creates and reuses the app's windows. The app shows a Dock icon only while
/// one of these windows is open; otherwise it lives in the menu bar.
@MainActor
final class WindowManager: NSObject, NSWindowDelegate {
    enum Kind: String {
        case main, settings, onboarding, accessibility, testMode, demo
    }

    private var windows: [Kind: NSWindow] = [:]
    /// Called when one of the windows closes.
    var onClose: ((Kind) -> Void)?
    var keepsDockIcon = false
    /// When false, windows appear without taking focus from the app you are
    /// using (automated test runs).
    var activatesApp = true

    func window(_ kind: Kind) -> NSWindow? { windows[kind] }

    func show<Content: View>(_ kind: Kind, title: String, size: CGSize, resizable: Bool = true, content: () -> Content) {
        if let window = windows[kind] {
            bringForward(window)
            return
        }
        var style: NSWindow.StyleMask = [.titled, .closable, .miniaturizable]
        if resizable { style.insert(.resizable) }
        if kind == .main { style.insert(.fullSizeContentView) }
        let window = NSWindow(contentRect: CGRect(origin: .zero, size: size), styleMask: style, backing: .buffered, defer: false)
        window.title = title
        window.isReleasedWhenClosed = false
        window.contentViewController = NSHostingController(rootView: content())
        window.setContentSize(size)
        window.delegate = self
        window.identifier = NSUserInterfaceItemIdentifier(kind.rawValue)
        window.setFrameAutosaveName("AgentIsland.\(kind.rawValue)")
        if kind == .main {
            window.titlebarAppearsTransparent = false
            window.toolbarStyle = .unified
        }
        if !window.setFrameUsingName("AgentIsland.\(kind.rawValue)") {
            window.center()
        }
        windows[kind] = window
        bringForward(window)
    }

    func close(_ kind: Kind) {
        windows[kind]?.close()
    }

    private func bringForward(_ window: NSWindow) {
        guard activatesApp else {
            window.orderFrontRegardless()
            return
        }
        if NSApp.activationPolicy() != .regular {
            NSApp.setActivationPolicy(.regular)
        }
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow else { return }
        if let entry = windows.first(where: { $0.value === window }) {
            windows[entry.key] = nil
            onClose?(entry.key)
        }
        // Back to a menu bar app when the last window closes.
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.keepsDockIcon else { return }
            if self.windows.isEmpty, NSApp.activationPolicy() != .accessory {
                NSApp.setActivationPolicy(.accessory)
            }
        }
    }
}
