import XCTest
@testable import AgentIslandKit

final class StatusEngineTests: XCTestCase {
    private let t0 = date("2026-12-09T15:00:00Z")

    private func record(phase: ActivityPhase, lastActivity: TimeInterval = 0, pending: [PendingTool] = [], phaseSince: TimeInterval? = nil) -> SessionRecord {
        var record = SessionRecord(id: "claude:s", agent: .claude, sessionId: "s", sourcePath: "/x/s.jsonl")
        record.startedAt = t0
        record.lastActivityAt = t0.addingTimeInterval(lastActivity)
        record.phase = phase
        record.phaseSince = t0.addingTimeInterval(phaseSince ?? lastActivity)
        record.pendingTools = pending
        return record
    }

    private func status(_ record: SessionRecord, _ liveness: Liveness = .alive, at seconds: TimeInterval) -> DerivedStatus {
        StatusEngine.derive(record, liveness: liveness, now: t0.addingTimeInterval(seconds))
    }

    func testWorkingPhases() {
        XCTAssertEqual(status(record(phase: .awaitingModel), at: 5), DerivedStatus(.working, "Thinking"))
        XCTAssertEqual(status(record(phase: .streaming), at: 5), DerivedStatus(.working, "Writing"))
        let bash = PendingTool(id: "1", name: "Bash", since: t0)
        XCTAssertEqual(status(record(phase: .toolRunning, pending: [bash]), at: 600), DerivedStatus(.working, "Running a command"),
                       "long commands keep working")
    }

    func testWaitingPhases() {
        XCTAssertEqual(status(record(phase: .turnEnded), at: 1).status, .waiting)
        XCTAssertEqual(status(record(phase: .interrupted), at: 1).detail, "Interrupted")
        let plan = PendingTool(id: "1", name: "ExitPlanMode", since: t0)
        XCTAssertEqual(status(record(phase: .askingUser, pending: [plan]), at: 1), DerivedStatus(.waiting, "Plan ready for review"))
        XCTAssertEqual(status(record(phase: .askingUser), at: 1), DerivedStatus(.waiting, "Needs approval"))
    }

    func testQuickToolPendingTooLongNeedsApproval() {
        let edit = PendingTool(id: "1", name: "Edit", since: t0)
        let r = record(phase: .toolRunning, pending: [edit])
        XCTAssertEqual(status(r, at: 10).status, .working)
        XCTAssertEqual(status(r, at: 31), DerivedStatus(.waiting, "Needs approval: Edit"))
    }

    func testStaleModelCountsAsWaiting() {
        let r = record(phase: .awaitingModel)
        XCTAssertEqual(status(r, at: 19 * 60).status, .working)
        XCTAssertEqual(status(r, at: 21 * 60).status, .waiting)
    }

    func testProcessExitMeansDone() {
        let r = record(phase: .toolRunning, pending: [PendingTool(id: "1", name: "Bash", since: t0)])
        XCTAssertEqual(status(r, .dead, at: 5).status, .working, "grace period after exit")
        XCTAssertEqual(status(r, .dead, at: 11), DerivedStatus(.done, "Agent exited", finishReason: .processExited))
    }

    func testUnknownProcessUsesIdleTimeout() {
        let r = record(phase: .turnEnded)
        XCTAssertEqual(status(r, .unknown, at: 29 * 60).status, .waiting)
        XCTAssertEqual(status(r, .unknown, at: 31 * 60), DerivedStatus(.done, nil, finishReason: .idleTimeout))
        XCTAssertEqual(status(r, .alive, at: 5 * 3600).status, .waiting, "a running agent never times out")
    }

    func testErrorsWin() {
        var r = record(phase: .apiError)
        r.lastErrorText = "API Error: 500"
        XCTAssertEqual(status(r, .alive, at: 1), DerivedStatus(.errored, "API Error: 500", finishReason: .error))
        XCTAssertEqual(status(r, .dead, at: 100).status, .errored)
    }

    func testToolNames() {
        XCTAssertEqual(StatusEngine.displayName(forTool: "Bash"), "a command")
        XCTAssertEqual(StatusEngine.displayName(forTool: "mcp__github__create_issue"), "create issue")
        XCTAssertEqual(StatusEngine.displayName(forTool: "Task"), "a sub-agent")
        XCTAssertEqual(StatusEngine.displayName(forTool: "Grep"), "Grep")
    }

    func testLiveTimers() {
        let working = makeSnapshot(status: .working, phaseSince: t0, startedAt: t0.addingTimeInterval(-600), lastActivityAt: t0)
        XCTAssertEqual(working.liveElapsed(now: t0.addingTimeInterval(42)), 42)
        let waiting = makeSnapshot(status: .waiting, phaseSince: t0, startedAt: t0.addingTimeInterval(-600), lastActivityAt: t0)
        XCTAssertEqual(waiting.liveElapsed(now: t0.addingTimeInterval(90)), 90)
        XCTAssertEqual(waiting.duration(now: t0.addingTimeInterval(90)), 690)
    }
}

final class NotificationEngineTests: XCTestCase {
    private let t0 = date("2026-12-09T15:00:00Z")
    private let rules = NotificationRules()

    private func at(_ seconds: TimeInterval) -> Date { t0.addingTimeInterval(seconds) }

    func testNothingBeforeArming() {
        var engine = NotificationEngine()
        let intents = engine.evaluate([makeSnapshot(status: .waiting, phaseSince: at(-3600))], now: t0, rules: rules)
        XCTAssertTrue(intents.isEmpty)
    }

    func testNoBurstForStateThatExistedAtLaunch() {
        var engine = NotificationEngine()
        let sessions = [
            makeSnapshot(id: "claude:a", status: .waiting, phaseSince: at(-3600)),
            makeSnapshot(id: "claude:b", status: .done, finishReason: .processExited),
            makeSnapshot(id: "claude:c", status: .errored, finishReason: .error),
        ]
        engine.arm(with: sessions, now: t0, rules: rules)
        XCTAssertTrue(engine.evaluate(sessions, now: at(1), rules: rules).isEmpty)
        XCTAssertTrue(engine.evaluate(sessions, now: at(600), rules: rules).isEmpty)
    }

    func testWaitingMoreThanThreeMinutesNotifiesOnce() {
        var engine = NotificationEngine()
        engine.arm(with: [], now: t0, rules: rules)
        XCTAssertTrue(engine.evaluate([makeSnapshot(status: .working, startedAt: t0)], now: at(1), rules: rules).isEmpty)

        let waiting = makeSnapshot(status: .waiting, phaseSince: at(10), startedAt: t0, statusDetail: "Needs approval")
        XCTAssertTrue(engine.evaluate([waiting], now: at(11), rules: rules).isEmpty)
        XCTAssertTrue(engine.evaluate([waiting], now: at(189), rules: rules).isEmpty, "179 seconds is not enough")

        let intents = engine.evaluate([waiting], now: at(191), rules: rules)
        XCTAssertEqual(intents.map(\.kind), [.waitingForInput])
        XCTAssertEqual(intents.first?.title, "weather-app is waiting for you")
        XCTAssertEqual(intents.first?.body, "Claude Code has waited 3m 1s (needs approval).")

        XCTAssertTrue(engine.evaluate([waiting], now: at(400), rules: rules).isEmpty, "one reminder per wait")

        // Working again, then a new wait: a new reminder.
        XCTAssertTrue(engine.evaluate([makeSnapshot(status: .working)], now: at(500), rules: rules).isEmpty)
        let again = makeSnapshot(status: .waiting, phaseSince: at(510))
        XCTAssertTrue(engine.evaluate([again], now: at(511), rules: rules).isEmpty)
        XCTAssertEqual(engine.evaluate([again], now: at(700), rules: rules).map(\.kind), [.waitingForInput])
    }

    func testCustomThreshold() {
        var engine = NotificationEngine()
        var custom = rules
        custom.waitingThreshold = 600
        engine.arm(with: [], now: t0, rules: custom)
        let waiting = makeSnapshot(status: .waiting, phaseSince: t0)
        XCTAssertTrue(engine.evaluate([waiting], now: at(300), rules: custom).isEmpty)
        XCTAssertEqual(engine.evaluate([waiting], now: at(601), rules: custom).count, 1)
    }

    func testFinishNotifiesOnlyForRealEndings() {
        var engine = NotificationEngine()
        engine.arm(with: [], now: t0, rules: rules)
        let ids = ["claude:exit", "claude:error", "claude:idle"]
        _ = engine.evaluate(ids.map { makeSnapshot(id: $0, status: .working, startedAt: t0) }, now: at(1), rules: rules)

        let ended = [
            makeSnapshot(id: "claude:exit", status: .done, finishReason: .processExited, startedAt: t0, lastActivityAt: at(250), cost: 4.21),
            makeSnapshot(id: "claude:error", status: .errored, finishReason: .error, startedAt: t0, lastActivityAt: at(30), lastError: "API Error: 529 Overloaded"),
            makeSnapshot(id: "claude:idle", status: .done, finishReason: .idleTimeout, startedAt: t0),
        ]
        let intents = engine.evaluate(ended, now: at(260), rules: rules)
        XCTAssertEqual(Set(intents.map(\.sessionID)), ["claude:exit", "claude:error"], "an idle timeout is a guess, so it never notifies")
        let exit = intents.first { $0.sessionID == "claude:exit" }!
        XCTAssertEqual(exit.kind, .sessionFinished)
        XCTAssertEqual(exit.title, "weather-app finished")
        XCTAssertEqual(exit.body, "Claude Code · 4m 10s · $4.21")
        let error = intents.first { $0.sessionID == "claude:error" }!
        XCTAssertEqual(error.title, "weather-app stopped with an error")
        XCTAssertTrue(error.body.hasPrefix("API Error: 529 Overloaded\n"))

        XCTAssertTrue(engine.evaluate(ended, now: at(300), rules: rules).isEmpty, "each finish notifies once")
    }

    func testMuteDropsNotifications() {
        var engine = NotificationEngine()
        var muted = rules
        muted.muteForOneHour(from: t0)
        XCTAssertTrue(muted.isMuted(at: at(3599)))
        XCTAssertFalse(muted.isMuted(at: at(3600)))

        engine.arm(with: [], now: t0, rules: muted)
        _ = engine.evaluate([makeSnapshot(status: .working)], now: at(1), rules: muted)
        let waiting = makeSnapshot(status: .waiting, phaseSince: at(2))
        XCTAssertTrue(engine.evaluate([waiting], now: at(200), rules: muted).isEmpty, "muted")
        XCTAssertTrue(engine.evaluate([waiting], now: at(3700), rules: muted).isEmpty, "dropped, not queued for later")

        let done = makeSnapshot(status: .done, finishReason: .processExited)
        XCTAssertEqual(engine.evaluate([done], now: at(3800), rules: muted).count, 1, "after the hour, new events notify again")

        muted.muteForOneHour(from: at(3900))
        muted.unmute()
        XCTAssertFalse(muted.isMuted(at: at(3901)))
    }

    func testRulesCanTurnKindsOff() {
        var engine = NotificationEngine()
        let quiet = NotificationRules(notifyOnFinish: false, notifyOnWaiting: false)
        engine.arm(with: [], now: t0, rules: quiet)
        _ = engine.evaluate([makeSnapshot(status: .working)], now: at(1), rules: quiet)
        XCTAssertTrue(engine.evaluate([makeSnapshot(status: .waiting, phaseSince: at(1))], now: at(500), rules: quiet).isEmpty)
        XCTAssertTrue(engine.evaluate([makeSnapshot(status: .done, finishReason: .processExited)], now: at(600), rules: quiet).isEmpty)
    }

    func testSubagentsNeverNotify() {
        var engine = NotificationEngine()
        engine.arm(with: [], now: t0, rules: rules)
        _ = engine.evaluate([makeSnapshot(status: .working, isSubagent: true)], now: at(1), rules: rules)
        XCTAssertTrue(engine.evaluate([makeSnapshot(status: .done, finishReason: .processExited, isSubagent: true)], now: at(5), rules: rules).isEmpty)
    }

    func testRecordingSink() {
        let sink = RecordingNotificationSink()
        sink.deliver(NotificationIntent(kind: .sessionFinished, sessionID: "a", title: "t", body: "b", date: t0))
        XCTAssertEqual(sink.delivered.count, 1)
    }
}
