import Foundation

/// The four states a session can be in.
public enum SessionStatus: String, Codable, CaseIterable, Sendable {
    case working
    case waiting
    case done
    case errored

    /// Working or waiting: the agent is still around.
    public var isActive: Bool { self == .working || self == .waiting }

    /// Done or errored: the session is over.
    public var isFinished: Bool { self == .done || self == .errored }

    public var label: String {
        switch self {
        case .working: return "Working"
        case .waiting: return "Waiting for input"
        case .done: return "Done"
        case .errored: return "Errored"
        }
    }

    public var shortLabel: String {
        switch self {
        case .working: return "Working"
        case .waiting: return "Waiting"
        case .done: return "Done"
        case .errored: return "Error"
        }
    }

    /// Sessions that need you sort first.
    public var sortRank: Int {
        switch self {
        case .waiting: return 0
        case .working: return 1
        case .errored: return 2
        case .done: return 3
        }
    }
}

/// Whether the agent process behind a session is running.
public enum Liveness: String, Codable, Sendable {
    /// A matching agent process is running.
    case alive
    /// The process that was running this session has exited.
    case dead
    /// No reliable process information (for example a shared app-server process).
    case unknown
}

/// Why a session counts as finished.
public enum FinishReason: String, Codable, Sendable {
    /// The agent process exited.
    case processExited
    /// The agent reported an error that stopped the session.
    case error
    /// Nothing happened for a long time and no process could be tied to the session.
    case idleTimeout
}
