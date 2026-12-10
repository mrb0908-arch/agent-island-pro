import Foundation

/// Token counts for one or more model calls.
///
/// `input` is input that was neither written to nor read from a prompt cache.
/// `output` includes reasoning/thinking tokens; `reasoning` is the informational subset.
public struct TokenUsage: Codable, Hashable, Sendable {
    public var input: Int
    public var output: Int
    public var cacheWrite5m: Int
    public var cacheWrite1h: Int
    public var cacheRead: Int
    public var reasoning: Int
    public var webSearches: Int

    public init(
        input: Int = 0,
        output: Int = 0,
        cacheWrite5m: Int = 0,
        cacheWrite1h: Int = 0,
        cacheRead: Int = 0,
        reasoning: Int = 0,
        webSearches: Int = 0
    ) {
        self.input = input
        self.output = output
        self.cacheWrite5m = cacheWrite5m
        self.cacheWrite1h = cacheWrite1h
        self.cacheRead = cacheRead
        self.reasoning = reasoning
        self.webSearches = webSearches
    }

    public static let zero = TokenUsage()

    public var cacheWrite: Int { cacheWrite5m + cacheWrite1h }

    /// Every token that was billed.
    public var total: Int { input + output + cacheWrite5m + cacheWrite1h + cacheRead }

    /// Size of the prompt sent with a request (used for long-context price tiers).
    public var promptTokens: Int { input + cacheWrite5m + cacheWrite1h + cacheRead }

    public var isZero: Bool { total == 0 && webSearches == 0 }

    public static func + (lhs: TokenUsage, rhs: TokenUsage) -> TokenUsage {
        TokenUsage(
            input: lhs.input + rhs.input,
            output: lhs.output + rhs.output,
            cacheWrite5m: lhs.cacheWrite5m + rhs.cacheWrite5m,
            cacheWrite1h: lhs.cacheWrite1h + rhs.cacheWrite1h,
            cacheRead: lhs.cacheRead + rhs.cacheRead,
            reasoning: lhs.reasoning + rhs.reasoning,
            webSearches: lhs.webSearches + rhs.webSearches
        )
    }

    /// Subtraction clamps every field at zero.
    public static func - (lhs: TokenUsage, rhs: TokenUsage) -> TokenUsage {
        TokenUsage(
            input: max(0, lhs.input - rhs.input),
            output: max(0, lhs.output - rhs.output),
            cacheWrite5m: max(0, lhs.cacheWrite5m - rhs.cacheWrite5m),
            cacheWrite1h: max(0, lhs.cacheWrite1h - rhs.cacheWrite1h),
            cacheRead: max(0, lhs.cacheRead - rhs.cacheRead),
            reasoning: max(0, lhs.reasoning - rhs.reasoning),
            webSearches: max(0, lhs.webSearches - rhs.webSearches)
        )
    }

    public static func += (lhs: inout TokenUsage, rhs: TokenUsage) { lhs = lhs + rhs }
    public static func -= (lhs: inout TokenUsage, rhs: TokenUsage) { lhs = lhs - rhs }
}

/// Price tier a request was billed at.
public enum PriceTier: String, Codable, Sendable, CaseIterable {
    case standard
    /// Fast/priority output mode.
    case fast
    /// Prompt above the model's long-context threshold.
    case long
    /// Both fast mode and a long prompt.
    case fastLong
}

/// Token usage bucketed by model, local calendar day and price tier.
///
/// Keeping tokens (not dollars) means costs can be recomputed instantly
/// whenever the pricing table is edited, without re-reading any log.
public struct UsageLedger: Codable, Hashable, Sendable {
    public private(set) var buckets: [String: TokenUsage]

    public init() { buckets = [:] }

    public static func key(model: String, day: String, tier: PriceTier) -> String {
        "\(model)|\(day)|\(tier.rawValue)"
    }

    /// Splits from the right, so a model name containing "|" still parses.
    public static func parseKey(_ key: String) -> (model: String, day: String, tier: PriceTier)? {
        guard let tierBar = key.lastIndex(of: "|"),
              let dayBar = key[..<tierBar].lastIndex(of: "|"),
              let tier = PriceTier(rawValue: String(key[key.index(after: tierBar)...]))
        else { return nil }
        return (String(key[..<dayBar]), String(key[key.index(after: dayBar)..<tierBar]), tier)
    }

    public var isEmpty: Bool { buckets.isEmpty }

    public mutating func add(_ usage: TokenUsage, model: String, day: String, tier: PriceTier) {
        guard !usage.isZero else { return }
        buckets[Self.key(model: model, day: day, tier: tier), default: .zero] += usage
    }

    public mutating func subtract(_ usage: TokenUsage, model: String, day: String, tier: PriceTier) {
        let key = Self.key(model: model, day: day, tier: tier)
        guard let existing = buckets[key] else { return }
        let remaining = existing - usage
        buckets[key] = remaining.isZero ? nil : remaining
    }

    public mutating func merge(_ other: UsageLedger) {
        for (key, usage) in other.buckets {
            buckets[key, default: .zero] += usage
        }
    }

    public var total: TokenUsage {
        buckets.values.reduce(.zero, +)
    }

    /// Models in this ledger, heaviest first.
    public var models: [String] {
        var totals: [String: Int] = [:]
        for (key, usage) in buckets {
            if let parsed = Self.parseKey(key) { totals[parsed.model, default: 0] += usage.total }
        }
        return totals.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }.map(\.key)
    }

    public func entries() -> [(model: String, day: String, tier: PriceTier, usage: TokenUsage)] {
        buckets.compactMap { key, usage in
            guard let parsed = Self.parseKey(key) else { return nil }
            return (parsed.model, parsed.day, parsed.tier, usage)
        }
    }
}
