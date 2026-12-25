import CodexBarCore
import Foundation
import Testing
@testable import CodexBar

extension HistoricalUsagePaceTests {
    @Test
    func `weeks depleted before an early reset count toward the forecast`() async throws {
        let store = HistoricalUsageHistoryStore(fileURL: Self.makeTempURL())
        let duration: TimeInterval = 7 * 24 * 60 * 60
        let currentReset = Date(timeIntervalSince1970: 1_770_000_000)

        // Three older weeks end at 60%. The three latest reach 100% at u=0.375 and record nothing after that.
        for weeksBack in (1...6).reversed() {
            let depleted = weeksBack <= 3
            let end = depleted ? 0.375 : 1.0
            // Rounding up puts the first reading of each depleted week just before its normalized start.
            let reset = currentReset.addingTimeInterval(-duration * Double(weeksBack) - (depleted ? 60 : 0))
            await Self.recordWeek(
                into: store,
                resetsAt: reset,
                samples: (0...6).map { step in
                    let progress = Double(step) / 6
                    return (u: progress * end, used: progress * (depleted ? 100 : 60))
                })
        }

        let dataset = try #require(await store.loadCodexDataset(accountKey: nil))
        #expect(dataset.weeks.count == 6)

        let pace = try #require(CodexHistoricalPaceEvaluator.evaluate(
            window: Self.paceWindow(50, minutes: 10080, resetsAt: currentReset),
            now: currentReset.addingTimeInterval(-duration * 0.75),
            dataset: dataset))
        #expect(!pace.willLastToReset)
        #expect(abs(pace.expectedUsedPercent - 25) < 0.001)
        // The depleted weeks burn 100% in 0.375 of a window, so the remaining 50% lasts 0.1875 of a window,
        // give or take one hourly grid step.
        #expect(try abs(#require(pace.etaSeconds) - 0.1875 * duration) <= 3600)
        // Recency weights exp(-n/3): (1.5978 + 0.5) / (2.1856 + 1).
        #expect(try abs(#require(pace.runOutProbability) - 0.6585) < 0.001)
    }

    @Test(arguments: [
        [0, 20, 40, 60, 80, 94],
        [0, 20, 40, 60, 80, 99.999999],
        // A 100% reading that later drops is not a depleted week.
        [100, 0, 10, 20, 30, 40],
        [100, 0, 10, 20, 30, 100],
        [100, 100, 100, 100, 100, 100],
    ])
    func `history store drops weeks without end coverage unless they finish depleted`(used: [Double]) async {
        let store = HistoricalUsageHistoryStore(fileURL: Self.makeTempURL())
        await Self.recordWeek(
            into: store,
            resetsAt: Date(timeIntervalSince1970: 1_770_000_000),
            samples: used.enumerated().map { (u: 0.02 + Double($0.offset) * 0.08, used: $0.element) })

        #expect(await store.loadCodexDataset(accountKey: nil) == nil)
    }

    @Test
    func `history records small changes across the depletion boundary`() async {
        let store = HistoricalUsageHistoryStore(fileURL: Self.makeTempURL())
        // The only first-day sample precedes the rounded start by a minute.
        let reset = Date(timeIntervalSince1970: 1_770_000_000 - 60)
        await Self.recordWeek(
            into: store,
            resetsAt: reset,
            samples: [(0, 0), (0.15, 20), (0.2, 40), (0.3, 60), (0.4, 99.9), (0.401, 100)])
        #expect(await store.loadCodexDataset(accountKey: nil)?.weeks.count == 1)

        await Self.recordWeek(into: store, resetsAt: reset, samples: [(0.402, 99.9)])
        #expect(await store.loadCodexDataset(accountKey: nil) == nil)
    }

    /// The new schedule starts four days early, half a day early (so the depleted week also covers its final day),
    /// or one rounding step late, where the week before must survive its small overlap.
    static let depletionResets: [(depletedAt: Double, shift: TimeInterval)] = [
        (0.4, -4 * 86400),
        (6.5 / 7, -43200),
        (6.5 / 7, 300),
    ]

    /// A complete live week before the depleted one must not be counted again either.
    @Test(arguments: HistoricalUsagePaceTests.depletionResets, [false, true])
    func `dashboard backfill on the new reset schedule does not count the same depletion twice`(
        reset: (depletedAt: Double, shift: TimeInterval),
        hasEarlierWeek: Bool) async throws
    {
        let store = HistoricalUsageHistoryStore(fileURL: Self.makeTempURL())
        let day: TimeInterval = 86400
        let scheduledReset = Date(timeIntervalSince1970: 1_770_000_000)
        let earlierReset = scheduledReset.addingTimeInterval(-7 * day)
        if hasEarlierWeek {
            await Self.recordWeek(
                into: store,
                resetsAt: earlierReset,
                samples: (0...6).map { (u: Double($0) / 6, used: Double($0) * 10) })
        }
        await Self.recordWeek(
            into: store,
            resetsAt: scheduledReset,
            samples: (0...5).map { (u: reset.depletedAt * Double($0) / 5, used: Double($0) * 20) })

        let newReset = scheduledReset.addingTimeInterval(reset.shift)
        let now = newReset.addingTimeInterval(2 * day)
        let dataset = try #require(await store.backfillCodexWeeklyFromUsageBreakdown(
            Self.syntheticBreakdown(endingAt: now, days: 18, dailyCredits: 10),
            referenceWindow: Self.paceWindow(50, minutes: 10080, resetsAt: newReset.addingTimeInterval(7 * day)),
            now: now,
            accountKey: nil))
        let earlierWeek = hasEarlierWeek ? earlierReset : newReset.addingTimeInterval(-7 * day)
        #expect(dataset.weeks.map(\.resetsAt) == [earlierWeek, scheduledReset])
    }

    @Test
    func `dashboard imports before and after an early reset do not count the same days twice`() async throws {
        let store = HistoricalUsageHistoryStore(fileURL: Self.makeTempURL())
        let day: TimeInterval = 86400
        let weekStart = Date(timeIntervalSince1970: 1_770_000_000)
        let scheduledReset = weekStart.addingTimeInterval(7 * day)

        // The first import estimates the seven days before the live week.
        let firstImport = weekStart.addingTimeInterval(2 * day)
        _ = await store.backfillCodexWeeklyFromUsageBreakdown(
            Self.syntheticBreakdown(endingAt: firstImport, days: 10, dailyCredits: 10),
            referenceWindow: Self.paceWindow(50, minutes: 10080, resetsAt: scheduledReset),
            now: firstImport,
            accountKey: nil)
        let depletedAt = 6.5 / 7
        let samples: [(u: Double, used: Double)] = (0...5).map { step in
            let progress = Double(step) / 5
            return (u: depletedAt * progress, used: 100 * progress)
        }
        await Self.recordWeek(into: store, resetsAt: scheduledReset, samples: samples)

        // The second import follows a schedule that starts half a day earlier.
        let earlyReset = scheduledReset.addingTimeInterval(-day / 2)
        let secondImport = earlyReset.addingTimeInterval(2 * day)
        let dataset = try #require(await store.backfillCodexWeeklyFromUsageBreakdown(
            Self.syntheticBreakdown(endingAt: secondImport, days: 17, dailyCredits: 10),
            referenceWindow: Self.paceWindow(50, minutes: 10080, resetsAt: earlyReset.addingTimeInterval(7 * day)),
            now: secondImport,
            accountKey: nil))
        #expect(dataset.weeks.map(\.resetsAt) == [earlyReset.addingTimeInterval(-7 * day), scheduledReset])
    }

    @Test
    func `estimated weeks that share only an idle day both count`() async throws {
        let store = HistoricalUsageHistoryStore(fileURL: Self.makeTempURL())
        let day: TimeInterval = 86400
        let weekStart = Date(timeIntervalSince1970: 1_770_000_000)

        // The first import estimates days -7 to 0.
        let firstImport = weekStart.addingTimeInterval(2 * day)
        _ = await store.backfillCodexWeeklyFromUsageBreakdown(
            Self.syntheticBreakdown(
                endingAt: firstImport,
                days: 10,
                dailyCredits: 10,
                overridesByDayOffset: [2: 0, 3: 0]),
            referenceWindow: Self.paceWindow(50, minutes: 10080, resetsAt: weekStart.addingTimeInterval(7 * day)),
            now: firstImport,
            accountKey: nil)

        // The second import follows a reset on day 6 and estimates days -1 to 6.
        let earlyReset = weekStart.addingTimeInterval(6 * day)
        let nextReset = earlyReset.addingTimeInterval(7 * day)
        let secondImport = earlyReset.addingTimeInterval(2 * day)
        _ = await store.backfillCodexWeeklyFromUsageBreakdown(
            Self.syntheticBreakdown(
                endingAt: secondImport,
                days: 12,
                dailyCredits: 10,
                overridesByDayOffset: [8: 0, 9: 0]),
            referenceWindow: Self.paceWindow(50, minutes: 10080, resetsAt: nextReset),
            now: secondImport,
            accountKey: nil)

        let samples: [(u: Double, used: Double)] = (0...6).map { step in
            let progress = Double(step) / 6
            return (u: progress, used: 60 * progress)
        }
        await Self.recordWeek(into: store, resetsAt: nextReset, samples: samples)
        let dataset = try #require(await store.loadCodexDataset(accountKey: nil))
        #expect(dataset.weeks.map(\.resetsAt) == [weekStart, earlyReset, nextReset])
    }

    @Test
    func `an estimate does not correct a live depletion reading`() async throws {
        let store = HistoricalUsageHistoryStore(fileURL: Self.makeTempURL())
        let day: TimeInterval = 86400
        let reset = Date(timeIntervalSince1970: 1_770_000_000)
        let samples: [(u: Double, used: Double)] = [(5.0 / 7, 100), (5.5 / 7, 100)]
        await Self.recordWeek(into: store, resetsAt: reset, samples: samples)

        // The same rate of use puts the estimate for the whole week at about 90%.
        let now = reset.addingTimeInterval(3.5 * day)
        let dataset = try #require(await store.backfillCodexWeeklyFromUsageBreakdown(
            Self.syntheticBreakdown(endingAt: now, days: 18, dailyCredits: 10),
            referenceWindow: Self.paceWindow(45, minutes: 10080, resetsAt: reset.addingTimeInterval(7 * day)),
            now: now,
            accountKey: nil))
        let week = try #require(dataset.weeks.first { $0.resetsAt == reset })
        // Day 5 is grid point 120.
        #expect(week.curve[119] < 100)
        #expect(week.curve[121] == 100)
    }

    @Test
    func `a corrected depletion reading does not predict running out`() async throws {
        let store = HistoricalUsageHistoryStore(fileURL: Self.makeTempURL())
        let duration: TimeInterval = 7 * 24 * 60 * 60
        let currentReset = Date(timeIntervalSince1970: 1_770_000_000)
        let depletedAt = 48.0 / 168
        let correctedAt = depletedAt + 180 / duration
        let samples: [(u: Double, used: Double)] = [
            (0, 0),
            (0.1, 40),
            (0.2, 80),
            (0.28, 99.9),
            (depletedAt, 100),
            (correctedAt, 99.9),
            (0.6, 99.9),
            (0.93, 99.9),
        ]
        for weeksBack in (1...5).reversed() {
            await Self.recordWeek(
                into: store,
                resetsAt: currentReset.addingTimeInterval(-duration * Double(weeksBack)),
                samples: samples)
        }

        let dataset = try #require(await store.loadCodexDataset(accountKey: nil))
        #expect(dataset.weeks.count == 5)
        let pace = try #require(CodexHistoricalPaceEvaluator.evaluate(
            window: Self.paceWindow(50, minutes: 10080, resetsAt: currentReset),
            now: currentReset.addingTimeInterval(-duration * 0.75),
            dataset: dataset))
        #expect(pace.willLastToReset)
        #expect(pace.etaSeconds == nil)
    }

    @Test
    func `a depleted reading just after the rounded reset keeps the week`() async {
        let store = HistoricalUsageHistoryStore(fileURL: Self.makeTempURL())
        // The reset is stored a minute early, so a reading 30 seconds before it falls after the stored time.
        let reset = Date(timeIntervalSince1970: 1_770_000_000 + 60)
        let confirmedAt = 1 - 30.0 / 604_800
        let samples: [(u: Double, used: Double)] = [
            (0, 0),
            (0.1, 20),
            (0.2, 40),
            (0.3, 60),
            (0.4, 80),
            (0.5, 100),
            (confirmedAt, 100),
        ]
        await Self.recordWeek(into: store, resetsAt: reset, samples: samples)
        #expect(await store.loadCodexDataset(accountKey: nil)?.weeks.count == 1)
    }

    @Test
    func `a later depleted reading keeps the week`() async {
        // The only first-day sample precedes the rounded start by a minute.
        let reset = Date(timeIntervalSince1970: 1_770_000_000 - 60)
        let samples: [(u: Double, used: Double)] = [(0, 0), (0.15, 20), (0.2, 40), (0.3, 60), (0.4, 80), (0.5, 100)]
        let confirmations: [[(u: Double, used: Double)]] = [[], [(6.5 / 7, 100)]]
        for confirmation in confirmations {
            let store = HistoricalUsageHistoryStore(fileURL: Self.makeTempURL())
            await Self.recordWeek(into: store, resetsAt: reset, samples: samples + confirmation)
            #expect(await store.loadCodexDataset(accountKey: nil)?.weeks.count == 1)
        }
    }
}
