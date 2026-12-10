import Foundation

/// Prices that apply when a single request's prompt is larger than `thresholdTokens`.
public struct LongContextPrice: Codable, Hashable, Sendable {
    public var thresholdTokens: Int
    public var input: Double
    public var output: Double
    public var cacheWrite5m: Double
    public var cacheWrite1h: Double
    public var cacheRead: Double

    public init(thresholdTokens: Int, input: Double, output: Double, cacheWrite5m: Double, cacheWrite1h: Double, cacheRead: Double) {
        self.thresholdTokens = thresholdTokens
        self.input = input
        self.output = output
        self.cacheWrite5m = cacheWrite5m
        self.cacheWrite1h = cacheWrite1h
        self.cacheRead = cacheRead
    }
}

/// One row of the pricing table. All prices are US dollars per million tokens.
public struct ModelPrice: Codable, Hashable, Sendable, Identifiable {
    /// Canonical model id, also matched as a prefix ("claude-opus-5-5" matches "claude-opus-5-5-20260101").
    public var id: String
    public var displayName: String
    public var provider: String
    /// Other names or prefixes that use this price.
    public var matches: [String]
    public var input: Double
    public var output: Double
    public var cacheWrite5m: Double
    public var cacheWrite1h: Double
    public var cacheRead: Double
    /// Multiplier applied in fast mode (1 = no fast mode pricing).
    public var fastMultiplier: Double
    public var longContext: LongContextPrice?
    /// True when the price was not published by the provider at the time of writing.
    public var estimate: Bool
    public var note: String?

    public init(
        id: String, displayName: String, provider: String, matches: [String] = [],
        input: Double, output: Double, cacheWrite5m: Double, cacheWrite1h: Double, cacheRead: Double,
        fastMultiplier: Double = 1, longContext: LongContextPrice? = nil, estimate: Bool = false, note: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.provider = provider
        self.matches = matches
        self.input = input
        self.output = output
        self.cacheWrite5m = cacheWrite5m
        self.cacheWrite1h = cacheWrite1h
        self.cacheRead = cacheRead
        self.fastMultiplier = fastMultiplier
        self.longContext = longContext
        self.estimate = estimate
        self.note = note
    }

    enum CodingKeys: String, CodingKey {
        case id, displayName, provider, matches, input, output, cacheWrite5m, cacheWrite1h, cacheRead
        case fastMultiplier, longContext, estimate, note
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        displayName = try c.decodeIfPresent(String.self, forKey: .displayName) ?? id
        provider = try c.decodeIfPresent(String.self, forKey: .provider) ?? "other"
        matches = try c.decodeIfPresent([String].self, forKey: .matches) ?? []
        input = try c.decodeIfPresent(Double.self, forKey: .input) ?? 0
        output = try c.decodeIfPresent(Double.self, forKey: .output) ?? 0
        cacheWrite5m = try c.decodeIfPresent(Double.self, forKey: .cacheWrite5m) ?? input
        cacheWrite1h = try c.decodeIfPresent(Double.self, forKey: .cacheWrite1h) ?? cacheWrite5m
        cacheRead = try c.decodeIfPresent(Double.self, forKey: .cacheRead) ?? input
        fastMultiplier = try c.decodeIfPresent(Double.self, forKey: .fastMultiplier) ?? 1
        longContext = try c.decodeIfPresent(LongContextPrice.self, forKey: .longContext)
        estimate = try c.decodeIfPresent(Bool.self, forKey: .estimate) ?? false
        note = try c.decodeIfPresent(String.self, forKey: .note)
    }
}

/// The local pricing table (`pricing.json`).
public struct PricingTable: Codable, Hashable, Sendable {
    public var schemaVersion: Int
    public var updated: String
    public var currency: String
    /// Charge per web search request, in dollars.
    public var webSearchPerRequest: Double
    public var notes: String?
    public var models: [ModelPrice]

    public init(schemaVersion: Int = 1, updated: String, currency: String = "USD", webSearchPerRequest: Double = 0.01, notes: String? = nil, models: [ModelPrice]) {
        self.schemaVersion = schemaVersion
        self.updated = updated
        self.currency = currency
        self.webSearchPerRequest = webSearchPerRequest
        self.notes = notes
        self.models = models
    }

    enum CodingKeys: String, CodingKey {
        case schemaVersion, updated, currency, webSearchPerRequest, notes, models
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        updated = try c.decodeIfPresent(String.self, forKey: .updated) ?? ""
        currency = try c.decodeIfPresent(String.self, forKey: .currency) ?? "USD"
        webSearchPerRequest = try c.decodeIfPresent(Double.self, forKey: .webSearchPerRequest) ?? 0.01
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        models = try c.decodeIfPresent([ModelPrice].self, forKey: .models) ?? []
    }

    // MARK: - Matching

    /// Normalises a model string from a log: lowercases it and strips provider
    /// prefixes, context-size tags and date suffixes.
    public static func normalize(_ model: String) -> String {
        var s = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let bracket = s.firstIndex(of: "[") { s = String(s[..<bracket]) }
        if let at = s.firstIndex(of: "@") { s = String(s[..<at]) }
        for prefix in ["models/", "anthropic/", "openai/", "google/"] where s.hasPrefix(prefix) {
            s.removeFirst(prefix.count)
        }
        // Bedrock-style ids: us.anthropic.claude-...-v1:0
        if let range = s.range(of: "anthropic.") { s = String(s[range.upperBound...]) }
        if let colon = s.range(of: "-v1:") { s = String(s[..<colon.lowerBound]) }
        if s.hasSuffix("-latest") { s.removeLast("-latest".count) }
        // Trailing date: -20250514 or -2025-05-14
        let parts = s.split(separator: "-", omittingEmptySubsequences: false).map(String.init)
        if parts.count > 1, let last = parts.last, last.count == 8, last.allSatisfy(\.isNumber) {
            s = parts.dropLast().joined(separator: "-")
        } else if parts.count > 3 {
            let tail = parts.suffix(3)
            if tail.map(\.count) == [4, 2, 2], tail.allSatisfy({ $0.allSatisfy(\.isNumber) }) {
                s = parts.dropLast(3).joined(separator: "-")
            }
        }
        return s
    }

    private static let boundaries: Set<Character> = ["-", ".", ":", "_", "/"]

    /// Finds the price for a model: exact id or alias first, then the longest
    /// prefix that ends at a word boundary.
    public func price(for model: String) -> ModelPrice? {
        let name = Self.normalize(model)
        guard !name.isEmpty, name != "<synthetic>" else { return nil }
        for entry in models {
            if entry.id.lowercased() == name || entry.matches.contains(where: { $0.lowercased() == name }) {
                return entry
            }
        }
        var best: (entry: ModelPrice, length: Int)?
        for entry in models {
            for candidate in [entry.id] + entry.matches {
                let c = candidate.lowercased()
                guard !c.isEmpty, name.count > c.count, name.hasPrefix(c) else { continue }
                let next = name[name.index(name.startIndex, offsetBy: c.count)]
                guard Self.boundaries.contains(next) else { continue }
                if best == nil || c.count > best!.length { best = (entry, c.count) }
            }
        }
        return best?.entry
    }

    /// The tier a request falls into, given its prompt size and speed.
    public func tier(for model: String, promptTokens: Int, fast: Bool) -> PriceTier {
        var isLong = false
        if let long = price(for: model)?.longContext, promptTokens > long.thresholdTokens {
            isLong = true
        }
        switch (fast, isLong) {
        case (true, true): return .fastLong
        case (true, false): return .fast
        case (false, true): return .long
        case (false, false): return .standard
        }
    }

    // MARK: - Cost

    /// Dollar cost of `usage` for one model at one tier. Returns nil if the model has no price.
    public func cost(of usage: TokenUsage, model: String, tier: PriceTier = .standard) -> Double? {
        guard let price = price(for: model) else { return nil }
        return Self.cost(of: usage, price: price, tier: tier, webSearchPerRequest: webSearchPerRequest)
    }

    public static func cost(of usage: TokenUsage, price: ModelPrice, tier: PriceTier, webSearchPerRequest: Double) -> Double {
        var input = price.input, output = price.output
        var write5m = price.cacheWrite5m, write1h = price.cacheWrite1h, read = price.cacheRead
        if tier == .long || tier == .fastLong, let long = price.longContext {
            input = long.input
            output = long.output
            write5m = long.cacheWrite5m
            write1h = long.cacheWrite1h
            read = long.cacheRead
        }
        let multiplier = (tier == .fast || tier == .fastLong) ? max(price.fastMultiplier, 0) : 1
        let tokens = Double(usage.input) * input
            + Double(usage.output) * output
            + Double(usage.cacheWrite5m) * write5m
            + Double(usage.cacheWrite1h) * write1h
            + Double(usage.cacheRead) * read
        return tokens / 1_000_000 * multiplier + Double(usage.webSearches) * webSearchPerRequest
    }

    /// Prices a whole ledger.
    public func cost(of ledger: UsageLedger) -> CostBreakdown {
        var result = CostBreakdown()
        var resolved: [String: ModelPrice?] = [:]
        for entry in ledger.entries() {
            let price: ModelPrice?
            if let cached = resolved[entry.model] {
                price = cached
            } else {
                price = self.price(for: entry.model)
                resolved[entry.model] = price
            }
            guard let price else {
                if !entry.usage.isZero { result.unpricedModels.insert(entry.model) }
                continue
            }
            let dollars = Self.cost(of: entry.usage, price: price, tier: entry.tier, webSearchPerRequest: webSearchPerRequest)
            result.total += dollars
            result.byModel[entry.model, default: 0] += dollars
            result.byDay[entry.day, default: 0] += dollars
            if price.estimate { result.usesEstimates = true }
        }
        return result
    }
}

/// The result of pricing a ledger.
public struct CostBreakdown: Hashable, Sendable {
    public var total: Double = 0
    public var byModel: [String: Double] = [:]
    public var byDay: [String: Double] = [:]
    public var unpricedModels: Set<String> = []
    public var usesEstimates = false

    public init() {}

    public mutating func add(_ other: CostBreakdown) {
        total += other.total
        for (k, v) in other.byModel { byModel[k, default: 0] += v }
        for (k, v) in other.byDay { byDay[k, default: 0] += v }
        unpricedModels.formUnion(other.unpricedModels)
        usesEstimates = usesEstimates || other.usesEstimates
    }
}
