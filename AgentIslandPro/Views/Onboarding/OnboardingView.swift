import AgentIslandKit
import SwiftUI

/// Three short steps on first launch (well under a minute).
struct OnboardingView: View {
    let model: AppModel
    var requestNotifications: (@escaping @MainActor (Bool) -> Void) -> Void
    var onFinish: () -> Void
    var onRunDemo: () -> Void = {}

    @State private var step = 0
    @State private var notificationsAllowed: Bool?
    /// Off by default in the App Store version: Apple asks that login items be the person's own choice.
    @State private var openAtLogin = !FolderAccess.isSandboxed

    var body: some View {
        VStack(spacing: 0) {
            Group {
                switch step {
                case 0: welcome
                case 1: notifications
                default: ready
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 40)
            .padding(.top, 34)

            HStack {
                HStack(spacing: 6) {
                    ForEach(0..<3) { index in
                        Capsule()
                            .fill(index == step ? Color.accentColor : Color.secondary.opacity(0.3))
                            .frame(width: index == step ? 18 : 7, height: 7)
                    }
                }
                .animation(.spring(response: 0.3), value: step)
                Spacer()
                if step > 0 {
                    Button("Back") { withAnimation { step -= 1 } }
                }
                Button(step == 2 ? "Start Using Agent Island" : "Continue") {
                    if step == 2 {
                        if openAtLogin { LaunchAtLogin.set(true) }
                        onFinish()
                    } else {
                        withAnimation { step += 1 }
                    }
                }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .accessibilityIdentifier("onboarding-continue")
            }
            .padding(20)
        }
        .frame(width: 600, height: 480)
    }

    // MARK: Steps

    private var welcome: some View {
        let needsAccess = model.folderAccess.needsHomeAccess
        let agents = foundAgents
        return VStack(spacing: needsAccess ? 14 : 18) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: needsAccess ? 64 : 84, height: needsAccess ? 64 : 84)
            Text("Welcome to Agent Island")
                .font(.largeTitle.weight(.semibold))
            Text("See every AI coding agent on your Mac at a glance: who is working, who needs you, and what it costs. Everything stays on this Mac.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 460)
            VStack(alignment: .leading, spacing: 8) {
                ForEach(agents, id: \.agent) { found in
                    HStack(spacing: 10) {
                        AgentGlyph(agent: found.agent, size: 24)
                        Text(found.agent.displayName).font(.headline)
                        Spacer()
                        if needsAccess {
                            Text("Needs access").font(.callout).foregroundStyle(.secondary)
                        } else if found.exists {
                            Label(found.count == 0 && !model.progress.isComplete ? "Reading…" : "\(Format.grouped(found.count)) sessions", systemImage: "checkmark.circle.fill")
                                .foregroundStyle(SessionStatus.done.color)
                                .font(.callout)
                        } else {
                            Text("Not found").font(.callout).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            .frame(width: 380)
            .cardStyle()
            if needsAccess {
                HStack(spacing: 12) {
                    Text("macOS asks you once before an App Store app reads your folders.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button("Allow Access…") { model.askForHomeFolderAccess() }
                        .accessibilityIdentifier("onboarding-allow-access")
                }
                .frame(width: 420)
            } else if !agents.contains(where: { $0.exists }) {
                Button("No agents on this Mac yet? Try a Demo Session", action: onRunDemo)
                    .buttonStyle(.link)
            }
        }
    }

    private var notifications: some View {
        VStack(spacing: 18) {
            Image(systemName: "bell.badge")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(Color.accentColor)
            Text("Only the alerts that matter")
                .font(.largeTitle.weight(.semibold))
            VStack(alignment: .leading, spacing: 12) {
                bullet("checkmark.circle.fill", SessionStatus.done.color, "A session finished", "With how long it took and what it cost.")
                bullet("hand.raised.fill", SessionStatus.waiting.color, "A session has waited for you for 3 minutes", "So an agent never sits idle on a question.")
                bullet("bell.slash.fill", .secondary, "Nothing else, ever", "Mute everything for an hour from the island or menu bar.")
            }
            .frame(width: 420)
            HStack {
                if let notificationsAllowed {
                    Label(notificationsAllowed ? "Notifications allowed" : "You can turn them on later in Settings", systemImage: notificationsAllowed ? "checkmark.circle.fill" : "info.circle")
                        .foregroundStyle(notificationsAllowed ? SessionStatus.done.color : .secondary)
                } else {
                    Button("Allow Notifications") {
                        requestNotifications { notificationsAllowed = $0 }
                    }
                    .controlSize(.large)
                }
            }
        }
    }

    private var ready: some View {
        VStack(spacing: 18) {
            Image(systemName: "capsule.tophalf.filled")
                .font(.system(size: 48, weight: .light))
                .foregroundStyle(Color.accentColor)
            Text("Look up")
                .font(.largeTitle.weight(.semibold))
            Text("The island lives at the top of your screen, next to the notch. Hover over it to see every session; click one to jump to its window.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .frame(maxWidth: 460)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("⌘⇧A").font(.system(.body, design: .monospaced).weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(RoundedRectangle(cornerRadius: 6).fill(Color.secondary.opacity(0.15)))
                    Text("shows or hides the island")
                }
                Toggle("Open Agent Island Pro at login", isOn: $openAtLogin)
                Text("Optional: to jump to the exact window, allow Accessibility in Settings › Permissions. You can do this later.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(width: 420, alignment: .leading)
        }
    }

    private func bullet(_ symbol: String, _ tint: Color, _ title: String, _ detail: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol).foregroundStyle(tint).font(.title3).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline)
                Text(detail).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private var foundAgents: [(agent: AgentKind, exists: Bool, count: Int)] {
        AgentKind.allCases.map { agent in
            let roots = model.roots.filter { $0.agent == agent }
            let exists = roots.contains { $0.exists }
            let count = model.visibleSessions.filter { $0.agent == agent }.count
            return (agent, exists, count)
        }
    }
}

/// Shown once, the first time a jump needs Accessibility permission.
struct AccessibilityGuideView: View {
    var onClose: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { _ in
            let trusted = JumpService.isAccessibilityTrusted
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 12) {
                    Image(systemName: "macwindow.on.rectangle")
                        .font(.system(size: 34, weight: .light))
                        .foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Jump straight to the right window").font(.title2.weight(.semibold))
                        Text("Agent Island opened the app that runs this session. To bring the exact window forward, macOS needs your OK once.")
                            .foregroundStyle(.secondary)
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    step(1, "Click Open Accessibility Settings below.")
                    step(2, "Turn on Agent Island Pro in the list (you may need to unlock with your password).")
                    step(3, "Come back and click any session. That's it.")
                }
                .cardStyle()
                Text("Agent Island uses this only to raise windows. It never clicks, types or moves the pointer for you. Nothing breaks if you skip this.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack {
                    if trusted {
                        Label("Accessibility is on", systemImage: "checkmark.circle.fill")
                            .foregroundStyle(SessionStatus.done.color)
                    }
                    Spacer()
                    Button(trusted ? "Done" : "Not Now", action: onClose)
                    if !trusted {
                        Button("Open Accessibility Settings") { JumpService.openAccessibilitySettings() }
                            .buttonStyle(.borderedProminent)
                    }
                }
            }
            .padding(24)
            .frame(width: 520)
        }
    }

    private func step(_ number: Int, _ text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text("\(number)")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.accentColor.opacity(0.18)))
            Text(text)
        }
    }
}
