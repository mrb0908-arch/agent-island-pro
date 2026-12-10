import Foundation

/// The only two notifications Agent Island ever sends.
public enum NotificationKind: String, Codable, Sendable, CaseIterable {
    case sessionFinished
    case waitingForInput
}

/// A notification the engine decided to send.
public struct NotificationIntent: Codable, Hashable, Sendable, Identifiable {
    public let kind: NotificationKind
    public let sessionID: String
    public let title: String
    public let body: String
    public let date: Date

    public var id: String { "\(kind.rawValue)|\(sessionID)|\(Int(date.timeIntervalSince1970))" }

    public init(kind: NotificationKind, sessionID: String, title: String, body: String, date: Date) {
        self.kind = kind
        self.sessionID = sessionID
        self.title = title
        self.body = body
        self.date = date
    }
}

/// User-editable notification settings.
public struct NotificationRules: Codable, Hashable, Sendable {
    public var notifyOnFinish: Bool
    public var notifyOnWaiting: Bool
    /// Seconds a session must wait for input before a reminder is sent.
    public var waitingThreshold: TimeInterval
    public var mutedUntil: Date?

    public init(notifyOnFinish: Bool = true, notifyOnWaiting: Bool = true, waitingThreshold: TimeInterval = 180, mutedUntil: Date? = nil) {
        self.notifyOnFinish = notifyOnFinish
        self.notifyOnWaiting = notifyOnWaiting
        self.waitingThreshold = waitingThreshold
        self.mutedUntil = mutedUntil
    }

    public func isMuted(at now: Date) -> Bool {
        guard let mutedUntil else { return false }
        return now < mutedUntil
    }

    public mutating func muteForOneHour(from now: Date) {
        mutedUntil = now.addingTimeInterval(3600)
    }

    public mutating func unmute() {
        mutedUntil = nil
    }
}

/// Something that can show a notification (the system, or a test recorder).
public protocol NotificationSink: AnyObject {
    func deliver(_ intent: NotificationIntent)
}

/// Collects notifications instead of showing them. Used in tests and test mode.
public final class RecordingNotificationSink: NotificationSink, @unchecked Sendable {
    private let lock = NSLock()
    private var storage: [NotificationIntent] = []

    public init() {}

    public func deliver(_ intent: NotificationIntent) {
        lock.lock()
        storage.append(intent)
        lock.unlock()
    }

    public var delivered: [NotificationIntent] {
        lock.lock()
        defer { lock.unlock() }
        return storage
    }
}

/// Decides when to notify. Pure logic: feed it snapshots and the time.
///
/// Rules:
/// - Only two kinds: a session finished (its process exited or it stopped on an
///   error), or a session has waited for input longer than the threshold.
/// - Nothing fires for what was already true when the app started (`arm`).
/// - Each waiting stretch notifies at most once; each finish notifies once.
/// - While muted, notifications are dropped, not queued.
/// - Sub-agents never notify; their parent session does.
public struct NotificationEngine: Sendable {
    struct Track: Sendable {
        var status: SessionStatus
        var waitingSince: Date?
        var waitingNotified: Bool
    }

    private var tracks: [String: Track] = [:]
    public private(set) var isArmed = false

    public init() {}

    /// Records the current state of every session without notifying.
    public mutating func arm(with sessions: [SessionSnapshot], now: Date, rules: NotificationRules) {
        for session in sessions where !session.isSubagent {
            var track = Track(status: session.status, waitingSince: nil, waitingNotified: false)
            if session.status == .waiting {
                let since = session.phaseSince ?? now
                track.waitingSince = since
                track.waitingNotified = now.timeIntervalSince(since) >= rules.waitingThreshold
            }
            tracks[session.id] = track
        }
        isArmed = true
    }

    public mutating func evaluate(_ sessions: [SessionSnapshot], now: Date, rules: NotificationRules) -> [NotificationIntent] {
        guard isArmed else { return [] }
        let muted = rules.isMuted(at: now)
        var intents: [NotificationIntent] = []

        for session in sessions where !session.isSubagent {
            let previous = tracks[session.id]
            var track = previous ?? Track(status: session.status, waitingSince: nil, waitingNotified: false)

            if let previous, previous.status.isActive, session.status.isFinished,
               session.finishReason == .processExited || session.finishReason == .error {
                if rules.notifyOnFinish && !muted {
                    intents.append(Self.finishedIntent(for: session, now: now))
                }
            }

            if session.status == .waiting {
                if previous?.status != .waiting || track.waitingSince == nil {
                    track.waitingSince = session.phaseSince.map { min($0, now) } ?? now
                    track.waitingNotified = false
                }
                if !track.waitingNotified, let since = track.waitingSince,
                   now.timeIntervalSince(since) >= rules.waitingThreshold {
                    track.waitingNotified = true
                    if rules.notifyOnWaiting && !muted {
                        intents.append(Self.waitingIntent(for: session, waited: now.timeIntervalSince(since), now: now))
                    }
                }
            } else {
                track.waitingSince = nil
                track.waitingNotified = false
            }

            track.status = session.status
            tracks[session.id] = track
        }
        return intents
    }

    static func finishedIntent(for session: SessionSnapshot, now: Date) -> NotificationIntent {
        let title: String
        var details: [String] = []
        if session.status == .errored {
            title = "\(session.projectName) stopped with an error"
            if let error = session.lastError { details.append(error.clipped(90)) }
        } else {
            title = "\(session.projectName) finished"
        }
        details.append("\(session.agent.displayName) · \(Format.duration(session.duration(now: now))) · \(Format.cost(session.cost))")
        return NotificationIntent(kind: .sessionFinished, sessionID: session.id, title: title, body: details.joined(separator: "\n"), date: now)
    }

    static func waitingIntent(for session: SessionSnapshot, waited: TimeInterval, now: Date) -> NotificationIntent {
        let reason = session.statusDetail.map { " (\($0.lowercased()))" } ?? ""
        let title = "\(session.projectName) is waiting for you"
        let body = "\(session.agent.displayName) has waited \(Format.duration(waited))\(reason)."
        return NotificationIntent(kind: .waitingForInput, sessionID: session.id, title: title, body: body, date: now)
    }
}
