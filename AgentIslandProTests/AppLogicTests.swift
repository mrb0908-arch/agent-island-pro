import AgentIslandKit
import XCTest
@testable import AgentIslandPro

@MainActor
final class AppModelTests: XCTestCase {
    private var folders: [URL] = []

    override func tearDown() async throws {
        for folder in folders { try? FileManager.default.removeItem(at: folder) }
        folders = []
    }

    private func makeModel() -> AppModel {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("AgentIslandProTests-\(UUID().uuidString)", isDirectory: true)
        folders.append(folder)
        let suite = "AgentIslandProTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        let settings = AppSettings(defaults: defaults, home: "/Users/demo")
        var configuration = AppModel.Configuration(paths: AppPaths(supportFolder: folder))
        configuration.roots = []
        configuration.processProvider = { [] }
        configuration.summaryFolder = folder.appendingPathComponent("Summaries", isDirectory: true)
        return AppModel(settings: settings, configuration: configuration, notifier: RecordingNotificationSink())
    }

    private var now: Date {
        var components = DateComponents()
        components.year = 2026; components.month = 12; components.day = 9
        components.hour = 10; components.minute = 24
        return Calendar.current.date(from: components)!
    }

    func testCountsAndIslandOrder() {
        let model = makeModel()
        model.loadDemoSessions(DemoData.sessions(now: now))
        XCTAssertEqual(model.workingCount, 2)
        XCTAssertEqual(model.waitingCount, 1)
        XCTAssertEqual(model.activeCount, 3)

        let island = model.islandSessions(now: now)
        // Waiting first, then working, then recent errors and finished sessions.
        XCTAssertEqual(island.map(\.status), [.waiting, .working, .working, .errored, .done])
        // A session that finished 70 minutes ago has left the island (30-minute window).
        XCTAssertFalse(island.contains { $0.projectName == "docs" })
        XCTAssertTrue(model.visibleSessions.contains { $0.projectName == "docs" })
    }

    func testTodayCostIsTheSumOfTodaysSessions() {
        let model = makeModel()
        model.loadDemoSessions(DemoData.sessions(now: now))
        let expected = DemoData.specs.reduce(0) { $0 + $1.cost }
        XCTAssertEqual(model.cost(on: now), expected, accuracy: 0.000_1)
    }

    func testDailyCostsStayInRangeAndAddUp() throws {
        let model = makeModel()
        model.loadDemoSessions(DemoData.sessions(now: now))
        let calendar = Calendar.current
        let first = try XCTUnwrap(calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)))

        let daily = model.dailyCosts(days: 7, now: now)
        XCTAssertFalse(daily.isEmpty)
        XCTAssertTrue(daily.allSatisfy { $0.day >= first && $0.day <= now && $0.cost > 0 })
        XCTAssertEqual(Set(daily.map(\.id)).count, daily.count, "One bar segment per day and agent")

        let firstKey = LogTime.dayKey(first)
        let expected = model.visibleSessions.reduce(0) { total, session in
            total + session.costByDay.filter { $0.key >= firstKey }.values.reduce(0, +)
        }
        XCTAssertEqual(daily.reduce(0) { $0 + $1.cost }, expected, accuracy: 0.000_1)

        // Today's bars add up to today's cost.
        let today = daily.filter { calendar.isDate($0.day, inSameDayAs: now) }
        XCTAssertEqual(today.reduce(0) { $0 + $1.cost }, model.cost(on: now), accuracy: 0.000_1)
    }

    func testModelCostsMatchTheDailyTotal() {
        let model = makeModel()
        model.loadDemoSessions(DemoData.sessions(now: now))
        for days in [7, 30, 90] {
            let byModel = model.modelCosts(days: days, now: now)
            let daily = model.dailyCosts(days: days, now: now)
            XCTAssertEqual(byModel.reduce(0) { $0 + $1.cost }, daily.reduce(0) { $0 + $1.cost }, accuracy: 0.001, "\(days) days")
            XCTAssertEqual(byModel.map(\.cost), byModel.map(\.cost).sorted(by: >), "Most expensive model first")
        }
    }

    func testMuteForOneHour() {
        let model = makeModel()
        XCTAssertFalse(model.isMuted())
        model.muteForOneHour()
        XCTAssertTrue(model.isMuted())
        XCTAssertTrue(model.isMuted(at: Date().addingTimeInterval(59 * 60)))
        XCTAssertFalse(model.isMuted(at: Date().addingTimeInterval(61 * 60)))
        model.unmute()
        XCTAssertFalse(model.isMuted())
        XCTAssertNil(model.settings.mutedUntil)
    }

    func testWritingASummaryRecordsItsPath() throws {
        let model = makeModel()
        model.loadDemoSessions(DemoData.sessions(now: now))
        let session = try XCTUnwrap(model.visibleSessions.first { $0.status == .done })
        let url = try model.writeSummary(for: session)
        XCTAssertTrue(url.path.hasPrefix(model.summaryFolder.path))
        let text = try String(contentsOf: url, encoding: .utf8)
        XCTAssertTrue(text.hasPrefix("# \(session.projectName)"))
    }

    func testPricingEditsAreSavedToDisk() throws {
        let model = makeModel()
        var table = model.pricing
        let index = try XCTUnwrap(table.models.indices.first)
        table.models[index].input = 123
        model.updatePricing(table)
        XCTAssertNil(model.pricingProblem)
        let saved = try PricingStore.decode(Data(contentsOf: model.pricingFileURL))
        XCTAssertEqual(saved.models[index].input, 123)

        model.resetPricingToDefaults()
        XCTAssertEqual(model.pricing, try PricingStore.bundledDefaults())
    }
}

@MainActor
final class AppSettingsTests: XCTestCase {
    private func freshDefaults() -> UserDefaults {
        let suite = "AgentIslandProSettingsTests-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        return defaults
    }

    func testDefaultsMatchTheBrief() {
        let settings = AppSettings(defaults: freshDefaults(), home: "/Users/demo")
        XCTAssertTrue(settings.showIsland)
        XCTAssertTrue(settings.hotKeyEnabled)
        XCTAssertTrue(settings.notifyOnFinish)
        XCTAssertTrue(settings.notifyOnWaiting)
        XCTAssertEqual(settings.waitingThresholdMinutes, 3)
        XCTAssertEqual(settings.notificationRules.waitingThreshold, 180)
        XCTAssertNil(settings.mutedUntil)
        XCTAssertFalse(settings.hasCompletedOnboarding)
        XCTAssertEqual(settings.roots.map(\.path), WatchedRoot.defaults(home: "/Users/demo").map(\.path))
        XCTAssertTrue(settings.summaryFolderPath.hasSuffix("Documents/AgentIsland/Summaries"))
    }

    func testChangesSurviveARestart() {
        let defaults = freshDefaults()
        let settings = AppSettings(defaults: defaults, home: "/Users/demo")
        settings.waitingThresholdMinutes = 10
        settings.notifyOnFinish = false
        settings.hasCompletedOnboarding = true
        settings.roots[0].isEnabled = false
        settings.roots.append(WatchedRoot(path: "/Users/demo/agent-logs", agent: nil))
        settings.rememberHost("com.apple.Terminal", for: "claude:abc")

        let reloaded = AppSettings(defaults: defaults, home: "/Users/demo")
        XCTAssertEqual(reloaded.waitingThresholdMinutes, 10)
        XCTAssertFalse(reloaded.notifyOnFinish)
        XCTAssertTrue(reloaded.hasCompletedOnboarding)
        XCTAssertFalse(reloaded.roots[0].isEnabled)
        XCTAssertEqual(reloaded.roots.last?.path, "/Users/demo/agent-logs")
        XCTAssertEqual(reloaded.rememberedHostApps["claude:abc"], "com.apple.Terminal")
    }
}

final class LaunchOptionsTests: XCTestCase {
    func testNormalLaunch() {
        let options = LaunchOptions.parse(arguments: ["Agent Island Pro"], environment: [:])
        XCTAssertEqual(options.mode, .normal)
        XCTAssertFalse(options.exitWhenDone)
    }

    func testTestModeWithReport() {
        let options = LaunchOptions.parse(arguments: ["Agent Island Pro", "--test-mode", "--test-report", "/tmp/report.json", "--exit-when-done"], environment: [:])
        XCTAssertEqual(options.mode, .testMode)
        XCTAssertEqual(options.reportURL?.path, "/tmp/report.json")
        XCTAssertTrue(options.exitWhenDone)
    }

    func testTestModeFromTheEnvironment() {
        let options = LaunchOptions.parse(arguments: ["Agent Island Pro"], environment: ["AGENT_ISLAND_TEST_MODE": "1"])
        XCTAssertEqual(options.mode, .testMode)
        XCTAssertFalse(options.exitWhenDone)
    }

    func testScreenshots() {
        let options = LaunchOptions.parse(arguments: ["Agent Island Pro", "--screenshots", "/tmp/shots"], environment: [:])
        XCTAssertEqual(options.mode, .screenshots(URL(fileURLWithPath: "/tmp/shots", isDirectory: true)))
        let captures = LaunchOptions.parse(arguments: ["Agent Island Pro", "--captures", "/tmp/web"], environment: [:])
        XCTAssertEqual(captures.mode, .captures(URL(fileURLWithPath: "/tmp/web", isDirectory: true)))
    }

    func testHostingUnitTestsStartsNothing() {
        let environment = ["XCTestConfigurationFilePath": "/tmp/config.xctestconfiguration"]
        XCTAssertEqual(LaunchOptions.parse(arguments: ["Agent Island Pro"], environment: environment).mode, .unitTestHost)
        XCTAssertEqual(LaunchOptions.parse(arguments: ["Agent Island Pro", "--test-mode"], environment: environment).mode, .testMode)
    }
}

final class IslandGeometryTests: XCTestCase {
    func testNotchedScreen() {
        let geometry = IslandGeometry(screenFrame: CGRect(x: 0, y: 0, width: 1512, height: 982), hasNotch: true, notchWidth: 186, barHeight: 37)
        XCTAssertEqual(geometry.collapsedSize, CGSize(width: 186 + 2 * IslandGeometry.wingWidth, height: 37))
        XCTAssertEqual(geometry.expandedHeaderHeight, 43, "The open header sits on the wings beside the notch")

        let one = geometry.expandedSize(rows: 1).height
        let three = geometry.expandedSize(rows: 3).height
        XCTAssertEqual(three - one, 2 * (IslandGeometry.rowHeight + IslandGeometry.rowSpacing), "Each row adds exactly one row of height")
        XCTAssertEqual(
            three,
            43 + IslandGeometry.summaryHeight + 2 * IslandGeometry.listPadding + 3 * IslandGeometry.rowHeight + 2 * IslandGeometry.rowSpacing + IslandGeometry.footerHeight
        )
        XCTAssertEqual(geometry.expandedSize(rows: 0).height, 43 + IslandGeometry.summaryHeight + IslandGeometry.emptyListHeight + IslandGeometry.footerHeight, "An empty list still has room for its message")
        XCTAssertEqual(geometry.expandedSize(rows: 50), geometry.expandedSize(rows: IslandGeometry.maxVisibleRows), "Long lists scroll")
        XCTAssertEqual(geometry.expandedSize(rows: 3, showsProgress: true).height - three, IslandGeometry.progressHeight)
        XCTAssertEqual(geometry.expandedSize(rows: 3).width, IslandGeometry.expandedWidth)

        let frame = geometry.topCenteredFrame(size: geometry.collapsedSize)
        XCTAssertEqual(frame.maxY, 982)
        XCTAssertEqual(frame.midX, 756)
    }

    func testScreenWithoutANotch() {
        let geometry = IslandGeometry(screenFrame: CGRect(x: 1512, y: 0, width: 2560, height: 1440), hasNotch: false, notchWidth: 0, barHeight: 24)
        XCTAssertEqual(geometry.collapsedSize, CGSize(width: IslandGeometry.plainCollapsedWidth, height: 22))
        XCTAssertEqual(geometry.expandedHeaderHeight, 40)
        let frame = geometry.topCenteredFrame(size: geometry.expandedSize(rows: 2))
        XCTAssertEqual(frame.maxY, 1440)
        XCTAssertEqual(frame.midX, 1512 + 1280)
    }
}

final class MarkdownParserTests: XCTestCase {
    func testParsesASessionSummary() {
        let text = """
        # island-demo: Add a dark mode toggle

        | | |
        |---|---|
        | Agent | Claude Code |
        | Duration | 3s |

        ## Tokens

        | Type | Tokens |
        |---|---:|
        | Input | 2,500 |

        ## Files changed (2)

        - `Sources/SettingsView.swift` (edited)
        - `README.md` (created)

        > First line
        > second line

        Plain text that
        wraps.

        ---
        _Generated by Agent Island Pro._
        """
        let blocks = MarkdownParser.parse(text)
        XCTAssertEqual(blocks, [
            .heading(level: 1, text: "island-demo: Add a dark mode toggle"),
            .table(header: [], rows: [["Agent", "Claude Code"], ["Duration", "3s"]]),
            .heading(level: 2, text: "Tokens"),
            .table(header: ["Type", "Tokens"], rows: [["Input", "2,500"]]),
            .heading(level: 2, text: "Files changed (2)"),
            .bullet("`Sources/SettingsView.swift` (edited)"),
            .bullet("`README.md` (created)"),
            .quote("First line\nsecond line"),
            .paragraph("Plain text that wraps."),
            .rule,
            .paragraph("_Generated by Agent Island Pro._"),
        ])
    }

    func testHashWithoutSpaceIsNotAHeading() {
        XCTAssertEqual(MarkdownParser.parse("#hashtag"), [.paragraph("#hashtag")])
    }

    func testParsesWhatTheSummaryWriterProduces() throws {
        let now = Date()
        let session = try XCTUnwrap(DemoData.sessions(now: now).first { $0.status == .done })
        let writer = SummaryWriter(directory: FileManager.default.temporaryDirectory)
        let blocks = MarkdownParser.parse(writer.markdown(for: session, generatedAt: now))
        guard case .heading(1, let title) = blocks.first else { return XCTFail("Summary should start with a title") }
        XCTAssertTrue(title.hasPrefix(session.projectName))
        XCTAssertTrue(blocks.contains(.heading(level: 2, text: "Tokens")))
        XCTAssertTrue(blocks.contains { if case .table = $0 { return true } else { return false } })
    }
}

final class DemoDataTests: XCTestCase {
    func testDemoDataIsStable() {
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        let first = DemoData.sessions(now: now)
        let second = DemoData.sessions(now: now)
        XCTAssertEqual(first.map(\.id), second.map(\.id))
        XCTAssertEqual(first.map(\.cost), second.map(\.cost))
        XCTAssertEqual(Set(first.map(\.id)).count, first.count, "Every demo session has its own id")
        XCTAssertEqual(Set(first.map(\.agent)), Set(AgentKind.allCases))
    }

    func testCurrentSessionsShowOnlyTheirOwnCost() {
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        let sessions = DemoData.sessions(now: now)
        for spec in DemoData.specs {
            let session = sessions.first { $0.sessionId == spec.id }
            XCTAssertEqual(session?.cost, spec.cost, spec.project)
        }
        // The older sessions are all finished and all before today.
        let history = DemoData.history(now: now)
        XCTAssertGreaterThan(history.count, 50)
        XCTAssertTrue(history.allSatisfy { $0.status.isFinished })
        XCTAssertTrue(history.allSatisfy { ($0.finishedAt ?? now) < Calendar.current.startOfDay(for: now) })
    }
}

@MainActor
final class FolderAccessTests: XCTestCase {
    func testPathsInsideAnAllowedFolder() {
        let allowed = ["/Users/demo"]
        XCTAssertTrue(FolderAccess.path("/Users/demo", isInside: allowed))
        XCTAssertTrue(FolderAccess.path("/Users/demo/.claude/projects", isInside: allowed))
        XCTAssertTrue(FolderAccess.path("/Users/demo/", isInside: allowed))
        XCTAssertFalse(FolderAccess.path("/Users/demonstration/.claude", isInside: allowed))
        XCTAssertFalse(FolderAccess.path("/Users", isInside: allowed))
        XCTAssertFalse(FolderAccess.path("/Users/demo/.codex", isInside: []))
        XCTAssertTrue(FolderAccess.path("/Volumes/Work/logs", isInside: ["/"]))
    }

    func testTheHomeFolderComesBackFromTheContainerPath() {
        let container = "/Users/demo/Library/Containers/com.shoveltowntech.AgentIslandPro/Data"
        let mapped = FolderAccess.realPath(of: URL(fileURLWithPath: container), containerHome: container, realHome: "/Users/demo")
        XCTAssertEqual(mapped.path, "/Users/demo")
        let other = URL(fileURLWithPath: "/Users/demo/.claude")
        XCTAssertEqual(FolderAccess.realPath(of: other, containerHome: container, realHome: "/Users/demo"), other)
        // Outside the sandbox nothing changes.
        XCTAssertEqual(FolderAccess.realPath(of: URL(fileURLWithPath: "/Users/demo"), containerHome: "/Users/demo", realHome: "/Users/demo").path, "/Users/demo")
    }

    func testTheDirectDownloadVersionNeedsNoAccess() {
        let access = FolderAccess.unrestricted()
        XCTAssertFalse(access.isSandboxed)
        XCTAssertFalse(access.needsHomeAccess)
        XCTAssertTrue(access.allows("/anywhere/at/all"))
        XCTAssertTrue(access.remember(URL(fileURLWithPath: "/tmp")))
        XCTAssertTrue(access.allowedPaths.isEmpty, "nothing is stored outside the sandbox")
    }

    func testTheSandboxedVersionAsksForTheHomeFolder() {
        let suite = "com.shoveltowntech.AgentIslandPro.folderaccess-tests"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let access = FolderAccess(defaults: defaults, isSandboxed: true)
        access.restore()
        XCTAssertTrue(access.needsHomeAccess)
        XCTAssertFalse(access.allows(UserHome.path + "/.claude/projects"))
        defaults.removePersistentDomain(forName: suite)
    }
}

final class DemoStepTitleTests: XCTestCase {
    @MainActor
    func testEveryGoldenPathStepHasAPlainTitle() {
        let steps = ["launch", "session-appears", "status-working", "status-waiting", "waiting-notification",
                     "status-done", "finished-notification", "summary-written", "only-two-notifications"]
        for step in steps {
            XCTAssertNotEqual(TestModeRunner.title(forStep: step), step, step)
        }
    }
}
