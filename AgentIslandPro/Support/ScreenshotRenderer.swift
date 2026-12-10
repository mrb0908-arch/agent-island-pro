import AgentIslandKit
import AppKit
import SwiftUI

/// Renders marketing screenshots from demo data into PNG files.
///
/// Views are drawn in an off-screen window, so nothing appears on the
/// screen and no screen recording permission is needed.
@MainActor
enum ScreenshotRenderer {
    /// An app model filled with demo sessions, and the temporary folder it writes to.
    private static func demoModel(now: Date) -> (AppModel, URL) {
        let support = FileManager.default.temporaryDirectory.appendingPathComponent("AgentIslandProScreenshots-\(UUID().uuidString.prefix(6))", isDirectory: true)
        let defaults = UserDefaults(suiteName: "com.shoveltowntech.AgentIslandPro.screenshots") ?? .standard
        defaults.removePersistentDomain(forName: "com.shoveltowntech.AgentIslandPro.screenshots")
        let settings = AppSettings(defaults: defaults, home: "/Users/demo")
        var configuration = AppModel.Configuration(paths: AppPaths(supportFolder: support))
        configuration.roots = WatchedRoot.defaults(home: "/Users/demo")
        configuration.summaryFolder = support.appendingPathComponent("Summaries")
        let model = AppModel(settings: settings, configuration: configuration, notifier: RecordingNotificationSink())
        model.loadDemoSessions(DemoData.sessions(now: now, summaryFolder: configuration.summaryFolder))
        return (model, support)
    }

    /// Plain captures of each surface for the website: no desktop, no window
    /// frame. The island is drawn on a transparent background.
    static func renderCaptures(to folder: URL) async -> [URL] {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let now = demoNow()
        let (model, support) = demoModel(now: now)
        defer { try? FileManager.default.removeItem(at: support) }

        let notched = IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), hasNotch: true, notchWidth: 186, barHeight: 37)
        let islandState = IslandState(geometry: notched)
        islandState.isExpanded = true
        let islandSize = notched.expandedSize(rows: model.islandSessions(now: now).count, showsProgress: !model.progress.isComplete)
        let island = IslandRootView(model: model, state: islandState, onToggle: {}, onSelect: { _ in }, onOpenApp: {}, onOpenSettings: {}, fixedNow: now)
        let menu = MenuBarContentView(model: model, onSelect: { _ in }, onOpenMainWindow: {}, onOpenSettings: {}, onToggleIsland: {}, isIslandVisible: { true }, fixedNow: now)
            .background(Color(nsColor: .windowBackgroundColor))
        let window = CGSize(width: 1180, height: 700)

        let captures: [(String, CGSize?, NSAppearance.Name, Bool, AnyView)] = [
            ("island.png", CGSize(width: islandSize.width, height: islandSize.height.rounded(.up)), .darkAqua, true, AnyView(island)),
            ("menu-bar.png", nil, .aqua, false, AnyView(menu)),
            ("history.png", window, .aqua, false, AnyView(MainView(model: model, state: historyState(model: model), fixedNow: now).background(.background))),
            ("costs.png", window, .darkAqua, false, AnyView(MainView(model: model, state: sectionState(.costs), fixedNow: now).background(.background))),
            ("overview.png", window, .aqua, false, AnyView(MainView(model: model, state: sectionState(.overview), fixedNow: now).background(.background))),
        ]
        var written: [URL] = []
        for (name, size, appearance, transparent, view) in captures {
            if let data = await png(of: view, size: size, appearance: appearance, transparent: transparent) {
                let url = folder.appendingPathComponent(name)
                try? data.write(to: url)
                written.append(url)
            }
        }
        return written
    }

    static func renderAll(to folder: URL) async -> [URL] {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let now = demoNow()
        let (model, support) = demoModel(now: now)

        var written: [URL] = []
        let scenes: [(String, CGSize, NSAppearance.Name, AnyView)] = [
            ("1-island.png", CGSize(width: 1280, height: 800), .darkAqua, AnyView(IslandScene(model: model, now: now))),
            ("2-history.png", CGSize(width: 1280, height: 800), .aqua, AnyView(WindowScene(title: "Agent Island Pro", wallpaper: .light) {
                MainView(model: model, state: historyState(model: model), fixedNow: now)
            })),
            ("3-costs.png", CGSize(width: 1280, height: 800), .darkAqua, AnyView(WindowScene(title: "Agent Island Pro", wallpaper: .dark) {
                MainView(model: model, state: sectionState(.costs), fixedNow: now)
            })),
            ("4-menu-bar.png", CGSize(width: 1280, height: 800), .aqua, AnyView(MenuBarScene(model: model, now: now))),
        ]
        for (name, size, appearance, view) in scenes {
            if let data = await png(of: view, size: size, appearance: appearance) {
                let url = folder.appendingPathComponent(name)
                try? data.write(to: url)
                written.append(url)
            }
        }
        try? FileManager.default.removeItem(at: support)
        return written
    }

    /// A fixed weekday morning so screenshots look the same every time they are made.
    static func demoNow() -> Date {
        var components = Calendar.current.dateComponents([.year, .month, .day], from: Date())
        components.hour = 10
        components.minute = 24
        return Calendar.current.date(from: components) ?? Date()
    }

    private static func historyState(model: AppModel) -> MainWindowState {
        let state = MainWindowState()
        state.section = .history
        state.selectedSessionID = model.visibleSessions.first { $0.status == .done && $0.summaryPath != nil }?.id
        return state
    }

    private static func sectionState(_ section: MainSection) -> MainWindowState {
        let state = MainWindowState()
        state.section = section
        return state
    }

    /// Draws `view` off screen at 2x and returns PNG data. Without a size the
    /// view gets its own ideal size.
    static func png<V: View>(of view: V, size requested: CGSize?, appearance: NSAppearance.Name, transparent: Bool = false) async -> Data? {
        let root = view.environment(\.isRenderingScreenshot, true)
        let size: CGSize
        if let requested {
            size = requested
        } else {
            let fitted = NSHostingView(rootView: root).fittingSize
            size = CGSize(width: fitted.width.rounded(.up), height: fitted.height.rounded(.up))
        }
        let hosting = NSHostingView(rootView: root.frame(width: size.width, height: size.height))
        hosting.frame = CGRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: CGRect(x: -40_000, y: -40_000, width: size.width, height: size.height), styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: appearance)
        if transparent {
            window.isOpaque = false
            window.backgroundColor = .clear
        }
        window.contentView = hosting
        window.orderFrontRegardless()
        try? await Task.sleep(for: .milliseconds(900))
        hosting.layoutSubtreeIfNeeded()
        hosting.display()
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ) else { return nil }
        rep.size = size
        hosting.cacheDisplay(in: hosting.bounds, to: rep)
        window.orderOut(nil)
        window.close()
        return rep.representation(using: .png, properties: [:])
    }
}

// MARK: - Scenes

private enum Wallpaper {
    case light, dark

    var gradient: LinearGradient {
        switch self {
        case .light:
            return LinearGradient(colors: [Color(red: 0.80, green: 0.86, blue: 0.97), Color(red: 0.93, green: 0.88, blue: 0.96)], startPoint: .topLeading, endPoint: .bottomTrailing)
        case .dark:
            return LinearGradient(colors: [Color(red: 0.07, green: 0.09, blue: 0.20), Color(red: 0.20, green: 0.10, blue: 0.28)], startPoint: .topLeading, endPoint: .bottomTrailing)
        }
    }
}

/// A desktop with a menu bar and a notch, the island open over it.
private struct IslandScene: View {
    let model: AppModel
    let now: Date

    var body: some View {
        let geometry = IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1280, height: 800), hasNotch: true, notchWidth: 186, barHeight: 37)
        let state = IslandState(geometry: geometry)
        state.isExpanded = true
        return ZStack(alignment: .top) {
            DesktopBackground(dark: true)
            TerminalMock()
                .frame(width: 600, height: 330)
                .offset(x: -270, y: 410)
            MenuBarMock(dark: true, appName: "Terminal", now: now)
            IslandRootView(model: model, state: state, onToggle: {}, onSelect: { _ in }, onOpenApp: {}, onOpenSettings: {}, fixedNow: now)
                .frame(width: 1280, height: 800, alignment: .top)
        }
        .frame(width: 1280, height: 800)
    }
}

/// The menu bar popover over a light desktop.
private struct MenuBarScene: View {
    let model: AppModel
    let now: Date

    var body: some View {
        ZStack(alignment: .topTrailing) {
            DesktopBackground(dark: false)
            MenuBarMock(dark: false, appName: "Finder", now: now, highlightStatusItem: true, activeCount: model.activeCount)
            MenuBarContentView(model: model, onSelect: { _ in }, onOpenMainWindow: {}, onOpenSettings: {}, onToggleIsland: {}, isIslandVisible: { true }, fixedNow: now)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.black.opacity(0.12), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.25), radius: 24, y: 10)
                .padding(.top, 44)
                .padding(.trailing, 168)
        }
        .frame(width: 1280, height: 800)
        .environment(\.colorScheme, .light)
    }
}

/// A window frame (title bar and traffic lights) around real app content.
private struct WindowScene<Content: View>: View {
    let title: String
    let wallpaper: Wallpaper
    @ViewBuilder var content: () -> Content

    var body: some View {
        ZStack {
            wallpaper.gradient
            VStack(spacing: 0) {
                ZStack {
                    HStack(spacing: 8) {
                        Circle().fill(Color(red: 1, green: 0.37, blue: 0.34)).frame(width: 12, height: 12)
                        Circle().fill(Color(red: 1, green: 0.74, blue: 0.18)).frame(width: 12, height: 12)
                        Circle().fill(Color(red: 0.16, green: 0.79, blue: 0.25)).frame(width: 12, height: 12)
                        Spacer()
                    }
                    .padding(.leading, 14)
                    Text(title).font(.system(size: 13, weight: .semibold)).foregroundStyle(.secondary)
                }
                .frame(height: 32)
                .background(.bar)
                Divider()
                content()
            }
            .frame(width: 1180, height: 720)
            .background(.background)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.black.opacity(0.15), lineWidth: 0.5))
            .shadow(color: .black.opacity(0.3), radius: 30, y: 14)
        }
        .frame(width: 1280, height: 800)
    }
}

private struct DesktopBackground: View {
    let dark: Bool

    var body: some View {
        ZStack {
            (dark ? Wallpaper.dark : Wallpaper.light).gradient
            Circle()
                .fill((dark ? Color.purple : Color.blue).opacity(dark ? 0.35 : 0.18))
                .frame(width: 700, height: 700)
                .blur(radius: 120)
                .offset(x: 380, y: 260)
            Circle()
                .fill((dark ? Color.teal : Color.pink).opacity(dark ? 0.25 : 0.15))
                .frame(width: 600, height: 600)
                .blur(radius: 120)
                .offset(x: -420, y: -160)
        }
    }
}

private struct MenuBarMock: View {
    let dark: Bool
    let appName: String
    let now: Date
    var highlightStatusItem = false
    var activeCount = 0

    var body: some View {
        HStack(spacing: 18) {
            Text(appName).fontWeight(.bold)
            ForEach(["File", "Edit", "View", "Window", "Help"], id: \.self) { Text($0) }
            Spacer()
            HStack(spacing: 4) {
                Image("menubar.island").renderingMode(.template).resizable().scaledToFit().frame(width: 18, height: 12)
                if activeCount > 0 { Text("\(activeCount)").monospacedDigit().fontWeight(.semibold) }
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(RoundedRectangle(cornerRadius: 5).fill(highlightStatusItem ? Color.primary.opacity(0.12) : .clear))
            Image(systemName: "wifi")
            Image(systemName: "battery.75percent")
            Image(systemName: "magnifyingglass")
            Text(now.formatted(.dateTime.weekday(.abbreviated).hour().minute()))
        }
        .font(.system(size: 13))
        .foregroundStyle(dark ? .white : .black)
        .padding(.horizontal, 18)
        .frame(height: 37)
        .background(dark ? Color.black.opacity(0.35) : Color.white.opacity(0.45))
    }
}

private struct TerminalMock: View {
    private let lines: [(String, Color)] = [
        ("~/Projects/weather-app (fix/login-race) $ claude", .white),
        ("Fix the flaky login test", Color(white: 0.8)),
        ("", .white),
        ("● Running the login tests", Color(red: 0.55, green: 0.75, blue: 1)),
        ("  Test Suite 'LoginTests' failed: 1 of 12", Color(white: 0.6)),
        ("● Editing Tests/LoginTests.swift", Color(red: 0.55, green: 0.75, blue: 1)),
        ("", .white),
        ("  Allow this edit?  1. Yes   2. No", Color(red: 1, green: 0.78, blue: 0.35)),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 7) {
                Circle().fill(Color(red: 1, green: 0.37, blue: 0.34)).frame(width: 11, height: 11)
                Circle().fill(Color(red: 1, green: 0.74, blue: 0.18)).frame(width: 11, height: 11)
                Circle().fill(Color(red: 0.16, green: 0.79, blue: 0.25)).frame(width: 11, height: 11)
                Spacer()
                Text("weather-app").font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.6))
                Spacer()
            }
            .padding(.horizontal, 12)
            .frame(height: 30)
            VStack(alignment: .leading, spacing: 5) {
                ForEach(Array(lines.enumerated()), id: \.offset) { _, line in
                    Text(line.0).foregroundStyle(line.1)
                }
            }
            .font(.system(size: 13, design: .monospaced))
            .padding(16)
            Spacer()
        }
        .background(Color(red: 0.09, green: 0.09, blue: 0.12).opacity(0.94))
        .clipShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.4), radius: 26, y: 12)
    }
}
