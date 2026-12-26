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
        let entry = OpenCodexUsageEntry(
            requestID: "cached",
            timestamp: now,
            provider: route,
            model: "fixture-model",
            usageStatus: .reported,
            usage: OpenCodexTokenUsage(inputTokens: 10000, outputTokens: 0, cacheReadInputTokens: 8000))
        let custom = CostUsageCustomPricing.parse(Data("""
        {"\(route)/fixture-model":{"input":5,"cacheRead":1,"output":10}}
        """.utf8))
        let overlay = CostUsageCustomPricing.parse(Data("""
        {"\(route)/fixture-model":{"input":10,"cacheRead":2,"output":20}}
        """.utf8))
        let catalog = ModelsDevCatalog(providers: [
            catalogID: ModelsDevProvider(id: catalogID, name: nil, models: [
                "fixture-model": ModelsDevModel(
                    id: "fixture-model", name: nil, cost: ModelsDevCost(input: 3, output: 5), limit: nil),
            ]),
        ])
        func cost(_ pricing: CostUsageCustomPricing, _ app: CostUsageCustomPricing) throws -> Double {
            let snapshot = OpenCodexUsageAggregator.snapshot(
                entries: [entry], now: now, historyDays: 1, calendar: .current,
                customPricing: pricing, modelsDevCatalog: catalog, customPricingOverlay: app)
            return try #require(snapshot.sessionCostUSD)
        }
        #expect(try abs(cost(custom, overlay) - 0.018) < 1e-10)
        #expect(try abs(cost(.empty, overlay) - 0.036) < 1e-10)
        #expect(try abs(cost(.empty, .empty) - 0.030) < 1e-10)
    }
}
