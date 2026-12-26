import Foundation
import Testing
@testable import CodexBarCore

struct OpenCodexPricingTests {
    @Test(arguments: [("deepseek", "deepseek"), ("kimi-coding", "kimi-for-coding")])
    func `list prices charge cached input only once and honor the provider at each tier`(
        route: String,
        catalogID: String) throws
    {
        let now = Date(timeIntervalSince1970: 1_784_179_200)
        let custom = CostUsageCustomPricing.parse(Data("""
        {"\(route)/fixture-model":{"input":5,"cacheRead":1,"cacheWrite":7,"output":10}}
        """.utf8))
        let overlay = CostUsageCustomPricing.parse(Data("""
        {"\(route)/fixture-model":{"input":10,"cacheRead":2,"cacheWrite":14,"output":20}}
        """.utf8))
        let catalog = ModelsDevCatalog(providers: [
            catalogID: ModelsDevProvider(id: catalogID, name: nil, models: [
                "fixture-model": ModelsDevModel(
                    id: "fixture-model", name: nil,
                    cost: ModelsDevCost(input: 3, output: 5, cacheRead: 0.5, cacheWrite: 11), limit: nil),
            ]),
        ])
        func cost(
            _ pricing: CostUsageCustomPricing,
            _ app: CostUsageCustomPricing,
            _ usage: OpenCodexTokenUsage) throws -> Double
        {
            let entry = OpenCodexUsageEntry(
                requestID: "cached",
                timestamp: now,
                provider: route,
                model: "fixture-model",
                usageStatus: .reported,
                usage: usage)
            let snapshot = OpenCodexUsageAggregator.snapshot(
                entries: [entry], now: now, historyDays: 1, calendar: .current,
                customPricing: pricing, modelsDevCatalog: catalog, customPricingOverlay: app)
            return try #require(snapshot.sessionCostUSD)
        }
        let cases: [(OpenCodexTokenUsage, Double, Double, Double)] = [
            // Reads consume 8,000 of the 10,000 tokens. Writes can consume at most the remaining 2,000.
            (.init(inputTokens: 10000, cacheReadInputTokens: 8000), 0.018, 0.036, 0.010),
            (
                .init(inputTokens: 10000, cacheReadInputTokens: 8000, cacheCreationInputTokens: 1000),
                0.020,
                0.040,
                0.018),
            (
                .init(inputTokens: 10000, cacheReadInputTokens: 8000, cacheCreationInputTokens: 3000),
                0.022,
                0.044,
                0.026),
            // An absent total leaves cache usage billable. An explicit zero caps it.
            (.init(inputTokens: nil, cacheReadInputTokens: 8000), 0.008, 0.016, 0.004),
            (.init(inputTokens: nil, cacheCreationInputTokens: 4000), 0.028, 0.056, 0.044),
            (.init(inputTokens: nil, cacheReadInputTokens: 8000, cacheCreationInputTokens: 4000), 0.036, 0.072, 0.048),
            (.init(inputTokens: 0, cacheReadInputTokens: 8000, cacheCreationInputTokens: 4000), 0, 0, 0),
        ]
        for (usage, own, app, catalogCost) in cases {
            #expect(try abs(cost(custom, overlay, usage) - own) < 1e-10)
            #expect(try abs(cost(.empty, overlay, usage) - app) < 1e-10)
            #expect(try abs(cost(.empty, .empty, usage) - catalogCost) < 1e-10)
        }
    }

    @Test
    func `unknown routes and partial rates never borrow a lower tier price`() throws {
        let now = Date(timeIntervalSince1970: 1_784_179_200)
        let openAI = CostUsageCustomPricing.parse(Data(#"{"openai/gpt-5.4":{"input":3,"output":5}}"#.utf8))
        let partial = CostUsageCustomPricing.parse(Data(#"{"openai/gpt-5.4":{"input":1}}"#.utf8))
        let other = CostUsageCustomPricing.parse(Data(#"{"openrouter/gpt-5.4":{"input":5,"output":8}}"#.utf8))
        func snapshot(
            _ provider: String,
            _ custom: CostUsageCustomPricing,
            _ app: CostUsageCustomPricing) -> CostUsageTokenSnapshot
        {
            let entry = OpenCodexUsageEntry(
                requestID: "unknown", timestamp: now, provider: provider, model: "gpt-5.4",
                usageStatus: .reported, usage: OpenCodexTokenUsage(inputTokens: 1000, outputTokens: 1000))
            return OpenCodexUsageAggregator.snapshot(
                entries: [entry], now: now, historyDays: 1, calendar: .current,
                customPricing: custom, modelsDevCatalog: ModelsDevCatalog(providers: [:]), customPricingOverlay: app)
        }
        for result in [
            snapshot("openrouter", .empty, .empty),
            snapshot("anthropic", .empty, openAI),
            snapshot("openai", partial, openAI),
            snapshot("openai", .empty, partial),
        ] {
            let day = try #require(result.daily.first)
            #expect(day.unpricedRequestCount == 1)
            #expect(day.costUSD == nil)
            #expect(result.sessionCostUSD == nil)
        }
        let priced = try #require(snapshot("openrouter", .empty, other).sessionCostUSD)
        #expect(abs(priced - 0.013) < 1e-10)
    }
}
