import Foundation
import Testing
@testable import CodexBarCore

struct CostUsageRetainedReportRangeTests {
    @Test
    func `codex snapshots narrow a wider previous report while catch up is pending`() async throws {
        let env = try CostUsageTestEnvironment()
        defer { env.cleanup() }

        let now = try env.makeLocalNoon(year: 2026, month: 4, day: 8)
        var options = CostUsageScanner.Options(
            codexSessionsRoot: env.codexSessionsRoot,
            cacheRoot: env.cacheRoot,
            codexTraceDatabaseURL: env.root.appendingPathComponent("missing-traces.sqlite"))
        // Keep the pending report available during the foreground read without advancing the fixture.
        options.refreshMinIntervalSeconds = 120
        let days: [(day: String, tokens: Int, cost: Double)] = [
            ("2025-12-01", 1000, 50), ("2026-04-07", 11, 0.5), ("2026-04-08", 42, 1.25),
        ]
        let report = CostUsageDailyReport(
            data: days.map {
                CostUsageDailyReport.Entry(
                    date: $0.day,
                    inputTokens: $0.tokens,
                    outputTokens: 0,
                    totalTokens: $0.tokens,
                    costUSD: $0.cost,
                    modelsUsed: ["gpt-5.4"],
                    modelBreakdowns: nil)
            },
            summary: .init(totalInputTokens: 1053, totalOutputTokens: 0, totalTokens: 1053, totalCostUSD: 51.75))
        let previousScanAt = now.addingTimeInterval(-60)
        var cache = CostUsageCache()
        cache.lastScanUnixMs = Int64(previousScanAt.timeIntervalSince1970 * 1000)
        cache.scanSinceKey = "2025-04-08"
        cache.scanUntilKey = "2026-04-09"
        cache.timeZoneIdentifier = options.calendar.timeZone.identifier
        cache.roots = CostUsageScanner.codexRootsFingerprint(options: options)
        cache.codexScanCatchUpPending = true
        cache.codexPricingKey = CostUsageScanner.codexPricingKey(modelsDevArtifact: nil)
        cache.codexProjectMetadataVersion = CostUsageScanner.codexProjectMetadataVersion
        cache.codexPreviousReport = CostUsageCodexPreviousReport(
            report: report,
            cache: cache,
            reportSinceKey: "2025-04-09",
            reportUntilKey: "2026-04-08")
        CostUsageStoreAccess.replace(cacheRoot: env.cacheRoot, cache: cache, calendar: options.calendar)

        let narrow = try #require(await CostUsageFetcher.loadCachedCodexTokenSnapshotResult(
            now: now,
            historyDays: 30,
            includePiSessions: false,
            scannerOptions: options))
        #expect(narrow.staleSnapshotUpdatedAt == previousScanAt)
        #expect(narrow.snapshot.daily.map(\.date) == ["2026-04-07", "2026-04-08"])
        #expect(narrow.snapshot.last30DaysTokens == 53)
        #expect(narrow.snapshot.last30DaysCostUSD == 1.75)

        let refreshed = CostUsageScanner.loadDailyReport(
            provider: .codex,
            since: now.addingTimeInterval(-29 * 86400),
            until: now,
            now: now,
            options: options)
        #expect(refreshed.data.map(\.date) == ["2026-04-07", "2026-04-08"])
        #expect(refreshed.summary?.totalTokens == 53)
        #expect(refreshed.summary?.totalCostUSD == 1.75)

        let wide = try #require(await CostUsageFetcher.loadCachedCodexTokenSnapshotResult(
            now: now,
            historyDays: 365,
            includePiSessions: false,
            scannerOptions: options))
        #expect(wide.snapshot.daily.count == 3)
        #expect(wide.snapshot.last30DaysTokens == 1053)
    }
}
