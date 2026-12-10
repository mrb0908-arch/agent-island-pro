import AgentIslandKit
import AppKit
import Foundation
import Observation

/// Where the app keeps its files.
struct AppPaths {
    var supportFolder: URL
    var indexURL: URL { supportFolder.appendingPathComponent("index.plist") }
    var pricingURL: URL { supportFolder.appendingPathComponent("pricing.json") }

    static var standard: AppPaths {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Library/Application Support")
        return AppPaths(supportFolder: base.appendingPathComponent("Agent Island Pro", isDirectory: true))
    }
}

/// One bar segment in the daily cost chart.
struct DailyCost: Identifiable, Hashable {
    var day: Date
    var agent: AgentKind
    var cost: Double
    var id: String { "\(day.timeIntervalSince1970)-\(agent.rawValue)" }
}

/// Everything the UI shows, fed by the session monitor.
@MainActor
@Observable
final class AppModel {
    struct Configuration {
        var paths: AppPaths
        /// Overrides the watched folders from settings (test mode).
        var roots: [WatchedRoot]?
        var statusPolicy = StatusPolicy()
        var processProvider: (() -> [AgentProcess]?)?
        /// Adjusts notification rules (test mode shortens the waiting threshold).
        var adjustRules: ((NotificationRules) -> NotificationRules)?
        var summaryFolder: URL?
        var tickInterval: TimeInterval = 1
        /// The demo session: a click on it explains instead of jumping.
        var isDemo = false
    }

    let settings: AppSettings
    let configuration: Configuration
    /// Which folders the App Store (sandboxed) version may read.
    let folderAccess: FolderAccess
    private(set) var sessions: [SessionSnapshot] = []
    private(set) var progress = IndexingProgress()
    private(set) var processes: [AgentProcess] = []
    private(set) var pricing: PricingTable
    private(set) var pricingProblem: String?
    private(set) var deliveredNotifications: [NotificationIntent] = []
    private(set) var lastProblem: String?
    var selectedSessionID: String?

    /// Asked to show the one-time Accessibility instructions.
    var onAccessibilityGuideNeeded: (() -> Void)?

    @ObservationIgnored private let monitor: SessionMonitor
    @ObservationIgnored private let notifier: NotificationSink
    @ObservationIgnored private let jumpService = JumpService()
    @ObservationIgnored private var hostCache: [Int32: String] = [:]
    @ObservationIgnored private var started = false

    init(settings: AppSettings, configuration: Configuration, notifier: NotificationSink, folderAccess: FolderAccess? = nil) {
        self.settings = settings
        self.configuration = configuration
        self.notifier = notifier
        self.folderAccess = folderAccess ?? .unrestricted()

        var table: PricingTable
        do {
            table = try PricingStore.loadOrCreate(at: configuration.paths.pricingURL)
        } catch {
            table = (try? PricingStore.bundledDefaults()) ?? PricingTable(updated: "", models: [])
            pricingProblem = error.localizedDescription
        }
        pricing = table

        let rules = configuration.adjustRules?(settings.notificationRules) ?? settings.notificationRules
        monitor = SessionMonitor(
            configuration: SessionMonitor.Configuration(
                roots: configuration.roots ?? settings.roots,
                indexURL: configuration.paths.indexURL,
                statusPolicy: configuration.statusPolicy,
                tickInterval: configuration.tickInterval
            ),
            pricing: table,
            rules: rules,
            processProvider: configuration.processProvider
        )
    }

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        started = true
        monitor.onUpdate = { [weak self] update in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.apply(update) }
            }
        }
        monitor.start()
    }

    func stop() {
        guard started else { return }
        monitor.stop()
    }

    private func apply(_ update: MonitorUpdate) {
        progress = update.progress
        if update.includesSessions {
            sessions = update.sessions.sorted(by: Self.recentFirst)
            processes = update.processes
            rememberHosts()
        }
        for intent in update.notifications {
            notifier.deliver(intent)
            deliveredNotifications.append(intent)
        }
        if deliveredNotifications.count > 50 { deliveredNotifications.removeFirst(deliveredNotifications.count - 50) }
        if settings.writeSummaries {
            for session in update.finished { writeSummaryQuietly(for: session) }
        }
    }

    // MARK: - Derived lists

    static func recentFirst(_ lhs: SessionSnapshot, _ rhs: SessionSnapshot) -> Bool {
        (lhs.lastActivityAt ?? .distantPast) > (rhs.lastActivityAt ?? .distantPast)
    }

    /// Islands order: waiting first, then working, then recently finished.
    static func islandOrder(_ lhs: SessionSnapshot, _ rhs: SessionSnapshot) -> Bool {
        if lhs.status.sortRank != rhs.status.sortRank { return lhs.status.sortRank < rhs.status.sortRank }
        return recentFirst(lhs, rhs)
    }

    /// Sessions shown as rows (sub-agents are folded into their parent).
    var visibleSessions: [SessionSnapshot] {
        sessions.filter { !$0.countedInParent }
    }

    var activeSessions: [SessionSnapshot] {
        visibleSessions.filter { $0.status.isActive }.sorted(by: Self.islandOrder)
    }

    func islandSessions(now: Date) -> [SessionSnapshot] {
        let window = TimeInterval(settings.recentSessionMinutes * 60)
        return visibleSessions.filter { session in
            if session.status.isActive { return true }
            guard let end = session.finishedAt ?? session.lastActivityAt else { return false }
            return now.timeIntervalSince(end) < window
        }
        .sorted(by: Self.islandOrder)
    }

    var workingCount: Int { visibleSessions.filter { $0.status == .working }.count }
    var waitingCount: Int { visibleSessions.filter { $0.status == .waiting }.count }
    var activeCount: Int { workingCount + waitingCount }

    func cost(on day: Date) -> Double {
        let key = LogTime.dayKey(day)
        return visibleSessions.reduce(0) { $0 + ($1.costByDay[key] ?? 0) }
    }

    /// Cost per day and agent for the last `days` days (including today).
    func dailyCosts(days: Int, now: Date = Date()) -> [DailyCost] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        guard let first = calendar.date(byAdding: .day, value: -(days - 1), to: today) else { return [] }
        var totals: [String: [AgentKind: Double]] = [:]
        let firstKey = LogTime.dayKey(first)
        for session in visibleSessions {
            for (day, cost) in session.costByDay where day >= firstKey && cost > 0 {
                totals[day, default: [:]][session.agent, default: 0] += cost
            }
        }
        var result: [DailyCost] = []
        for offset in 0..<days {
            guard let date = calendar.date(byAdding: .day, value: offset, to: first) else { continue }
            let key = LogTime.dayKey(date)
            for agent in AgentKind.allCases {
                let cost = totals[key]?[agent] ?? 0
                if cost > 0 { result.append(DailyCost(day: date, agent: agent, cost: cost)) }
            }
        }
        return result
    }

    /// Cost per model over the last `days` days.
    func modelCosts(days: Int, now: Date = Date()) -> [(model: String, cost: Double)] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: now)
        let firstKey = LogTime.dayKey(calendar.date(byAdding: .day, value: -(days - 1), to: today) ?? today)
        var totals: [String: Double] = [:]
        for session in visibleSessions {
            let inRange = session.costByDay.filter { $0.key >= firstKey }.values.reduce(0, +)
            guard inRange > 0, session.cost > 0 else { continue }
            // Split the in-range cost across the session's models by their share.
            for (model, cost) in session.costByModel {
                totals[model, default: 0] += inRange * cost / session.cost
            }
        }
        return totals.map { ($0.key, $0.value) }.sorted { $0.cost > $1.cost }
    }

    func session(id: String?) -> SessionSnapshot? {
        guard let id else { return nil }
        return sessions.first { $0.id == id }
    }

    func subagents(of session: SessionSnapshot) -> [SessionSnapshot] {
        sessions.filter { $0.isSubagent && $0.parentSessionId == session.sessionId && $0.agent == session.agent }
            .sorted(by: Self.recentFirst)
    }

    func process(for session: SessionSnapshot) -> AgentProcess? {
        guard let pid = session.processID else { return nil }
        return processes.first { $0.pid == pid }
    }

    // MARK: - Notifications

    func isMuted(at now: Date = Date()) -> Bool {
        settings.notificationRules.isMuted(at: now)
    }

    func muteForOneHour() {
        var rules = settings.notificationRules
        rules.muteForOneHour(from: Date())
        settings.mutedUntil = rules.mutedUntil
        rulesDidChange()
    }

    func unmute() {
        settings.mutedUntil = nil
        rulesDidChange()
    }

    func rulesDidChange() {
        let rules = configuration.adjustRules?(settings.notificationRules) ?? settings.notificationRules
        monitor.updateRules(rules)
    }

    // MARK: - Pricing

    func updatePricing(_ table: PricingTable) {
        pricing = table
        do {
            try PricingStore.save(table, to: configuration.paths.pricingURL)
            pricingProblem = nil
        } catch {
            pricingProblem = "Could not save pricing.json: \(error.localizedDescription)"
        }
        monitor.updatePricing(table)
    }

    func resetPricingToDefaults() {
        guard let defaults = try? PricingStore.bundledDefaults() else { return }
        updatePricing(defaults)
    }

    /// Re-reads pricing.json (after editing it in a text editor).
    func reloadPricingFromDisk() {
        do {
            let table = try PricingStore.decode(Data(contentsOf: configuration.paths.pricingURL))
            pricing = table
            pricingProblem = nil
            monitor.updatePricing(table)
        } catch {
            pricingProblem = error.localizedDescription
        }
    }

    var pricingFileURL: URL { configuration.paths.pricingURL }

    // MARK: - Folders

    var roots: [WatchedRoot] { configuration.roots ?? settings.roots }

    func setRoot(_ root: WatchedRoot, enabled: Bool) {
        guard configuration.roots == nil, let index = settings.roots.firstIndex(where: { $0.path == root.path }) else { return }
        settings.roots[index].isEnabled = enabled
        monitor.updateRoots(settings.roots)
    }

    func addRoot(path: String) {
        guard configuration.roots == nil, !settings.roots.contains(where: { $0.path == path }) else { return }
        settings.roots.append(WatchedRoot(path: path, agent: nil))
        monitor.updateRoots(settings.roots)
    }

    /// Adds a folder picked in an open panel, keeping access to it in the App Store version.
    func addRoot(url: URL) {
        folderAccess.remember(url)
        addRoot(path: url.standardizedFileURL.path)
    }

    /// App Store version: asks to read the home folder, then reads the agents' logs right away.
    @discardableResult
    func askForHomeFolderAccess() -> Bool {
        guard folderAccess.askForHomeFolder() else { return false }
        monitor.updateRoots(roots)
        return true
    }

    func removeRoot(_ root: WatchedRoot) {
        guard configuration.roots == nil, !root.isBuiltIn else { return }
        settings.roots.removeAll { $0.path == root.path }
        monitor.updateRoots(settings.roots)
    }

    func sessionCount(in root: WatchedRoot) -> Int {
        let prefix = (root.expandedPath as NSString).resolvingSymlinksInPath + "/"
        return visibleSessions.filter { ($0.sourcePath as NSString).resolvingSymlinksInPath.hasPrefix(prefix) }.count
    }

    // MARK: - Summaries

    var summaryFolder: URL { configuration.summaryFolder ?? settings.summaryFolder }

    @discardableResult
    func writeSummary(for session: SessionSnapshot) throws -> URL {
        let url = try SummaryWriter(directory: summaryFolder).write(session)
        monitor.setSummaryPath(url.path, for: session.id)
        return url
    }

    private func writeSummaryQuietly(for session: SessionSnapshot) {
        do {
            try writeSummary(for: session)
        } catch {
            lastProblem = "Could not write the summary for \(session.projectName): \(error.localizedDescription)"
        }
    }

    // MARK: - Jumping to a session

    @discardableResult
    func jump(to session: SessionSnapshot) -> JumpService.Outcome {
        if configuration.isDemo {
            return JumpService.Outcome(result: .demo, neededAccessibility: false)
        }
        let outcome = jumpService.jump(
            to: session,
            process: process(for: session),
            rememberedHost: settings.rememberedHostApps[session.id]
        )
        if outcome.neededAccessibility, !settings.accessibilityGuideShown {
            settings.accessibilityGuideShown = true
            onAccessibilityGuideNeeded?()
        }
        return outcome
    }

    private func rememberHosts() {
        for session in visibleSessions where session.liveness == .alive {
            guard let pid = session.processID else { continue }
            if hostCache[pid] == nil {
                hostCache[pid] = JumpService.hostApplication(forProcess: pid)?.bundleIdentifier ?? ""
            }
            if let bundleID = hostCache[pid], !bundleID.isEmpty {
                settings.rememberHost(bundleID, for: session.id)
            }
        }
        if hostCache.count > 200 { hostCache.removeAll() }
    }

    // MARK: - Test support

    /// Forces a status refresh right away.
    func refreshNow() {
        monitor.tickNow()
    }

    /// Replaces sessions directly (screenshots use demo data instead of logs).
    func loadDemoSessions(_ demo: [SessionSnapshot]) {
        sessions = demo.sorted(by: Self.recentFirst)
        progress = IndexingProgress(filesDone: demo.count, filesTotal: demo.count, isComplete: true)
    }
}
