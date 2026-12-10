import AgentIslandKit
import Foundation

/// Made-up sessions for screenshots. No real projects or prompts.
enum DemoData {
    struct Spec {
        var id: String
        var agent: AgentKind
        var project: String
        var title: String
        var status: SessionStatus
        var detail: String?
        var model: String
        var startedMinutesAgo: Double
        var lastActivityMinutesAgo: Double
        var phaseMinutesAgo: Double
        var cost: Double
        var tokens: TokenUsage
        var branch: String?
        var subagents = 0
        var files: [FileChange] = []
        var prompt: String
        var lastMessage: String?
    }

    static let specs: [Spec] = [
        Spec(id: "8c1f2a90-4b7e-4f1a-9a2b-1c3d5e7f9a01", agent: .claude, project: "weather-app", title: "Fix the flaky login test", status: .waiting, detail: "Needs approval: Edit", model: "claude-opus-5-5", startedMinutesAgo: 22, lastActivityMinutesAgo: 1.5, phaseMinutesAgo: 1.5, cost: 2.84, tokens: TokenUsage(input: 4_210, output: 38_900, cacheWrite5m: 182_000, cacheRead: 2_410_000), branch: "fix/login-race", subagents: 2, prompt: "Fix the flaky login test"),
        Spec(id: "2d4e6f80-1a3b-4c5d-8e9f-0a1b2c3d4e02", agent: .codex, project: "api-server", title: "Add rate limiting to /login", status: .working, detail: "Running a command", model: "gpt-5.5", startedMinutesAgo: 9, lastActivityMinutesAgo: 0.1, phaseMinutesAgo: 4.2, cost: 1.12, tokens: TokenUsage(input: 61_000, output: 9_800, cacheRead: 420_000), branch: "feature/rate-limit", prompt: "Add rate limiting to the /login endpoint"),
        Spec(id: "5b7c9d10-2e4f-4a6b-9c8d-7e6f5a4b3c03", agent: .claude, project: "marketing-site", title: "Make the hero section responsive", status: .working, detail: "Writing", model: "claude-sonnet-5-5", startedMinutesAgo: 6, lastActivityMinutesAgo: 0.05, phaseMinutesAgo: 1.1, cost: 0.41, tokens: TokenUsage(input: 2_100, output: 12_400, cacheWrite5m: 64_000, cacheRead: 880_000), branch: "main", prompt: "Make the hero section responsive"),
        Spec(id: "9e8d7c60-5b4a-4f3e-8d2c-1b0a9f8e7d04", agent: .gemini, project: "data-pipeline", title: "Speed up the nightly import", status: .done, detail: "Agent exited", model: "gemini-3.1-pro", startedMinutesAgo: 48, lastActivityMinutesAgo: 12, phaseMinutesAgo: 12, cost: 0.96, tokens: TokenUsage(input: 140_000, output: 18_000, cacheRead: 610_000), branch: "perf/import", prompt: "Speed up the nightly import job"),
        Spec(id: "4a3b2c10-9d8e-4f7a-8b6c-5d4e3f2a1b05", agent: .claude, project: "ios-checkout", title: "Apple Pay sheet crashes on iPad", status: .errored, detail: "API Error: 529 Overloaded", model: "claude-opus-5-5", startedMinutesAgo: 31, lastActivityMinutesAgo: 17, phaseMinutesAgo: 17, cost: 1.73, tokens: TokenUsage(input: 3_300, output: 21_000, cacheWrite5m: 95_000, cacheRead: 1_200_000), branch: "bug/ipad-pay", prompt: "The Apple Pay sheet crashes on iPad"),
        Spec(id: "7f6e5d40-3c2b-4a1f-9e8d-7c6b5a4f3e06", agent: .claude, project: "docs", title: "Rewrite the getting-started guide", status: .done, detail: "Agent exited", model: "claude-sonnet-5-5", startedMinutesAgo: 95, lastActivityMinutesAgo: 70, phaseMinutesAgo: 70, cost: 0.58, tokens: TokenUsage(input: 1_800, output: 16_500, cacheWrite5m: 41_000, cacheRead: 530_000), branch: "docs/guide", prompt: "Rewrite the getting-started guide for new users"),
    ]

    /// Demo sessions at `now`: the six current ones, plus older finished
    /// sessions that give the history and the cost chart 30 days of data.
    static func sessions(now: Date, summaryFolder: URL? = nil) -> [SessionSnapshot] {
        var result: [SessionSnapshot] = []
        for (index, spec) in specs.enumerated() {
            let started = now.addingTimeInterval(-spec.startedMinutesAgo * 60)
            let last = now.addingTimeInterval(-spec.lastActivityMinutesAgo * 60)
            let files = spec.files.isEmpty ? demoFiles(agent: spec.agent, project: spec.project) : spec.files
            var snapshot = SessionSnapshot(
                id: "\(spec.agent.rawValue):\(spec.id)", agent: spec.agent, sessionId: spec.id,
                projectName: spec.project, projectPath: "/Users/demo/Projects/\(spec.project)", title: spec.title,
                status: spec.status, statusDetail: spec.detail,
                finishReason: spec.status == .done ? .processExited : (spec.status == .errored ? .error : nil),
                liveness: spec.status.isActive ? .alive : .dead, processID: spec.status.isActive ? Int32(41_000 + index) : nil,
                startedAt: started, lastActivityAt: last, turnStartedAt: now.addingTimeInterval(-spec.phaseMinutesAgo * 60),
                phaseSince: now.addingTimeInterval(-spec.phaseMinutesAgo * 60), finishedAt: spec.status.isFinished ? last : nil,
                model: spec.model, models: [spec.model], usage: spec.tokens, cost: spec.cost, costByDay: [LogTime.dayKey(now): spec.cost],
                costByModel: [spec.model: spec.cost], unpricedModels: [], usesEstimatedPrices: spec.agent == .gemini,
                turnCount: 3 + index, toolCounts: ["Bash": 6 + index, "Edit": 4, "Read": 9], filesChanged: files,
                firstPrompt: spec.prompt, lastMessage: spec.lastMessage ?? "Done. The change is in place and the tests pass.",
                lastError: spec.status == .errored ? spec.detail : nil, gitBranch: spec.branch, isSubagent: false,
                parentSessionId: nil, subagentCount: spec.subagents, summaryPath: nil, sourcePath: "/Users/demo/.claude/projects/demo/\(spec.id).jsonl"
            )
            if let summaryFolder, spec.status.isFinished,
               let url = try? SummaryWriter(directory: summaryFolder).write(snapshot, now: now) {
                snapshot = snapshot.withSummaryPath(url.path)
            }
            result.append(snapshot)
        }
        return result + history(now: now)
    }

    /// How the daily spend splits across agents in the demo history.
    static let historyShares: [(agent: AgentKind, share: Double)] = [(.claude, 0.6), (.codex, 0.28), (.gemini, 0.12)]

    private static let historyTasks: [AgentKind: [(project: String, title: String)]] = [
        .claude: [
            ("weather-app", "Add hourly forecast cards"), ("marketing-site", "Fix the pricing page on mobile"),
            ("ios-checkout", "Support saved cards"), ("docs", "Document the sync API"),
            ("design-system", "Add a compact button size"), ("weather-app", "Cache radar tiles on disk"),
            ("marketing-site", "Add a changelog page"),
        ],
        .codex: [
            ("api-server", "Add pagination to /orders"), ("billing-service", "Retry failed webhooks"),
            ("api-server", "Log slow database queries"), ("cli-tools", "Add a --json flag to status"),
        ],
        .gemini: [
            ("data-pipeline", "Deduplicate the customer import"), ("analytics", "Build the weekly retention query"),
            ("data-pipeline", "Backfill missing events"),
        ],
    ]

    /// One finished session per agent per day for the 29 days before `now`.
    static func history(now: Date) -> [SessionSnapshot] {
        let calendar = Calendar.current
        let daily = dailyHistory(now: now)
        var result: [SessionSnapshot] = []
        var counter = 0
        for offset in 1..<30 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: calendar.startOfDay(for: now)),
                  let total = daily[LogTime.dayKey(day)]
            else { continue }
            for (agentIndex, entry) in historyShares.enumerated() {
                let wobble = 1 + 0.3 * sin(Double(offset) * 0.9 + Double(agentIndex) * 1.7)
                let cost = (total * entry.share * wobble * 100).rounded() / 100
                guard cost > 0, let tasks = historyTasks[entry.agent], !tasks.isEmpty else { continue }
                counter += 1
                let task = tasks[(offset + agentIndex) % tasks.count]
                let startMinutes = 9 * 60 + ((offset * 97 + agentIndex * 151) % (8 * 60))
                let started = day.addingTimeInterval(Double(startMinutes) * 60)
                let ended = started.addingTimeInterval(Double(18 + (offset * 13 + agentIndex * 7) % 70) * 60)
                let model: String
                switch entry.agent {
                case .claude: model = offset % 3 == 0 ? "claude-sonnet-5-5" : "claude-opus-5-5"
                case .codex: model = "gpt-5.5"
                case .gemini: model = "gemini-3.1-pro"
                }
                let errored = counter % 13 == 0
                let id = demoID(counter)
                let usage = TokenUsage(
                    input: Int(cost * 2_400), output: Int(cost * 8_800),
                    cacheWrite5m: entry.agent == .claude ? Int(cost * 26_000) : 0,
                    cacheRead: Int(cost * 310_000)
                )
                let logFolder: String
                switch entry.agent {
                case .claude: logFolder = ".claude/projects/demo"
                case .codex: logFolder = ".codex/sessions"
                case .gemini: logFolder = ".gemini/tmp"
                }
                result.append(SessionSnapshot(
                    id: "\(entry.agent.rawValue):\(id)", agent: entry.agent, sessionId: id,
                    projectName: task.project, projectPath: "/Users/demo/Projects/\(task.project)", title: task.title,
                    status: errored ? .errored : .done, statusDetail: errored ? "API Error: 529 Overloaded" : "Agent exited",
                    finishReason: errored ? .error : .processExited, liveness: .dead, processID: nil,
                    startedAt: started, lastActivityAt: ended, turnStartedAt: ended, phaseSince: ended, finishedAt: ended,
                    model: model, models: [model], usage: usage, cost: cost, costByDay: [LogTime.dayKey(day): cost],
                    costByModel: [model: cost], unpricedModels: [], usesEstimatedPrices: entry.agent == .gemini,
                    turnCount: 2 + offset % 6, toolCounts: ["Bash": 3 + offset % 9, "Edit": 2 + offset % 4, "Read": 5 + offset % 7],
                    filesChanged: demoFiles(agent: entry.agent, project: task.project),
                    firstPrompt: task.title, lastMessage: "Done. The change is in place and the tests pass.",
                    lastError: errored ? "API Error: 529 Overloaded" : nil, gitBranch: "main", isSubagent: false,
                    parentSessionId: nil, subagentCount: 0, summaryPath: nil,
                    sourcePath: "/Users/demo/\(logFolder)/\(id).jsonl"
                ))
            }
        }
        return result
    }

    /// A UUID-shaped id that is the same on every run.
    private static func demoID(_ n: Int) -> String {
        var x = UInt64(n) &* 0x9E37_79B9_7F4A_7C15
        func next() -> UInt64 {
            x = x &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return x
        }
        let hex = Array(String(format: "%016llx%016llx", next(), next()))
        return "\(String(hex[0..<8]))-\(String(hex[8..<12]))-4\(String(hex[13..<16]))-a\(String(hex[17..<20]))-\(String(hex[20..<32]))"
    }

    private static func demoFiles(agent: AgentKind, project: String) -> [FileChange] {
        let base = "/Users/demo/Projects/\(project)/"
        switch agent {
        case .claude: return [FileChange(path: base + "Sources/App/LoginView.swift", kind: .edited, edits: 3), FileChange(path: base + "Tests/LoginTests.swift", kind: .edited), FileChange(path: base + "Tests/Helpers/TestClock.swift", kind: .created)]
        case .codex: return [FileChange(path: base + "src/routes/login.ts", kind: .edited), FileChange(path: base + "src/middleware/rateLimit.ts", kind: .created)]
        case .gemini: return [FileChange(path: base + "jobs/import.py", kind: .edited, edits: 2)]
        }
    }

    /// A believable 30-day spend pattern (deterministic).
    static func dailyHistory(now: Date) -> [String: Double] {
        let calendar = Calendar.current
        var result: [String: Double] = [:]
        for offset in 1..<30 {
            guard let day = calendar.date(byAdding: .day, value: -offset, to: now) else { continue }
            let weekday = calendar.component(.weekday, from: day)
            let weekend = weekday == 1 || weekday == 7
            let wave = 1 + 0.45 * sin(Double(offset) / 2.3)
            let base = weekend ? 1.6 : 6.8
            result[LogTime.dayKey(day)] = (base * wave * 100).rounded() / 100
        }
        return result
    }
}

extension SessionSnapshot {
    func withSummaryPath(_ path: String?) -> SessionSnapshot {
        SessionSnapshot(
            id: id, agent: agent, sessionId: sessionId, projectName: projectName, projectPath: projectPath,
            title: title, status: status, statusDetail: statusDetail, finishReason: finishReason,
            liveness: liveness, processID: processID, startedAt: startedAt, lastActivityAt: lastActivityAt,
            turnStartedAt: turnStartedAt, phaseSince: phaseSince, finishedAt: finishedAt, model: model, models: models,
            usage: usage, cost: cost, costByDay: costByDay, costByModel: costByModel,
            unpricedModels: unpricedModels, usesEstimatedPrices: usesEstimatedPrices, turnCount: turnCount, toolCounts: toolCounts,
            filesChanged: filesChanged, firstPrompt: firstPrompt, lastMessage: lastMessage, lastError: lastError,
            gitBranch: gitBranch, isSubagent: isSubagent, parentSessionId: parentSessionId, countedInParent: countedInParent,
            subagentCount: subagentCount, summaryPath: path, sourcePath: sourcePath
        )
    }
}
