import AgentIslandKit
import XCTest
@testable import AgentIslandPro

/// The golden path through the real app model: launch → a session appears →
/// its status changes → notification logic fires → a summary is written.
/// Uses test mode's temporary folder, simulated agent process and recorded
/// notifications, so nothing on the Mac is touched.
@MainActor
final class GoldenPathTests: XCTestCase {
    func testGoldenPathPassesInTestMode() async throws {
        let runner = TestModeRunner(reportURL: nil)
        defer { try? FileManager.default.removeItem(at: runner.folder) }
        let model = AppModel(settings: TestModeRunner.testSettings(), configuration: runner.configuration(), notifier: runner.recorder)
        model.start()
        await runner.run(model: model, exitWhenDone: false)
        model.stop()

        let failures = runner.steps.filter { !$0.passed }.map { "\($0.name): \($0.detail)" }
        XCTAssertEqual(runner.result, true, failures.joined(separator: "; "))
        XCTAssertEqual(runner.steps.map(\.name), [
            "launch", "session-appears", "status-working", "status-waiting", "waiting-notification",
            "status-done", "finished-notification", "summary-written", "only-two-notifications",
        ])

        // Exactly the two notifications the app is allowed to send, in order.
        let delivered = runner.recorder.delivered
        XCTAssertEqual(delivered.map(\.kind), [.waitingForInput, .sessionFinished])
        XCTAssertEqual(Set(delivered.map(\.sessionID)), [runner.script.recordID])
        XCTAssertEqual(model.deliveredNotifications.count, 2)

        // The finished session carries the right cost and a summary on disk.
        let session = try XCTUnwrap(model.session(id: runner.script.recordID))
        XCTAssertEqual(session.status, .done)
        XCTAssertEqual(session.cost, GoldenPathScript.expectedCost(pricing: model.pricing, model: runner.script.model), accuracy: 0.000_1)
        let summaryPath = try XCTUnwrap(session.summaryPath)
        let summary = try String(contentsOfFile: summaryPath, encoding: .utf8)
        XCTAssertTrue(summary.contains("Add a dark mode toggle to the settings screen"))
        XCTAssertTrue(summary.contains("`Sources/SettingsView.swift` (edited)"))

        // The JSON report the command-line run relies on.
        let data = try Data(contentsOf: runner.reportURL)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let report = try decoder.decode(TestModeRunner.Report.self, from: data)
        XCTAssertTrue(report.passed)
        XCTAssertEqual(report.notifications.count, 2)
    }
}
