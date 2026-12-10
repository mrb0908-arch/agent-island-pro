import AgentIslandKit
import Foundation
import Observation

/// User preferences, saved in UserDefaults.
@MainActor
@Observable
final class AppSettings {
    private let defaults: UserDefaults

    private enum Key {
        static let showIsland = "showIsland"
        static let expandOnHover = "expandIslandOnHover"
        static let hotKeyEnabled = "hotKeyEnabled"
        static let notifyOnFinish = "notifyOnFinish"
        static let notifyOnWaiting = "notifyOnWaiting"
        static let waitingMinutes = "waitingThresholdMinutes"
        static let mutedUntil = "mutedUntil"
        static let roots = "watchedRoots"
        static let onboardingDone = "hasCompletedOnboarding"
        static let recentMinutes = "recentSessionMinutes"
        static let writeSummaries = "writeSummaries"
        static let summaryFolder = "summaryFolderPath"
        static let accessibilityGuideShown = "accessibilityGuideShown"
        static let hosts = "rememberedHostApps"
    }

    var showIsland: Bool { didSet { defaults.set(showIsland, forKey: Key.showIsland) } }
    var expandIslandOnHover: Bool { didSet { defaults.set(expandIslandOnHover, forKey: Key.expandOnHover) } }
    var hotKeyEnabled: Bool { didSet { defaults.set(hotKeyEnabled, forKey: Key.hotKeyEnabled) } }
    var notifyOnFinish: Bool { didSet { defaults.set(notifyOnFinish, forKey: Key.notifyOnFinish) } }
    var notifyOnWaiting: Bool { didSet { defaults.set(notifyOnWaiting, forKey: Key.notifyOnWaiting) } }
    /// Minutes a session must wait for input before a reminder (the brief asks for 3).
    var waitingThresholdMinutes: Int { didSet { defaults.set(waitingThresholdMinutes, forKey: Key.waitingMinutes) } }
    var mutedUntil: Date? { didSet { defaults.set(mutedUntil, forKey: Key.mutedUntil) } }
    var roots: [WatchedRoot] { didSet { saveRoots() } }
    var hasCompletedOnboarding: Bool { didSet { defaults.set(hasCompletedOnboarding, forKey: Key.onboardingDone) } }
    /// How long a finished session stays in the island.
    var recentSessionMinutes: Int { didSet { defaults.set(recentSessionMinutes, forKey: Key.recentMinutes) } }
    var writeSummaries: Bool { didSet { defaults.set(writeSummaries, forKey: Key.writeSummaries) } }
    var summaryFolderPath: String { didSet { defaults.set(summaryFolderPath, forKey: Key.summaryFolder) } }
    var accessibilityGuideShown: Bool { didSet { defaults.set(accessibilityGuideShown, forKey: Key.accessibilityGuideShown) } }
    /// Which app (bundle id) hosted each session the last time it ran, for jumping back later.
    var rememberedHostApps: [String: String] { didSet { defaults.set(rememberedHostApps, forKey: Key.hosts) } }

    init(defaults: UserDefaults = .standard, home: String = NSHomeDirectory()) {
        self.defaults = defaults
        func bool(_ key: String, _ fallback: Bool) -> Bool {
            defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
        }
        showIsland = bool(Key.showIsland, true)
        expandIslandOnHover = bool(Key.expandOnHover, true)
        hotKeyEnabled = bool(Key.hotKeyEnabled, true)
        notifyOnFinish = bool(Key.notifyOnFinish, true)
        notifyOnWaiting = bool(Key.notifyOnWaiting, true)
        let minutes = defaults.integer(forKey: Key.waitingMinutes)
        waitingThresholdMinutes = minutes > 0 ? minutes : 3
        mutedUntil = defaults.object(forKey: Key.mutedUntil) as? Date
        hasCompletedOnboarding = defaults.bool(forKey: Key.onboardingDone)
        let recent = defaults.integer(forKey: Key.recentMinutes)
        recentSessionMinutes = recent > 0 ? recent : 30
        writeSummaries = bool(Key.writeSummaries, true)
        summaryFolderPath = defaults.string(forKey: Key.summaryFolder) ?? SummaryWriter.defaultDirectory.path
        accessibilityGuideShown = defaults.bool(forKey: Key.accessibilityGuideShown)
        rememberedHostApps = defaults.dictionary(forKey: Key.hosts) as? [String: String] ?? [:]
        roots = Self.loadRoots(from: defaults, home: home)
    }

    private static func loadRoots(from defaults: UserDefaults, home: String) -> [WatchedRoot] {
        let builtIn = WatchedRoot.defaults(home: home)
        guard let data = defaults.data(forKey: Key.roots),
              let saved = try? JSONDecoder().decode([WatchedRoot].self, from: data)
        else { return builtIn }
        // Keep the user's on/off choices for built-in folders and their custom folders;
        // pick up built-in folders added in newer versions.
        var result = builtIn.map { root -> WatchedRoot in
            var root = root
            if let match = saved.first(where: { $0.path == root.path }) { root.isEnabled = match.isEnabled }
            return root
        }
        result += saved.filter { !$0.isBuiltIn && !builtIn.map(\.path).contains($0.path) }
        return result
    }

    private func saveRoots() {
        if let data = try? JSONEncoder().encode(roots) { defaults.set(data, forKey: Key.roots) }
    }

    var notificationRules: NotificationRules {
        NotificationRules(
            notifyOnFinish: notifyOnFinish,
            notifyOnWaiting: notifyOnWaiting,
            waitingThreshold: TimeInterval(waitingThresholdMinutes * 60),
            mutedUntil: mutedUntil
        )
    }

    var summaryFolder: URL { URL(fileURLWithPath: (summaryFolderPath as NSString).expandingTildeInPath, isDirectory: true) }

    func rememberHost(_ bundleID: String, for sessionID: String) {
        guard rememberedHostApps[sessionID] != bundleID else { return }
        var hosts = rememberedHostApps
        hosts[sessionID] = bundleID
        if hosts.count > 400 {
            // Drop arbitrary old entries; this is only a convenience cache.
            for key in hosts.keys.prefix(hosts.count - 400) { hosts[key] = nil }
        }
        rememberedHostApps = hosts
    }
}
