import XCTest
@testable import AgentIslandKit

final class PricingTests: XCTestCase {
    private let pricing = Fixtures.pricing

    func testBundledTableIsValid() {
        XCTAssertGreaterThan(pricing.models.count, 20)
        XCTAssertEqual(pricing.webSearchPerRequest, 0.01)
        var ids: Set<String> = []
        for model in pricing.models {
            XCTAssertTrue(ids.insert(model.id).inserted, "duplicate id \(model.id)")
            XCTAssertFalse(model.displayName.isEmpty, model.id)
            for value in [model.input, model.output, model.cacheWrite5m, model.cacheWrite1h, model.cacheRead] {
                XCTAssertGreaterThanOrEqual(value, 0, model.id)
            }
            XCTAssertGreaterThanOrEqual(model.fastMultiplier, 1, model.id)
            XCTAssertEqual(PricingTable.normalize(model.id), model.id, "ids are stored normalized: \(model.id)")
        }
    }

    func testNormalize() {
        XCTAssertEqual(PricingTable.normalize("claude-opus-4-1-20250805"), "claude-opus-4-1")
        XCTAssertEqual(PricingTable.normalize("Claude-Sonnet-4-5[1m]"), "claude-sonnet-4-5")
        XCTAssertEqual(PricingTable.normalize("us.anthropic.claude-sonnet-4-5-20250929-v1:0"), "claude-sonnet-4-5")
        XCTAssertEqual(PricingTable.normalize("claude-opus-4-5@20251101"), "claude-opus-4-5")
        XCTAssertEqual(PricingTable.normalize("anthropic/claude-haiku-4-5"), "claude-haiku-4-5")
        XCTAssertEqual(PricingTable.normalize("models/gemini-2.5-pro"), "gemini-2.5-pro")
        XCTAssertEqual(PricingTable.normalize("gpt-5.4-mini-2026-03-17"), "gpt-5.4-mini")
        XCTAssertEqual(PricingTable.normalize("gpt-5.5"), "gpt-5.5")
        XCTAssertEqual(PricingTable.normalize("claude-3-5-sonnet-latest"), "claude-3-5-sonnet")
    }

    func testMatching() {
        XCTAssertEqual(pricing.price(for: "claude-opus-5-5")?.id, "claude-opus-5-5")
        XCTAssertEqual(pricing.price(for: "claude-opus-5-5[1m]")?.id, "claude-opus-5-5")
        XCTAssertEqual(pricing.price(for: "claude-opus-4-5-20251101")?.id, "claude-opus-4-5")
        XCTAssertEqual(pricing.price(for: "claude-opus-4-20250514")?.id, "claude-opus-4")
        XCTAssertEqual(pricing.price(for: "claude-3-5-sonnet-20241022")?.id, "claude-sonnet-4")
        XCTAssertEqual(pricing.price(for: "opus")?.id, "claude-opus-5-5")
        XCTAssertEqual(pricing.price(for: "gpt-5.4-mini")?.id, "gpt-5.4-mini")
        XCTAssertEqual(pricing.price(for: "gpt-5.4")?.id, "gpt-5.4")
        XCTAssertEqual(pricing.price(for: "gpt-5.5-codex")?.id, "gpt-5.5")
        XCTAssertEqual(pricing.price(for: "gemini-3.1-pro-preview")?.id, "gemini-3.1-pro")
        XCTAssertEqual(pricing.price(for: "gemini-2.5-flash-lite")?.id, "gemini-2.5-flash-lite")
        XCTAssertEqual(pricing.price(for: "gemini-2.5-flash-preview-09-2025")?.id, "gemini-2.5-flash")
        XCTAssertNil(pricing.price(for: "<synthetic>"))
        XCTAssertNil(pricing.price(for: "mystery-model-9"))
        XCTAssertNil(pricing.price(for: ""))
        // A prefix must end at a word boundary: "gpt-50" is not "gpt-5".
        XCTAssertNil(pricing.price(for: "gpt-50"))
    }

    func testCostFormula() {
        let usage = TokenUsage(input: 1_000_000, output: 1_000_000, cacheWrite5m: 1_000_000, cacheWrite1h: 1_000_000, cacheRead: 1_000_000, webSearches: 3)
        // Sonnet 4.6: 3 + 15 + 3.75 + 6 + 0.30, plus 3 searches.
        XCTAssertEqual(pricing.cost(of: usage, model: "claude-sonnet-4-6")!, 28.05 + 0.03, accuracy: 1e-9)
        // Fast mode doubles Opus 5.5 token prices; searches are not multiplied.
        let fast = pricing.cost(of: TokenUsage(input: 1_000_000, webSearches: 1), model: "claude-opus-5-5", tier: .fast)!
        XCTAssertEqual(fast, 8 + 0.01, accuracy: 1e-9)
        XCTAssertNil(pricing.cost(of: usage, model: "unknown-model"))
    }

    func testLongContextTiers() {
        XCTAssertEqual(pricing.tier(for: "claude-sonnet-4-5", promptTokens: 200_000, fast: false), .standard)
        XCTAssertEqual(pricing.tier(for: "claude-sonnet-4-5", promptTokens: 200_001, fast: false), .long)
        XCTAssertEqual(pricing.tier(for: "claude-opus-5-5", promptTokens: 900_000, fast: false), .standard, "no long-context premium")
        XCTAssertEqual(pricing.tier(for: "claude-haiku-5-5", promptTokens: 100_001, fast: true), .fastLong)
        let long = pricing.cost(of: TokenUsage(input: 1_000_000, output: 1_000_000), model: "claude-sonnet-4-5", tier: .long)!
        XCTAssertEqual(long, 6 + 22.5, accuracy: 1e-9)
    }

    func testLedgerBreakdown() {
        var ledger = UsageLedger()
        ledger.add(TokenUsage(input: 1_000_000), model: "claude-opus-5-5", day: "2026-12-01", tier: .standard)
        ledger.add(TokenUsage(output: 1_000_000), model: "claude-opus-5-5", day: "2026-12-02", tier: .standard)
        ledger.add(TokenUsage(input: 1_000_000), model: "gpt-6", day: "2026-12-02", tier: .standard)
        ledger.add(TokenUsage(input: 5), model: "secret-model", day: "2026-12-02", tier: .standard)
        let breakdown = pricing.cost(of: ledger)
        XCTAssertEqual(breakdown.total, 4 + 20 + 5, accuracy: 1e-9)
        XCTAssertEqual(breakdown.byDay["2026-12-01"]!, 4, accuracy: 1e-9)
        XCTAssertEqual(breakdown.byDay["2026-12-02"]!, 25, accuracy: 1e-9)
        XCTAssertEqual(breakdown.byModel["claude-opus-5-5"]!, 24, accuracy: 1e-9)
        XCTAssertEqual(breakdown.unpricedModels, ["secret-model"])
        XCTAssertTrue(breakdown.usesEstimates, "gpt-6 is an estimate")
    }

    func testLedgerArithmetic() {
        var ledger = UsageLedger()
        ledger.add(TokenUsage(input: 10, output: 5), model: "m", day: "d", tier: .standard)
        ledger.subtract(TokenUsage(input: 4, output: 9), model: "m", day: "d", tier: .standard)
        XCTAssertEqual(ledger.total, TokenUsage(input: 6, output: 0))
        var other = UsageLedger()
        other.add(TokenUsage(input: 1), model: "m", day: "d", tier: .standard)
        other.add(TokenUsage(input: 1), model: "n", day: "d", tier: .fast)
        ledger.merge(other)
        XCTAssertEqual(ledger.total.input, 8)
        XCTAssertEqual(ledger.models.first, "m")
        XCTAssertEqual(UsageLedger.parseKey(UsageLedger.key(model: "a|b", day: "2026-12-01", tier: .fastLong))?.tier, .fastLong)
    }

    func testEditingPricesChangesCostWithoutReparsing() {
        var ledger = UsageLedger()
        ledger.add(TokenUsage(input: 2_000_000), model: "claude-opus-5-5", day: "2026-12-01", tier: .standard)
        var edited = pricing
        let index = edited.models.firstIndex { $0.id == "claude-opus-5-5" }!
        XCTAssertEqual(edited.cost(of: ledger).total, 8, accuracy: 1e-9)
        edited.models[index].input = 10
        XCTAssertEqual(edited.cost(of: ledger).total, 20, accuracy: 1e-9)
    }

    func testStoreRoundTripAndRecovery() throws {
        let directory = try makeTemporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = directory.appendingPathComponent("pricing.json")

        let created = try PricingStore.loadOrCreate(at: url)
        XCTAssertEqual(created, pricing)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        var edited = created
        edited.models[0].output = 99
        try PricingStore.save(edited, to: url)
        XCTAssertEqual(try PricingStore.loadOrCreate(at: url).models[0].output, 99)

        try Data("{ not json".utf8).write(to: url)
        let recovered = try PricingStore.loadOrCreate(at: url)
        XCTAssertEqual(recovered, pricing, "a broken file is replaced by the defaults")
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("pricing.invalid.json").path), "and kept aside")
    }

    func testTolerantDecoding() throws {
        let json = #"{"updated":"2026-01-01","models":[{"id":"x-model","input":1,"output":2}]}"#
        let table = try PricingStore.decode(Data(json.utf8))
        XCTAssertEqual(table.models.first?.cacheRead, 1, "missing cache prices fall back to the input price")
        XCTAssertEqual(table.models.first?.displayName, "x-model")
        XCTAssertEqual(table.webSearchPerRequest, 0.01)
    }
}
