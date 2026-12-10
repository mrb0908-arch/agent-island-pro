import CryptoKit
import Foundation

/// Progress of the first scan of the log folders.
public struct IndexingProgress: Hashable, Sendable {
    public var filesDone: Int
    public var filesTotal: Int
    public var isComplete: Bool

    public init(filesDone: Int = 0, filesTotal: Int = 0, isComplete: Bool = false) {
        self.filesDone = filesDone
        self.filesTotal = filesTotal
        self.isComplete = isComplete
    }

    public var fraction: Double {
        filesTotal == 0 ? (isComplete ? 1 : 0) : Double(filesDone) / Double(filesTotal)
    }
}

/// What the monitor tells the app after something changed.
public struct MonitorUpdate: Sendable {
    public var sessions: [SessionSnapshot]
    /// Notifications to show now.
    public var notifications: [NotificationIntent]
    /// Sessions that finished while the app was watching (for summaries).
    public var finished: [SessionSnapshot]
    public var progress: IndexingProgress
    public var processes: [AgentProcess]
    /// False for progress-only updates during the first scan; `sessions` is then empty and should be ignored.
    public var includesSessions: Bool = true
}

/// Watches agent log folders and running agents, and turns them into session snapshots.
///
/// All state lives on one private serial queue. Logs are read incrementally;
/// read offsets and parsed state are saved to an index file so a log is never
/// read from the beginning twice.
public final class SessionMonitor: @unchecked Sendable {
    public struct Configuration: Sendable {
        public var roots: [WatchedRoot]
        public var indexURL: URL?
        public var statusPolicy: StatusPolicy
        public var tickInterval: TimeInterval
        public var processScanInterval: TimeInterval
        public var processScanningEnabled: Bool
        public var emitInterval: TimeInterval
        public var persistInterval: TimeInterval

        public init(
            roots: [WatchedRoot],
            indexURL: URL?,
            statusPolicy: StatusPolicy = StatusPolicy(),
            tickInterval: TimeInterval = 1,
            processScanInterval: TimeInterval = 3,
            processScanningEnabled: Bool = true,
            emitInterval: TimeInterval = 0.4,
            persistInterval: TimeInterval = 20
        ) {
            self.roots = roots
            self.indexURL = indexURL
            self.statusPolicy = statusPolicy
            self.tickInterval = tickInterval
            self.processScanInterval = processScanInterval
            self.processScanningEnabled = processScanningEnabled
            self.emitInterval = emitInterval
            self.persistInterval = persistInterval
        }
    }

    /// Called on the monitor's queue.
    public var onUpdate: ((MonitorUpdate) -> Void)?

    private let queue = DispatchQueue(label: "com.shoveltowntech.AgentIslandPro.monitor", qos: .utility)
    private var configuration: Configuration
    private var pricing: PricingTable
    private var rules: NotificationRules
    private let processProvider: () -> [AgentProcess]?
    private let clock: () -> Date

    private var records: [String: SessionRecord] = [:]
    private var cursors: [String: FileCursor] = [:]
    private var knownSources: [String: LogSource] = [:]
    private var childrenByParent: [String: Set<String>] = [:]
    private var canonicalRoots: [(path: String, root: WatchedRoot)] = []

    private var watcher: FileWatcher?
    private var timer: DispatchSourceTimer?
    private var processes: [AgentProcess] = []
    private var processScanSucceeded = false
    private var lastProcessScan = Date.distantPast
    private var lastHotCheck = Date.distantPast
    private var lastRootCheck = Date.distantPast
    private var liveness: [String: (state: Liveness, pid: Int32?)] = [:]
    private var everAlive: Set<String> = []

    private var derived: [String: DerivedStatus] = [:]
    private var costCache: [String: CostBreakdown] = [:]
    private var snapshots: [String: SessionSnapshot] = [:]
    private var dirty: Set<String> = []

    private var notificationEngine = NotificationEngine()
    private var progress = IndexingProgress()
    private var lastEmit = Date.distantPast
    private var pendingEmit = false
    private var pendingNotifications: [NotificationIntent] = []
    private var pendingFinished: [SessionSnapshot] = []
    private var needsPersist = false
    private var lastPersist = Date.distantPast
    private var isStarted = false
    private var projectHashes: [String: String] = [:]
    private var hashedPaths: Set<String> = []

    public init(
        configuration: Configuration,
        pricing: PricingTable,
        rules: NotificationRules,
        processProvider: (() -> [AgentProcess]?)? = nil,
        clock: (() -> Date)? = nil
    ) {
        self.configuration = configuration
        self.pricing = pricing
        self.rules = rules
        self.processProvider = processProvider ?? { ProcessScanner.scan() }
        self.clock = clock ?? { Date() }
    }

    // MARK: - Public API

    /// Loads the saved index, scans every log folder, then starts watching.
    public func start() {
        queue.async { self.startOnQueue() }
    }

    public func stop() {
        queue.sync {
            timer?.cancel()
            timer = nil
            watcher?.stop()
            watcher = nil
            persist(force: true)
        }
    }

    /// Blocks until all work queued so far has run (useful in tests and on quit).
    public func sync() {
        queue.sync {}
    }

    /// Saves the index now.
    public func flush() {
        queue.sync { persist(force: true) }
    }

    /// Runs one timer tick immediately (tests).
    public func tickNow() {
        queue.sync { tick() }
    }

    public func updatePricing(_ table: PricingTable) {
        queue.async {
            self.pricing = table
            self.costCache.removeAll()
            self.dirty.formUnion(self.records.keys)
            self.refreshStatuses(now: self.clock())
            self.emit()
        }
    }

    public func updateRules(_ newRules: NotificationRules) {
        queue.async { self.rules = newRules }
    }

    /// Replaces the watched folders. Sessions from folders that are no longer
    /// watched are dropped; new folders are scanned.
    public func updateRoots(_ roots: [WatchedRoot]) {
        queue.async {
            self.configuration.roots = roots
            self.rebuildCanonicalRoots()
            let enabled = self.canonicalRoots.filter { $0.root.isEnabled }.map { $0.path + "/" }
            for (path, _) in self.cursors where !enabled.contains(where: { path.hasPrefix($0) }) {
                self.cursors[path] = nil
                self.knownSources[path] = nil
            }
            for (id, record) in self.records where !enabled.contains(where: { Self.canonical(record.sourcePath).hasPrefix($0) }) {
                self.records[id] = nil
                self.snapshots[id] = nil
                self.derived[id] = nil
                self.costCache[id] = nil
            }
            self.rebuildFamilies()
            self.indexAll(reportProgress: false)
            self.startWatcher()
            self.needsPersist = true
            self.refreshStatuses(now: self.clock())
            self.emit()
        }
    }

    /// Remembers where a session's summary was written.
    public func setSummaryPath(_ path: String, for id: String) {
        queue.async {
            guard self.records[id] != nil else { return }
            self.records[id]?.summaryPath = path
            self.dirty.insert(id)
            self.needsPersist = true
            self.refreshStatuses(now: self.clock())
            self.emit()
        }
    }

    public func currentSnapshots() -> [SessionSnapshot] {
        queue.sync { Array(snapshots.values) }
    }

    public func snapshot(id: String) -> SessionSnapshot? {
        queue.sync { snapshots[id] }
    }

    public func currentProcesses() -> [AgentProcess] {
        queue.sync { processes }
    }

    // MARK: - Startup

    private func startOnQueue() {
        guard !isStarted else { return }
        isStarted = true
        rebuildCanonicalRoots()
        loadIndex()
        if !records.isEmpty {
            // Show what is already known while new log lines are read.
            refreshStatuses(now: clock())
            emit()
        }
        indexAll(reportProgress: true)
        let now = clock()
        scanProcesses(now: now, force: true)
        refreshStatuses(now: now)
        notificationEngine.arm(with: Array(snapshots.values), now: now, rules: rules)
        progress = IndexingProgress(filesDone: progress.filesTotal, filesTotal: progress.filesTotal, isComplete: true)
        startWatcher()
        startTimer()
        persist(force: true)
        emit()
    }

    private func rebuildCanonicalRoots() {
        canonicalRoots = configuration.roots.map { (Self.canonical($0.expandedPath), $0) }
    }

    static func canonical(_ path: String) -> String {
        guard let resolved = realpath(path, nil) else { return path }
        defer { free(resolved) }
        return String(cString: resolved)
    }

    private func indexAll(reportProgress: Bool) {
        var sources: [LogSource] = []
        for (path, root) in canonicalRoots where root.isEnabled {
            var canonicalRoot = root
            canonicalRoot.path = path
            sources.append(contentsOf: LogSource.enumerate(root: canonicalRoot))
        }
        // Parents before sub-agents so families link up in one pass.
        sources.sort { lhs, rhs in
            if lhs.kind == .claudeSubagent, rhs.kind != .claudeSubagent { return false }
            if rhs.kind == .claudeSubagent, lhs.kind != .claudeSubagent { return true }
            return lhs.path < rhs.path
        }
        if reportProgress {
            progress = IndexingProgress(filesDone: 0, filesTotal: sources.count, isComplete: false)
            emit()
        }
        for (index, source) in sources.enumerated() {
            ingest(source)
            if reportProgress, index % 40 == 39 {
                progress.filesDone = index + 1
                emitProgressOnly()
            }
        }
    }

    // MARK: - Reading logs

    private func ingest(_ source: LogSource) {
        knownSources[source.path] = source
        switch source.kind {
        case .claudeSession, .claudeSubagent, .codexRollout:
            ingestSingleSession(source)
        case .antigravityHistory:
            ingestHistory(source)
        case .geminiChat:
            ingestGeminiChat(source)
        }
    }

    /// Returns the cursor to continue from, or nil (and resets the record) if
    /// the file was replaced or truncated.
    private func continuationCursor(for path: String) -> (cursor: FileCursor?, reset: Bool) {
        guard let cursor = cursors[path] else { return (nil, false) }
        guard let info = IncrementalFileReader.fileInfo(at: path) else { return (cursor, false) }
        if info.inode != cursor.inode || info.size < cursor.offset {
            return (nil, true)
        }
        return (cursor, false)
    }

    private func ingestSingleSession(_ source: LogSource) {
        guard let recordID = source.recordID, let sessionID = source.sessionID else { return }
        let isNew = records[recordID] == nil
        var record = records[recordID] ?? makeRecord(id: recordID, sessionID: sessionID, source: source)
        let (startCursor, replaced) = continuationCursor(for: source.path)
        // Reading from the start into a record that already has data (the
        // file was replaced, or deleted and written again) must start clean.
        let reset = replaced || (startCursor == nil && !isNew)
        if reset { record.resetForReparse() }

        let claudeParser = ClaudeLogParser(pricing: pricing, isAuxiliary: source.kind == .claudeSubagent)
        let codexParser = CodexLogParser(pricing: pricing)
        var changed = reset
        do {
            let result = try IncrementalFileReader.readNewLines(atPath: source.path, cursor: startCursor) { line in
                let didChange: Bool
                switch source.kind {
                case .codexRollout: didChange = codexParser.consume(line, into: &record)
                default: didChange = claudeParser.consume(line, into: &record)
                }
                if didChange { changed = true }
            }
            cursors[source.path] = result.cursor
            if result.bytesRead > 0 { needsPersist = true }
        } catch {
            return
        }
        guard changed || isNew else { return }
        // Skip files that contain nothing session-like (for example an empty log).
        if isNew, record.lastActivityAt == nil, record.effectiveLedger.isEmpty { return }
        records[recordID] = record
        dirty.insert(recordID)
        needsPersist = true
        if isNew || record.parentSessionId != nil { link(recordID) }
        pendingEmit = true
    }

    private func makeRecord(id: String, sessionID: String, source: LogSource) -> SessionRecord {
        var record = SessionRecord(id: id, agent: source.agent, sessionId: sessionID, sourcePath: source.path)
        if source.kind == .claudeSubagent {
            record.isSubagent = true
            record.parentSessionId = source.parentSessionID
        }
        return record
    }

    private func parentID(of record: SessionRecord) -> String? {
        record.parentSessionId.map { "\(record.agent.rawValue):\($0)" }
    }

    private func link(_ id: String) {
        guard let record = records[id], let parent = parentID(of: record) else { return }
        childrenByParent[parent, default: []].insert(id)
        dirty.insert(parent)
    }

    private func rebuildFamilies() {
        childrenByParent.removeAll()
        for id in records.keys { link(id) }
    }

    private func ingestHistory(_ source: LogSource) {
        let (startCursor, _) = continuationCursor(for: source.path)
        var touched: Set<String> = []
        do {
            let result = try IncrementalFileReader.readNewLines(atPath: source.path, cursor: startCursor) { line in
                guard let entry = GeminiLogParser.historyEntry(from: line) else { return }
                let id = "gemini:\(entry.conversationID)"
                var record = records[id] ?? SessionRecord(id: id, agent: .gemini, sessionId: entry.conversationID, sourcePath: source.path)
                GeminiLogParser.apply(entry, to: &record)
                records[id] = record
                touched.insert(id)
            }
            cursors[source.path] = result.cursor
        } catch {
            return
        }
        guard !touched.isEmpty else { return }
        dirty.formUnion(touched)
        needsPersist = true
        pendingEmit = true
    }

    private func ingestGeminiChat(_ source: LogSource) {
        guard let recordID = source.recordID, let sessionID = source.sessionID,
              let info = IncrementalFileReader.fileInfo(at: source.path),
              info.size <= UInt64(GeminiLogParser.maxChatFileSize)
        else { return }
        if let cursor = cursors[source.path], cursor.inode == info.inode, cursor.size == info.size, records[recordID] != nil {
            return
        }
        guard let data = FileManager.default.contents(atPath: source.path) else { return }
        var record = records[recordID] ?? SessionRecord(id: recordID, agent: .gemini, sessionId: sessionID, sourcePath: source.path)
        GeminiLogParser(pricing: pricing).parseChat(data, into: &record) { self.resolveGeminiProjectHash($0) }
        cursors[source.path] = FileCursor(inode: info.inode, offset: info.size, size: info.size)
        records[recordID] = record
        dirty.insert(recordID)
        needsPersist = true
        pendingEmit = true
    }

    private func resolveGeminiProjectHash(_ hash: String) -> String? {
        if let path = projectHashes[hash] { return path }
        var paths = Set(records.values.compactMap(\.launchCwd))
        paths.formUnion(processes.compactMap(\.workingDirectory))
        for path in paths where hashedPaths.insert(path).inserted {
            let digest = SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined()
            projectHashes[digest] = path
        }
        return projectHashes[hash]
    }

    // MARK: - Watching

    private var watchedRootPaths: [String] = []

    private func existingRootPaths() -> [String] {
        canonicalRoots.filter { $0.root.isEnabled && $0.root.exists }.map(\.path).sorted()
    }

    private func startWatcher() {
        watcher?.stop()
        watcher = nil
        rebuildCanonicalRoots()
        let paths = existingRootPaths()
        watchedRootPaths = paths
        guard !paths.isEmpty else { return }
        let watcher = FileWatcher(paths: paths, queue: queue) { [weak self] changed in
            self?.handleChanged(changed)
        }
        if watcher.start() { self.watcher = watcher }
    }

    private func rootAgent(for path: String) -> (agent: AgentKind?, enabled: Bool)? {
        for (rootPath, root) in canonicalRoots where path.hasPrefix(rootPath + "/") {
            return (root.agent, root.isEnabled)
        }
        return nil
    }

    private func handleChanged(_ paths: [String]) {
        var any = false
        for raw in Set(paths) {
            let path = Self.canonical(raw)
            let source: LogSource?
            if let known = knownSources[path] {
                source = known
            } else if let root = rootAgent(for: path), root.enabled {
                source = LogSource.classify(path: path, rootAgent: root.agent)
            } else {
                source = nil
            }
            guard let source else { continue }
            guard FileManager.default.fileExists(atPath: path) else {
                cursors[path] = nil
                knownSources[path] = nil
                continue
            }
            ingest(source)
            any = true
        }
        if any {
            refreshStatuses(now: clock())
            emitIfDue(now: clock())
        }
    }

    // MARK: - Timer

    private func startTimer() {
        timer?.cancel()
        let timer = DispatchSource.makeTimerSource(queue: queue)
        let interval = configuration.tickInterval
        timer.schedule(deadline: .now() + interval, repeating: interval, leeway: .milliseconds(150))
        timer.setEventHandler { [weak self] in self?.tick() }
        timer.resume()
        self.timer = timer
    }

    private func tick() {
        let now = clock()
        if now.timeIntervalSince(lastHotCheck) >= 4 {
            lastHotCheck = now
            checkHotFiles(now: now)
        }
        if now.timeIntervalSince(lastRootCheck) >= 30 {
            lastRootCheck = now
            // A watched folder may appear later (for example after installing an agent).
            if existingRootPaths() != watchedRootPaths {
                indexAll(reportProgress: false)
                startWatcher()
            }
        }
        scanProcesses(now: now, force: false)
        refreshStatuses(now: now)
        if progress.isComplete {
            pendingNotifications += notificationEngine.evaluate(Array(snapshots.values), now: now, rules: rules)
        }
        emitIfDue(now: now)
        persist(force: false)
    }

    /// Catches appends a missed file event would hide: re-checks the files of
    /// recently active sessions.
    private func checkHotFiles(now: Date) {
        for record in records.values {
            guard let last = record.lastActivityAt, now.timeIntervalSince(last) < 15 * 60,
                  let source = knownSources[record.sourcePath],
                  let cursor = cursors[record.sourcePath],
                  let info = IncrementalFileReader.fileInfo(at: record.sourcePath)
            else { continue }
            if info.size != cursor.offset || info.inode != cursor.inode {
                ingest(source)
            }
        }
    }

    // MARK: - Processes

    private func scanProcesses(now: Date, force: Bool) {
        guard configuration.processScanningEnabled else {
            processScanSucceeded = false
            assignLiveness()
            return
        }
        guard force || now.timeIntervalSince(lastProcessScan) >= configuration.processScanInterval else { return }
        lastProcessScan = now
        if let list = processProvider() {
            processes = list
            processScanSucceeded = true
        } else {
            processScanSucceeded = false
        }
        assignLiveness()
    }

    /// Ties running agent processes to sessions by working folder.
    /// For k processes in a folder, the k most recently active sessions there
    /// (that were active after the process started) are alive.
    private func assignLiveness() {
        var result: [String: (state: Liveness, pid: Int32?)] = [:]
        for agent in AgentKind.allCases {
            let all = processes.filter { $0.agent == agent }
            let sharedServer = agent == .codex && all.contains(where: \.isServer)
            let hosts = all.filter { !$0.isServer && $0.workingDirectory != nil }
            let candidates = records.values.filter { $0.agent == agent && !$0.isSubagent }
            var claimed: Set<String> = []

            for (folder, group) in Dictionary(grouping: hosts, by: { $0.workingDirectory! }) {
                var pool = candidates
                    .filter { ($0.launchCwd == folder || $0.cwd == folder) && !claimed.contains($0.id) }
                    .sorted { ($0.lastActivityAt ?? .distantPast) > ($1.lastActivityAt ?? .distantPast) }
                for process in group.sorted(by: { ($0.startedAt ?? .distantPast) > ($1.startedAt ?? .distantPast) }) {
                    guard let index = pool.firstIndex(where: { record in
                        guard let last = record.lastActivityAt else { return false }
                        guard let started = process.startedAt else { return true }
                        return last >= started.addingTimeInterval(-120)
                    }) else { continue }
                    let record = pool.remove(at: index)
                    claimed.insert(record.id)
                    result[record.id] = (.alive, process.pid)
                }
            }

            for record in candidates where result[record.id] == nil {
                if !processScanSucceeded || sharedServer {
                    result[record.id] = (.unknown, nil)
                } else if everAlive.contains(record.id) {
                    result[record.id] = (.dead, nil)
                } else {
                    result[record.id] = (.unknown, nil)
                }
            }
        }
        for (id, value) in result where value.state == .alive { everAlive.insert(id) }
        liveness = result
    }

    // MARK: - Status and snapshots

    private func refreshStatuses(now: Date) {
        for (id, record) in records {
            let live = liveness[id] ?? (.unknown, nil)
            let status: DerivedStatus
            if record.isSubagent {
                let idle = now.timeIntervalSince(record.lastActivityAt ?? .distantPast)
                status = idle < 120 ? DerivedStatus(.working, "Sub-agent running") : DerivedStatus(.done, nil, finishReason: .idleTimeout)
            } else {
                status = StatusEngine.derive(record, liveness: live.state, now: now, policy: configuration.statusPolicy)
            }
            let previousSnapshot = snapshots[id]
            let statusChanged = derived[id] != status
            let livenessChanged = previousSnapshot?.liveness != live.state || previousSnapshot?.processID != live.pid
            guard statusChanged || livenessChanged || dirty.contains(id) || previousSnapshot == nil else { continue }

            derived[id] = status
            var updated = record
            let wasActive = record.lastKnownStatus?.isActive ?? false
            if status.status.isFinished {
                if updated.finishedAt == nil || wasActive {
                    updated.finishedAt = record.lastActivityAt ?? now
                }
            } else {
                updated.finishedAt = nil
            }
            if updated.lastKnownStatus != status.status {
                updated.lastKnownStatus = status.status
                needsPersist = true
            }
            records[id] = updated
            buildSnapshot(id, status: status, liveness: live)
            if let parent = parentID(of: updated), records[parent] != nil, !dirty.contains(parent) {
                // A parent's totals include its sub-agents.
                if let parentStatus = derived[parent] {
                    buildSnapshot(parent, status: parentStatus, liveness: liveness[parent] ?? (.unknown, nil))
                }
            }
            if progress.isComplete, wasActive, status.status.isFinished, !updated.isSubagent,
               status.finishReason == .processExited || status.finishReason == .error,
               let snapshot = snapshots[id] {
                pendingFinished.append(snapshot)
            }
            pendingEmit = true
        }
        dirty.removeAll()
    }

    private func cost(for id: String) -> CostBreakdown {
        if let cached = costCache[id], !dirty.contains(id) { return cached }
        let breakdown = records[id].map { pricing.cost(of: $0.effectiveLedger) } ?? CostBreakdown()
        costCache[id] = breakdown
        return breakdown
    }

    private func buildSnapshot(_ id: String, status: DerivedStatus, liveness live: (state: Liveness, pid: Int32?)) {
        guard let record = records[id] else { return }
        var breakdown = cost(for: id)
        var usage = record.effectiveLedger.total
        var files = record.filesChanged
        var tools = record.toolCounts
        var models = record.effectiveLedger.models
        let children = (childrenByParent[id] ?? []).compactMap { records[$0] }
        for child in children {
            breakdown.add(cost(for: child.id))
            usage += child.effectiveLedger.total
            for change in child.filesChanged where !files.contains(where: { $0.path == change.path }) {
                files.append(change)
            }
            for (name, count) in child.toolCounts { tools[name, default: 0] += count }
            for model in child.effectiveLedger.models where !models.contains(model) { models.append(model) }
        }
        let parent = parentID(of: record).flatMap { records[$0] }
        let projectPath = record.projectPath ?? parent?.projectPath
        let projectName = record.projectPath == nil ? (parent?.projectName ?? record.projectName) : record.projectName

        snapshots[id] = SessionSnapshot(
            id: id,
            agent: record.agent,
            sessionId: record.sessionId,
            projectName: projectName,
            projectPath: projectPath,
            title: record.isSubagent ? "Sub-agent of \(parent?.displayTitle ?? projectName)" : record.displayTitle,
            status: status.status,
            statusDetail: status.detail,
            finishReason: status.finishReason,
            liveness: live.state,
            processID: live.pid,
            startedAt: record.startedAt,
            lastActivityAt: record.lastActivityAt,
            turnStartedAt: record.turnStartedAt,
            phaseSince: record.phaseSince,
            finishedAt: status.status.isFinished ? (record.finishedAt ?? record.lastActivityAt) : nil,
            model: record.currentModel ?? models.first,
            models: models,
            usage: usage,
            cost: breakdown.total,
            costByDay: breakdown.byDay,
            costByModel: breakdown.byModel,
            unpricedModels: breakdown.unpricedModels.sorted(),
            usesEstimatedPrices: breakdown.usesEstimates,
            turnCount: record.turnCount,
            toolCounts: tools,
            filesChanged: files,
            firstPrompt: record.firstPrompt,
            lastMessage: record.lastAssistantText,
            lastError: record.lastErrorText,
            gitBranch: record.gitBranch ?? parent?.gitBranch,
            isSubagent: record.isSubagent,
            parentSessionId: record.parentSessionId,
            countedInParent: record.isSubagent && parent != nil,
            subagentCount: children.count,
            summaryPath: record.summaryPath,
            sourcePath: record.sourcePath
        )
    }

    // MARK: - Output

    private func emitIfDue(now: Date) {
        guard pendingEmit || !pendingNotifications.isEmpty || !pendingFinished.isEmpty else { return }
        if pendingNotifications.isEmpty, pendingFinished.isEmpty, now.timeIntervalSince(lastEmit) < configuration.emitInterval { return }
        emit()
    }

    private func emit() {
        let update = MonitorUpdate(
            sessions: Array(snapshots.values),
            notifications: pendingNotifications,
            finished: pendingFinished,
            progress: progress,
            processes: processes
        )
        pendingNotifications = []
        pendingFinished = []
        pendingEmit = false
        lastEmit = clock()
        onUpdate?(update)
    }

    private func emitProgressOnly() {
        onUpdate?(MonitorUpdate(sessions: [], notifications: [], finished: [], progress: progress, processes: [], includesSessions: false))
    }

    // MARK: - Persistence

    private func loadIndex() {
        guard let url = configuration.indexURL, let index = IndexStore.load(from: url) else { return }
        for record in index.records { records[record.id] = record }
        for (path, cursor) in index.cursors where FileManager.default.fileExists(atPath: path) {
            cursors[path] = cursor
        }
        rebuildFamilies()
    }

    private func persist(force: Bool) {
        guard let url = configuration.indexURL, needsPersist else { return }
        let now = clock()
        guard force || now.timeIntervalSince(lastPersist) >= configuration.persistInterval else { return }
        IndexStore.save(IndexStore.IndexFile(records: Array(records.values), cursors: cursors), to: url)
        needsPersist = false
        lastPersist = now
    }
}
