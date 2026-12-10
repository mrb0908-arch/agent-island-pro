import Foundation

/// Timing rules for deriving a session's status.
public struct StatusPolicy: Codable, Hashable, Sendable {
    /// A quick tool (edit, write, read…) pending this long is almost certainly waiting for approval.
    public var approvalWait: TimeInterval
    /// No log activity for this long while the model should be replying: treat as waiting.
    public var staleModelWait: TimeInterval
    /// Without process information, a quiet session counts as done after this long.
    public var idleTimeout: TimeInterval
    /// Grace period after the agent process exits before the session is called done.
    public var exitGrace: TimeInterval
    /// For prompt-only logs: how long after a prompt the session counts as working.
    public var promptOnlyWorkingWindow: TimeInterval

    public init(
        approvalWait: TimeInterval = 30,
        staleModelWait: TimeInterval = 20 * 60,
        idleTimeout: TimeInterval = 30 * 60,
        exitGrace: TimeInterval = 10,
        promptOnlyWorkingWindow: TimeInterval = 120
    ) {
        self.approvalWait = approvalWait
        self.staleModelWait = staleModelWait
        self.idleTimeout = idleTimeout
        self.exitGrace = exitGrace
        self.promptOnlyWorkingWindow = promptOnlyWorkingWindow
    }
}

/// The derived status of a session.
public struct DerivedStatus: Hashable, Sendable {
    public var status: SessionStatus
    public var detail: String?
    public var finishReason: FinishReason?

    public init(_ status: SessionStatus, _ detail: String? = nil, finishReason: FinishReason? = nil) {
        self.status = status
        self.detail = detail
        self.finishReason = finishReason
    }
}

/// Turns what the log says (phase), whether the process runs (liveness) and
/// the clock into one of the four statuses.
public enum StatusEngine {
    /// Tools that finish in well under a second once allowed.
    public static let quickTools: Set<String> = [
        "Edit", "MultiEdit", "Write", "NotebookEdit", "Read", "Glob", "Grep", "LS",
        "apply_patch", "write_file", "replace", "read_file",
    ]

    /// Tools whose whole purpose is to ask the user something.
    public static let askingTools: Set<String> = [
        "AskUserQuestion", "ExitPlanMode", "request_user_input", "request_user_input_async",
    ]

    public static func derive(_ record: SessionRecord, liveness: Liveness, now: Date, policy: StatusPolicy = StatusPolicy()) -> DerivedStatus {
        let lastActivity = record.lastActivityAt ?? record.startedAt ?? .distantPast
        let idle = now.timeIntervalSince(lastActivity)

        if record.phase == .apiError {
            return DerivedStatus(.errored, record.lastErrorText ?? "Stopped on an error", finishReason: .error)
        }

        switch liveness {
        case .dead:
            if idle >= policy.exitGrace {
                return DerivedStatus(.done, "Agent exited", finishReason: .processExited)
            }
        case .unknown:
            if idle >= policy.idleTimeout {
                return DerivedStatus(.done, nil, finishReason: .idleTimeout)
            }
        case .alive:
            break
        }

        if !record.hasCompletionSignals {
            // Prompt-only logs: activity is all we know.
            if idle < policy.promptOnlyWorkingWindow { return DerivedStatus(.working, "Working") }
            return DerivedStatus(.waiting, nil)
        }

        switch record.phase {
        case .turnEnded:
            return DerivedStatus(.waiting, nil)
        case .interrupted:
            return DerivedStatus(.waiting, "Interrupted")
        case .askingUser:
            let tool = record.pendingTools.last { askingTools.contains($0.name) }?.name
            switch tool {
            case "ExitPlanMode"?: return DerivedStatus(.waiting, "Plan ready for review")
            case "AskUserQuestion"?, "request_user_input"?, "request_user_input_async"?:
                return DerivedStatus(.waiting, "Asked you a question")
            default:
                return DerivedStatus(.waiting, "Needs approval")
            }
        case .toolRunning:
            if let tool = record.pendingTools.last {
                let since = tool.since ?? record.phaseSince ?? lastActivity
                if quickTools.contains(tool.name), now.timeIntervalSince(since) >= policy.approvalWait {
                    return DerivedStatus(.waiting, "Needs approval: \(tool.name)")
                }
                return DerivedStatus(.working, "Running \(displayName(forTool: tool.name))")
            }
            return DerivedStatus(.working, "Running a tool")
        case .awaitingModel, .streaming:
            if idle >= policy.staleModelWait {
                return DerivedStatus(.waiting, "No activity for a while")
            }
            return DerivedStatus(.working, record.phase == .streaming ? "Writing" : "Thinking")
        case .unknown:
            return idle < policy.promptOnlyWorkingWindow ? DerivedStatus(.working, nil) : DerivedStatus(.waiting, nil)
        case .apiError:
            return DerivedStatus(.errored, record.lastErrorText, finishReason: .error)
        }
    }

    /// Short, readable tool names for status lines.
    public static func displayName(forTool name: String) -> String {
        if name.hasPrefix("mcp__") {
            // mcp__server__tool_name -> "tool name"
            let tool = name.components(separatedBy: "__").last ?? name
            return tool.replacingOccurrences(of: "_", with: " ")
        }
        switch name {
        case "exec", "shell", "Bash", "local_shell_call": return "a command"
        case "apply_patch": return "a patch"
        case "Task", "Agent": return "a sub-agent"
        case "WebFetch", "WebSearch", "web_search": return "a web lookup"
        default: return name
        }
    }
}
