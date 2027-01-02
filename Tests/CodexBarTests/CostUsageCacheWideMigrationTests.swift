import Foundation
import Testing
@testable import CodexBarCore

#if canImport(SQLite3)
@Suite(.serialized)
struct CostUsageCacheWideMigrationTests {
    @Test
    func `cache wide migration preserves newest first queue ordering`() throws {
        let env = try CostUsageTestEnvironment()
        defer { env.cleanup() }
        let day = try env.makeLocalNoon(year: 2026, month: 5, day: 10)
        let corpusSize = CostUsageScanner.codexCatchUpScanCandidateLimit + 1
        let fileURLs = try Self.writeSyntheticCorpus(
            env: env,
            day: day,
            fileCount: corpusSize,
            mtimeForIndex: { day.addingTimeInterval(TimeInterval($0)) })
        let oldestURL = try #require(fileURLs.first)
        let newestURL = try #require(fileURLs.last)

        var options = Self.boundedOptions(env: env)
        options.maxCodexScanDurationPerRefresh = nil
        _ = CostUsageScanner.loadDailyReport(
            provider: .codex,
            since: day,
            until: day,
            now: day,
            options: options)

        let store = CostUsageStore(cacheRoot: env.cacheRoot)
        var migrationCache = store.syncLoadCodexCache(calendar: options.calendar)
        migrationCache.codexPricingKey = "legacy-pricing-key"
        Self.replacePreservingUnchanged(cacheRoot: env.cacheRoot, cache: migrationCache, calendar: options.calendar)

        options.maxCodexScanDurationPerRefresh = 60
        let recorder = CostUsageScanner.CodexScanWorkRecorder()
        options.codexScanWorkRecorderForTesting = recorder
        _ = CostUsageScanner.loadDailyReport(
            provider: .codex,
            since: day,
            until: day,
            now: day.addingTimeInterval(1),
            options: options)

        let migratedCache = store.syncLoadCodexCache(calendar: options.calendar)
        #expect(recorder.snapshot().codexFileScanAttempts == CostUsageScanner.codexCatchUpScanCandidateLimit)
        #expect(recorder.attemptedCodexFilePaths().contains(newestURL.path))
        #expect(!recorder.attemptedCodexFilePaths().contains(oldestURL.path))
        #expect(migratedCache.codexActiveLookbackState?.pendingFilePaths == [oldestURL.path])
    }

    @Test
    func `cache wide migration reorders a partially drained queue newest first`() throws {
        let env = try CostUsageTestEnvironment()
        defer { env.cleanup() }
        let day = try env.makeLocalNoon(year: 2026, month: 5, day: 10)
        let corpusSize = CostUsageScanner.codexCatchUpScanCandidateLimit + 2
        let fileURLs = try Self.writeSyntheticCorpus(
            env: env,
            day: day,
            fileCount: corpusSize,
            mtimeForIndex: { day.addingTimeInterval(TimeInterval($0)) })
        let oldestURL = try #require(fileURLs.first)
        let newestURL = try #require(fileURLs.last)

        var options = Self.boundedOptions(env: env)
        _ = CostUsageScanner.loadDailyReport(
            provider: .codex,
            since: day,
            until: day,
            now: day,
            options: options)
        let store = CostUsageStore(cacheRoot: env.cacheRoot)
        var migrationCache = store.syncLoadCodexCache(calendar: options.calendar)
        #expect(migrationCache.codexActiveLookbackState?.pendingFilePaths.isEmpty == true)
        #expect(migrationCache.codexActiveLookbackState?.currentWindowNextDayKeyByRoot?.isEmpty == false)
        migrationCache.codexPricingKey = "legacy-pricing-key"
        Self.replacePreservingUnchanged(cacheRoot: env.cacheRoot, cache: migrationCache, calendar: options.calendar)

        let recorder = CostUsageScanner.CodexScanWorkRecorder()
        options.codexScanWorkRecorderForTesting = recorder
        _ = CostUsageScanner.loadDailyReport(
            provider: .codex,
            since: day,
            until: day,
            now: day.addingTimeInterval(1),
            options: options)

        let migratedCache = store.syncLoadCodexCache(calendar: options.calendar)
        #expect(recorder.snapshot().codexFileScanAttempts == CostUsageScanner.codexCatchUpScanCandidateLimit)
        #expect(recorder.attemptedCodexFilePaths().contains(newestURL.path))
        #expect(!recorder.attemptedCodexFilePaths().contains(oldestURL.path))
        #expect(migratedCache.codexActiveLookbackState?.pendingFilePaths.count
            == corpusSize - CostUsageScanner.codexCatchUpScanCandidateLimit)
        #expect(migratedCache.codexActiveLookbackState?.pendingFilePaths.contains(oldestURL.path) == true)
    }

    @Test(arguments: CacheWideMigrationCase.allCases)
    func `cache wide migrations reseed and drain bounded work once`(
        migration: CacheWideMigrationCase) throws
    {
        let env = try CostUsageTestEnvironment()
        defer { env.cleanup() }
        let shared = try SharedCorpus.load()
        let day = shared.day
        let corpusSize = shared.corpusSize
        let targetURL = shared.targetURL

        var options = Self.boundedOptions(env: env)
        options.codexSessionsRoot = shared.codexSessionsRoot
        options.maxCodexScanDurationPerRefresh = nil
        options.preferNewestCodexSessionsFirst = false

        let traceDatabaseURL: URL
        switch migration {
        case .pricingMetadata, .pricingKey, .projectMetadata, .turnIDCache:
            traceDatabaseURL = shared.emptyTraceDatabaseURL
            options.codexTraceDatabaseURL = traceDatabaseURL
            try env.installTemplateDatabase(from: shared.baselineDatabaseURL)
        case .priorityMetadata:
            traceDatabaseURL = env.root.appendingPathComponent("migration-traces.sqlite")
            options.codexTraceDatabaseURL = traceDatabaseURL
            try env.installTemplateDatabase(from: shared.missingTraceBaselineDatabaseURL)
        case .priorityTurns:
            traceDatabaseURL = env.root.appendingPathComponent("migration-traces.sqlite")
            try CostUsageScannerCodexPriorityTests.createTestLogsDatabase(at: traceDatabaseURL)
            options.codexTraceDatabaseURL = traceDatabaseURL
            _ = CostUsageScanner.loadDailyReport(
                provider: .codex,
                since: day,
                until: day,
                now: day,
                options: options)
        }

        let store = CostUsageStore(cacheRoot: env.cacheRoot)
        var migrationCache = store.syncLoadCodexCache(calendar: options.calendar)
        #expect(migrationCache.codexActiveLookbackState == nil)
        #expect(migrationCache.codexScanCatchUpPending == false)
        #expect(migrationCache.codexScanCompletedFiles == corpusSize)
        let expectedPricingKey = try #require(migrationCache.codexPricingKey)
        let expectedProjectMetadataVersion = try #require(migrationCache.codexProjectMetadataVersion)

        switch migration {
        case .pricingMetadata:
            for path in migrationCache.files.keys {
                migrationCache.files[path]?.codexCostCacheComplete = false
                migrationCache.files[path]?.codexStandardTokens = nil
                migrationCache.files[path]?.codexPriorityTokens = nil
            }
        case .pricingKey:
            migrationCache.codexPricingKey = "legacy-pricing-key"
        case .projectMetadata:
            migrationCache.codexProjectMetadataVersion = nil
        case .turnIDCache:
            for path in migrationCache.files.keys {
                migrationCache.files[path]?.codexTurnIDs = nil
            }
        case .priorityMetadata:
            try CostUsageScannerCodexPriorityTests.createTestLogsDatabase(at: traceDatabaseURL)
        case .priorityTurns:
            try CostUsageScannerCodexPriorityTests.insertTestLog(
                dbURL: traceDatabaseURL,
                timestamp: env.isoString(for: day),
                body: "thread_id=migration-thread turn.id=migration-turn websocket request: "
                    + #"{"type":"response.create","model":"gpt-5.4","service_tier":"priority"}"#)
        }
        Self.replacePreservingUnchanged(cacheRoot: env.cacheRoot, cache: migrationCache, calendar: options.calendar)

        options.maxCodexScanDurationPerRefresh = 60
        let firstRecorder = CostUsageScanner.CodexScanWorkRecorder()
        options.codexScanWorkRecorderForTesting = firstRecorder
        _ = CostUsageScanner.loadDailyReport(
            provider: .codex,
            since: day,
            until: day,
            now: day.addingTimeInterval(1),
            options: options)
        let firstMetrics = firstRecorder.snapshot()
        let firstCache = store.syncLoadCodexCache(calendar: options.calendar)
        #expect(firstMetrics.codexCandidateSelectionVisits == CostUsageScanner.codexCatchUpScanCandidateLimit)
        #expect(firstMetrics.codexFileScanAttempts == CostUsageScanner.codexCatchUpScanCandidateLimit)
        #expect(firstMetrics.codexProgressAccountingVisits == 0)
        #expect(!firstRecorder.attemptedCodexFilePaths().contains(targetURL.path))
        #expect(firstCache.codexActiveLookbackState?.pendingFilePaths.count
            == corpusSize - CostUsageScanner.codexCatchUpScanCandidateLimit)
        #expect(firstCache.codexScanCompletedFiles == CostUsageScanner.codexCatchUpScanCandidateLimit)
        #expect(firstCache.codexScanTotalFiles == corpusSize)
        #expect(firstCache.codexScanCatchUpPending == true)
        Self.expectAuthoritativeMigrationMetadata(
            migration,
            cache: firstCache,
            expectedPricingKey: expectedPricingKey,
            expectedProjectMetadataVersion: expectedProjectMetadataVersion)

        let secondRecorder = CostUsageScanner.CodexScanWorkRecorder()
        options.codexScanWorkRecorderForTesting = secondRecorder
        _ = CostUsageScanner.loadDailyReport(
            provider: .codex,
            since: day,
            until: day,
            now: day.addingTimeInterval(2),
            options: options)
        let secondMetrics = secondRecorder.snapshot()
        let secondCache = store.syncLoadCodexCache(calendar: options.calendar)
        #expect(secondMetrics.codexCandidateSelectionVisits
            == corpusSize - CostUsageScanner.codexCatchUpScanCandidateLimit)
        #expect(secondMetrics.codexFileScanAttempts
            == corpusSize - CostUsageScanner.codexCatchUpScanCandidateLimit)
        #expect(secondMetrics.codexProgressAccountingVisits == 0)
        #expect(secondRecorder.attemptedCodexFilePaths().contains(targetURL.path))
        #expect(secondCache.codexActiveLookbackState?.pendingFilePaths.isEmpty == true)
        #expect(secondCache.codexScanCompletedFiles == corpusSize)
        #expect(secondCache.codexScanTotalFiles == corpusSize)
        #expect(secondCache.codexScanCatchUpPending == true)

        let exactRecorder = CostUsageScanner.CodexScanWorkRecorder()
        options.codexScanWorkRecorderForTesting = exactRecorder
        _ = CostUsageScanner.loadDailyReport(
            provider: .codex,
            since: day,
            until: day,
            now: day.addingTimeInterval(3),
            options: options)
        let exactCache = store.syncLoadCodexCache(calendar: options.calendar)
        #expect(exactRecorder.snapshot().codexCandidateSelectionVisits == 0)
        #expect(exactRecorder.snapshot().codexFileScanAttempts == 0)
        #expect(exactRecorder.snapshot().codexProgressAccountingVisits == corpusSize)
        #expect(exactCache.codexActiveLookbackState == nil)
        #expect(exactCache.codexScanCompletedFiles == corpusSize)
        #expect(exactCache.codexScanTotalFiles == corpusSize)
        #expect(exactCache.codexScanCatchUpPending == false)
        Self.expectAuthoritativeMigrationMetadata(
            migration,
            cache: exactCache,
            expectedPricingKey: expectedPricingKey,
            expectedProjectMetadataVersion: expectedProjectMetadataVersion)

        options.refreshMinIntervalSeconds = 60
        let warmRecorder = CostUsageScanner.CodexScanWorkRecorder()
        options.codexScanWorkRecorderForTesting = warmRecorder
        _ = CostUsageScanner.loadDailyReport(
            provider: .codex,
            since: day,
            until: day,
            now: day.addingTimeInterval(4),
            options: options)
        let warmMetrics = warmRecorder.snapshot()
        let warmCache = store.syncLoadCodexCache(calendar: options.calendar)
        #expect(warmMetrics.codexCandidateSelectionVisits == 0)
        #expect(warmMetrics.codexFileScanAttempts == 0)
        #expect(warmMetrics.codexProgressAccountingVisits == 0)
        #expect(warmCache.codexActiveLookbackState == nil)
        #expect(warmCache.codexScanCatchUpPending == false)
    }

    private static func expectAuthoritativeMigrationMetadata(
        _ migration: CacheWideMigrationCase,
        cache: CostUsageCache,
        expectedPricingKey: String,
        expectedProjectMetadataVersion: Int)
    {
        switch migration {
        case .pricingMetadata, .pricingKey:
            #expect(cache.codexPricingKey == expectedPricingKey)
        case .projectMetadata:
            #expect(cache.codexProjectMetadataVersion == expectedProjectMetadataVersion)
        case .turnIDCache:
            #expect(cache.files.values.contains { $0.codexTurnIDs == nil } == cache.codexScanCatchUpPending)
        case .priorityMetadata:
            #expect(cache.codexPriorityMetadataKey?.hasPrefix("sqlite:") == true)
        case .priorityTurns:
            #expect(cache.codexPriorityTurnKeys?.isEmpty == false)
        }
    }

    private static func boundedOptions(env: CostUsageTestEnvironment) -> CostUsageScanner.Options {
        var options = CostUsageScanner.Options(
            codexSessionsRoot: env.codexSessionsRoot,
            claudeProjectsRoots: nil,
            cacheRoot: env.cacheRoot,
            codexTraceDatabaseURL: env.root.appendingPathComponent("missing.sqlite"),
            maxCodexSessionFileBytes: 0,
            maxCodexScanBytesPerRefresh: 0,
            maxCodexScanDurationPerRefresh: 60)
        options.refreshMinIntervalSeconds = 0
        return options
    }

    private static func writeSyntheticCorpus(
        env: CostUsageTestEnvironment,
        day: Date,
        fileCount: Int,
        mtimeForIndex: ((Int) -> Date)? = nil) throws -> [URL]
    {
        let directory = try env.codexSessionDirectory(day: day)
        let iso = env.isoString(for: day)
        return try (0..<fileCount).map { index in
            let lines = [
                #"{"type":"session_meta","timestamp":"\#(iso)","payload":{"session_id":"migration-\#(index)"}}"#,
                #"{"type":"turn_context","timestamp":"\#(iso)","payload":{"model":"openai/gpt-5.2-codex"}}"#,
                #"{"type":"event_msg","timestamp":"\#(iso)","payload":{"type":"token_count","info":"#
                    + #"{"total_token_usage":{"input_tokens":100,"cached_input_tokens":20,"output_tokens":10},"#
                    + #""model":"openai/gpt-5.2-codex"}}}"#,
            ]
            return try directory.seed(
                filename: String(format: "migration-%04d.jsonl", index),
                contents: lines.joined(separator: "\n") + "\n",
                mtime: mtimeForIndex?(index))
        }
    }

    @discardableResult
    private static func replacePreservingUnchanged(
        cacheRoot: URL?,
        cache: CostUsageCache,
        calendar: Calendar = .current) -> CostUsageStoreBudgetResult
    {
        let loaded = CostUsageStoreAccess.load(cacheRoot: cacheRoot, calendar: calendar)
        defer { loaded.release() }
        let since = cache.scanSinceKey ?? "0000-01-01"
        let until = cache.scanUntilKey ?? "9999-12-31"
        return CostUsageStoreAccess.save(
            store: loaded.store,
            cache: cache,
            calendar: calendar,
            requestedScanWindow: (sinceKey: since, untilKey: until),
            skipIdenticalContent: true,
            receipt: loaded.receipt)
    }

    private enum SharedCorpus {
        struct Fixture: Sendable {
            let day: Date
            let corpusSize: Int
            let codexSessionsRoot: URL
            let targetURL: URL
            let emptyTraceDatabaseURL: URL
            let baselineDatabaseURL: URL
            let missingTraceBaselineDatabaseURL: URL
        }

        private static let lock = NSLock()
        private nonisolated(unsafe) static var cached: Fixture?

        static func load() throws -> Fixture {
            try self.lock.withLock {
                if let cached = self.cached {
                    return cached
                }
                let env = try CostUsageTestEnvironment()
                do {
                    let day = try env.makeLocalNoon(year: 2026, month: 5, day: 10)
                    let corpusSize = CostUsageScanner.codexCatchUpScanCandidateLimit + 2
                    let fileURLs = try CostUsageCacheWideMigrationTests.writeSyntheticCorpus(
                        env: env,
                        day: day,
                        fileCount: corpusSize)
                    let targetURL = try #require(fileURLs.last)
                    let traceDatabaseURL = env.root.appendingPathComponent("shared-empty-traces.sqlite")
                    try CostUsageScannerCodexPriorityTests.createTestLogsDatabase(at: traceDatabaseURL)
                    var options = CostUsageCacheWideMigrationTests.boundedOptions(env: env)
                    options.codexTraceDatabaseURL = traceDatabaseURL
                    options.maxCodexScanDurationPerRefresh = nil
                    options.preferNewestCodexSessionsFirst = false
                    _ = CostUsageScanner.loadDailyReport(
                        provider: .codex,
                        since: day,
                        until: day,
                        now: day,
                        options: options)
                    let baselineDatabaseURL = CostUsageStore(cacheRoot: env.cacheRoot).databaseURL
                    try CostUsageTestEnvironment.checkpointSQLiteDatabase(at: baselineDatabaseURL)

                    let missingTraceCacheRoot = env.root.appendingPathComponent(
                        "missing-trace-cache",
                        isDirectory: true)
                    var missingTraceOptions = options
                    missingTraceOptions.cacheRoot = missingTraceCacheRoot
                    missingTraceOptions.codexTraceDatabaseURL = env.root
                        .appendingPathComponent("shared-missing-traces.sqlite")
                    _ = CostUsageScanner.loadDailyReport(
                        provider: .codex,
                        since: day,
                        until: day,
                        now: day,
                        options: missingTraceOptions)
                    let missingTraceBaselineDatabaseURL = CostUsageStore(cacheRoot: missingTraceCacheRoot).databaseURL
                    try CostUsageTestEnvironment.checkpointSQLiteDatabase(at: missingTraceBaselineDatabaseURL)

                    let fixture = Fixture(
                        day: day,
                        corpusSize: corpusSize,
                        codexSessionsRoot: env.codexSessionsRoot,
                        targetURL: targetURL,
                        emptyTraceDatabaseURL: traceDatabaseURL,
                        baselineDatabaseURL: baselineDatabaseURL,
                        missingTraceBaselineDatabaseURL: missingTraceBaselineDatabaseURL)
                    self.cached = fixture
                    return fixture
                } catch {
                    env.cleanup()
                    throw error
                }
            }
        }
    }
}

enum CacheWideMigrationCase: CaseIterable {
    case pricingMetadata
    case pricingKey
    case projectMetadata
    case turnIDCache
    case priorityMetadata
    case priorityTurns
}
#endif
