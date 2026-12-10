import AgentIslandKit
import AppKit
import SwiftUI
import UserNotifications

enum SettingsTab: String, CaseIterable, Identifiable {
    case general, notifications, folders, pricing, permissions, about
    var id: String { rawValue }
}

/// Actions the settings screens need from the app.
@MainActor
struct SettingsActions {
    var setIslandVisible: (Bool) -> Void
    var setHotKeyEnabled: (Bool) -> Void
    var requestNotifications: (@escaping @MainActor (Bool) -> Void) -> Void
    var notificationStatus: (@escaping @MainActor (UNAuthorizationStatus) -> Void) -> Void
    var showOnboarding: () -> Void
    var runDemo: () -> Void = {}
}

struct SettingsView: View {
    let model: AppModel
    let actions: SettingsActions
    @State var tab: SettingsTab = .general

    var body: some View {
        TabView(selection: $tab) {
            GeneralSettingsView(model: model, actions: actions)
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            NotificationSettingsView(model: model, actions: actions)
                .tabItem { Label("Notifications", systemImage: "bell.badge") }
                .tag(SettingsTab.notifications)
            FoldersSettingsView(model: model)
                .tabItem { Label("Folders", systemImage: "folder") }
                .tag(SettingsTab.folders)
            PricingSettingsView(model: model)
                .tabItem { Label("Pricing", systemImage: "dollarsign.circle") }
                .tag(SettingsTab.pricing)
            PermissionsSettingsView(model: model, actions: actions)
                .tabItem { Label("Permissions", systemImage: "lock.shield") }
                .tag(SettingsTab.permissions)
            AboutView()
                .tabItem { Label("About", systemImage: "info.circle") }
                .tag(SettingsTab.about)
        }
        .frame(width: 720, height: 520)
    }
}

// MARK: - General

struct GeneralSettingsView: View {
    let model: AppModel
    let actions: SettingsActions
    @State private var launchAtLogin = LaunchAtLogin.isEnabled
    @State private var loginProblem: String?

    var body: some View {
        @Bindable var settings = model.settings
        Form {
            Section("Island") {
                Toggle("Show the island at the top of the screen", isOn: Binding(
                    get: { settings.showIsland },
                    set: { actions.setIslandVisible($0) }
                ))
                Toggle("Open the island when the pointer moves over it", isOn: $settings.expandIslandOnHover)
                Toggle("⌘⇧A shows or hides the island", isOn: Binding(
                    get: { settings.hotKeyEnabled },
                    set: { actions.setHotKeyEnabled($0) }
                ))
                Picker("Keep finished sessions in the island for", selection: $settings.recentSessionMinutes) {
                    Text("10 minutes").tag(10)
                    Text("30 minutes").tag(30)
                    Text("1 hour").tag(60)
                    Text("4 hours").tag(240)
                }
            }
            Section("Startup") {
                Toggle("Open Agent Island Pro at login", isOn: Binding(
                    get: { launchAtLogin },
                    set: { newValue in
                        loginProblem = LaunchAtLogin.set(newValue)
                        launchAtLogin = LaunchAtLogin.isEnabled
                        if LaunchAtLogin.needsApproval {
                            loginProblem = "Approve Agent Island Pro in System Settings › General › Login Items."
                        }
                    }
                ))
                if let loginProblem {
                    Text(loginProblem).font(.caption).foregroundStyle(.secondary)
                }
                HStack {
                    Button("Show Welcome Screen Again") { actions.showOnboarding() }
                    Button("Try a Demo Session") { actions.runDemo() }
                }
            }
            Section("Session summaries") {
                Toggle("Write a Markdown summary when a session finishes", isOn: $settings.writeSummaries)
                LabeledContent("Folder") {
                    HStack {
                        Text(Format.abbreviatedPath(settings.summaryFolderPath))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .foregroundStyle(.secondary)
                        Button("Choose…") { chooseSummaryFolder() }
                        Button("Show") {
                            let url = settings.summaryFolder
                            try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
                            NSWorkspace.shared.open(url)
                        }
                    }
                }
            }
        }
        .formStyle(.grouped)
        .onAppear { launchAtLogin = LaunchAtLogin.isEnabled }
    }

    private func chooseSummaryFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.prompt = "Use Folder"
        panel.directoryURL = model.settings.summaryFolder
        if panel.runModal() == .OK, let url = panel.url {
            model.folderAccess.remember(url)
            model.settings.summaryFolderPath = url.path
        }
    }
}

// MARK: - Notifications

struct NotificationSettingsView: View {
    let model: AppModel
    let actions: SettingsActions
    @State private var status: UNAuthorizationStatus = .notDetermined

    var body: some View {
        @Bindable var settings = model.settings
        TimelineView(.periodic(from: .now, by: 5)) { context in
            Form {
                Section {
                    Text("Agent Island sends only two kinds of notifications, and nothing else.")
                        .foregroundStyle(.secondary)
                    Toggle("When a session finishes or stops on an error", isOn: Binding(
                        get: { settings.notifyOnFinish },
                        set: { settings.notifyOnFinish = $0; model.rulesDidChange() }
                    ))
                    Toggle(isOn: Binding(
                        get: { settings.notifyOnWaiting },
                        set: { settings.notifyOnWaiting = $0; model.rulesDidChange() }
                    )) {
                        Stepper(value: Binding(
                            get: { settings.waitingThresholdMinutes },
                            set: { settings.waitingThresholdMinutes = max(1, min(60, $0)); model.rulesDidChange() }
                        ), in: 1...60) {
                            Text("When a session has waited for input for more than \(settings.waitingThresholdMinutes) minute\(settings.waitingThresholdMinutes == 1 ? "" : "s")")
                        }
                    }
                }
                Section("Quiet time") {
                    HStack {
                        if model.isMuted(at: context.date), let until = settings.mutedUntil {
                            Label("Muted until \(until.formatted(date: .omitted, time: .shortened))", systemImage: "bell.slash.fill")
                                .foregroundStyle(SessionStatus.waiting.color)
                            Spacer()
                            Button("Unmute") { model.unmute() }
                        } else {
                            Label("Notifications are on", systemImage: "bell")
                            Spacer()
                            Button("Mute for 1 Hour") { model.muteForOneHour() }
                        }
                    }
                    Text("While muted, notifications are dropped, not saved for later.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Section("Permission") {
                    HStack {
                        switch status {
                        case .authorized, .provisional, .ephemeral:
                            Label("macOS allows Agent Island to notify you", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(SessionStatus.done.color)
                        case .denied:
                            Label("Notifications are turned off for Agent Island in System Settings", systemImage: "xmark.circle.fill")
                                .foregroundStyle(SessionStatus.errored.color)
                            Spacer()
                            Button("Open System Settings") { openNotificationSettings() }
                        default:
                            Label("Not set up yet", systemImage: "questionmark.circle")
                            Spacer()
                            Button("Allow Notifications") {
                                actions.requestNotifications { _ in refreshStatus() }
                            }
                        }
                    }
                }
            }
            .formStyle(.grouped)
        }
        .onAppear(perform: refreshStatus)
    }

    private func refreshStatus() {
        actions.notificationStatus { status = $0 }
    }

    private func openNotificationSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }
}

// MARK: - Folders

struct FoldersSettingsView: View {
    let model: AppModel

    var body: some View {
        Form {
            if model.folderAccess.isSandboxed {
                Section("Access") {
                    if model.folderAccess.needsHomeAccess {
                        HStack {
                            Label("Agent Island can’t read your home folder yet", systemImage: "lock")
                            Spacer()
                            Button("Allow Access…") { model.askForHomeFolderAccess() }
                        }
                        Text("The App Store version reads only folders you allow. Allow your home folder so it can find the .claude, .codex and .gemini folders.")
                            .font(.caption).foregroundStyle(.secondary)
                    } else {
                        Label("Agent Island can read your home folder", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(SessionStatus.done.color)
                    }
                }
            }
            Section {
                Text("Agent Island reads session logs from these folders. It only reads; nothing is changed or uploaded.")
                    .foregroundStyle(.secondary)
                ForEach(model.roots) { root in
                    HStack(spacing: 10) {
                        Toggle("", isOn: Binding(
                            get: { root.isEnabled },
                            set: { model.setRoot(root, enabled: $0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        if let agent = root.agent {
                            AgentGlyph(agent: agent, size: 20)
                        } else {
                            Image(systemName: "folder").frame(width: 20)
                        }
                        VStack(alignment: .leading, spacing: 1) {
                            Text(Format.abbreviatedPath(root.expandedPath)).font(.system(.body, design: .monospaced)).lineLimit(1).truncationMode(.middle)
                            Text(caption(for: root)).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !root.isBuiltIn {
                            Button(role: .destructive) { model.removeRoot(root) } label: { Image(systemName: "minus.circle") }
                                .buttonStyle(.borderless)
                                .help("Stop watching this folder")
                        }
                    }
                }
            }
            Section {
                HStack {
                    Button("Add Folder…") { addFolder() }
                    Spacer()
                    Text("Use this for agents that keep logs somewhere else (for example a custom CLAUDE_CONFIG_DIR).")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .formStyle(.grouped)
    }

    private func caption(for root: WatchedRoot) -> String {
        let agent = root.agent?.displayName ?? "Detected from file names"
        guard model.folderAccess.allows(root.expandedPath) else { return "\(agent) · needs access" }
        guard root.exists else { return "\(agent) · not on this Mac" }
        let count = model.sessionCount(in: root)
        return "\(agent) · \(Format.grouped(count)) session\(count == 1 ? "" : "s")"
    }

    private func addFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.showsHiddenFiles = true
        panel.prompt = "Watch Folder"
        if panel.runModal() == .OK, let url = panel.url {
            model.addRoot(url: url)
        }
    }
}

// MARK: - Permissions

struct PermissionsSettingsView: View {
    let model: AppModel
    let actions: SettingsActions
    @State private var notifications: UNAuthorizationStatus = .notDetermined

    var body: some View {
        // Re-checked every two seconds so the list updates after a change in System Settings.
        TimelineView(.periodic(from: .now, by: 2)) { _ in
            let accessibility = JumpService.isAccessibilityTrusted
            Form {
                Section {
                    Text("Agent Island works without any of these. Each one makes a single feature better.")
                        .foregroundStyle(.secondary)
                }
                Section("Accessibility") {
                    permissionRow(
                        granted: accessibility,
                        title: "Jump to the exact window",
                        detail: "Lets a click on a session bring forward the window that runs it. Agent Island only raises windows; it never clicks or types for you.",
                        button: "Open Accessibility Settings",
                        action: { JumpService.openAccessibilitySettings() }
                    )
                }
                if model.folderAccess.isSandboxed {
                    Section("Folders") {
                        permissionRow(
                            granted: !model.folderAccess.needsHomeAccess,
                            title: "Read your agents’ logs",
                            detail: "The App Store version reads only folders you allow. Allow your home folder so it finds the .claude, .codex and .gemini folders. It only reads.",
                            button: "Allow Access…",
                            action: { model.askForHomeFolderAccess() }
                        )
                    }
                } else {
                    Section("Automation") {
                        VStack(alignment: .leading, spacing: 4) {
                            Text("Terminal and iTerm tabs").font(.headline)
                            Text("The first time you jump to a session in Terminal or iTerm, macOS asks whether Agent Island may control that app. Allow it to switch to the exact tab.")
                                .font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
                Section("Notifications") {
                    permissionRow(
                        granted: notifications == .authorized || notifications == .provisional,
                        title: "Finished and waiting alerts",
                        detail: "The two notifications described in the Notifications tab.",
                        button: notifications == .denied ? "Open System Settings" : "Allow Notifications",
                        action: {
                            if notifications == .denied {
                                if let url = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension") { NSWorkspace.shared.open(url) }
                            } else {
                                actions.requestNotifications { _ in refresh() }
                            }
                        }
                    )
                }
                Section(model.folderAccess.isSandboxed ? "Summaries" : "Documents folder") {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Session summaries").font(.headline)
                        Text(model.folderAccess.isSandboxed
                             ? "Summaries are saved in Agent Island’s own folder. Settings › General shows it, and you can choose another folder there."
                             : "Summaries are saved in Documents › AgentIsland › Summaries. macOS asks once before the first one is saved.")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            .formStyle(.grouped)
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in refresh() }
    }

    private func refresh() {
        actions.notificationStatus { notifications = $0 }
    }

    private func permissionRow(granted: Bool, title: String, detail: String, button: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: granted ? "checkmark.circle.fill" : "circle.dashed")
                .font(.title3)
                .foregroundStyle(granted ? SessionStatus.done.color : .secondary)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
            Spacer()
            if !granted {
                Button(button, action: action)
            }
        }
    }
}

// MARK: - About

struct AboutView: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = info?["CFBundleVersion"] as? String ?? "1"
        return "Version \(short) (\(build))"
    }

    var body: some View {
        VStack(spacing: 14) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 96, height: 96)
            Text("Agent Island Pro").font(.title.weight(.semibold))
            Text(version).foregroundStyle(.secondary)
            Text("Keeps an eye on your AI coding agents from the top of your screen.")
                .multilineTextAlignment(.center)
            VStack(spacing: 4) {
                Label("Everything stays on this Mac. Agent Island makes no network connections.", systemImage: "lock.fill")
                Label("Costs are estimates from the pricing table in Settings.", systemImage: "dollarsign.circle")
            }
            .font(.callout)
            .foregroundStyle(.secondary)
            Spacer().frame(height: 6)
            Text("Made by Shovel Town Tech in Easton, Massachusetts.")
                .font(.callout)
            Text("Not affiliated with Anthropic, OpenAI or Google. Claude Code, Codex and Gemini are trademarks of their owners.")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 460)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
