import XCTest

/// The golden path, end to end, in the real app: launch → a session appears →
/// its status changes → notification logic fires (test mode).
///
/// The test only watches the accessibility tree. It never clicks, drags or
/// types: test mode writes the session logs and simulates the agent itself,
/// so the test cannot take over the screen, mouse or keyboard.
final class GoldenPathUITests: XCTestCase {
    private let sessionID = "6f1c2a9e-5b7d-4e0a-9c3f-2d8e4b1a7c55"

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testGoldenPath() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--test-mode"]
        app.launch()
        defer { app.terminate() }

        // Launch: the test mode window reports progress.
        let result = app.staticTexts["golden-path-result"]
        XCTAssertTrue(result.waitForExistence(timeout: 15), "Test mode window did not appear")

        // A session appears in the island.
        let row = app.descendants(matching: .any)["session-row-\(sessionID)"]
        XCTAssertTrue(row.waitForExistence(timeout: 20), "The session never appeared in the island")

        // Status changes and notification logic fires, in order.
        let steps = [
            "launch", "session-appears", "status-working", "status-waiting", "waiting-notification",
            "status-done", "finished-notification", "summary-written", "only-two-notifications",
        ]
        for step in steps {
            let element = app.descendants(matching: .any)["test-step-\(step)"]
            XCTAssertTrue(element.waitForExistence(timeout: 20), "Step \(step) did not run")
        }

        // The run passed.
        let passed = NSPredicate(format: "label == %@ OR value == %@", "Golden path passed", "Golden path passed")
        let expectation = XCTNSPredicateExpectation(predicate: passed, object: result)
        XCTAssertEqual(XCTWaiter().wait(for: [expectation], timeout: 30), .completed, "Golden path did not pass: \(result.label)")
    }
}
