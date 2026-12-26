import Foundation
import Testing
@testable import CodexBarCore

struct CodexCatchUpCoverageTests {
    @Test
    func `post scan coverage only considers scoped work and matching roots`() {
        let root = TestFixtureScratch.root.appendingPathComponent("sessions")
        let roots = [root.path: Int64(0)]
        var cache = CostUsageCache()
        cache.roots = roots
        var pending = CostUsageFileUsage(mtimeUnixMs: 0, size: 1, days: [:])
        pending.codexScanComplete = false
        cache.files[TestFixtureScratch.root.appendingPathComponent("other.jsonl").path] = pending
        let raw = CostUsageStoreReadView(cache: cache)
        let view = raw.scoped(to: [root])
        #expect(raw.hasPendingScan)
        #expect(view.loadedFromStore)
        #expect(view.isCatchUpCoverageEstablished(rootsFingerprint: roots))
        #expect(!view.isCatchUpCoverageEstablished(rootsFingerprint: [:]))
        let now = Date()
        let range = CostUsageScanner.CostUsageDayRange(since: now, until: now)
        #expect(!view.historyCoverageIsEstablished(range: range, rootsFingerprint: roots))

        cache.codexScanCatchUpPending = true
        let pendingView = CostUsageStoreReadView(cache: cache).scoped(to: [root])
        #expect(!pendingView.isCatchUpCoverageEstablished(rootsFingerprint: roots))
        let failed = CostUsageStoreReadView(cache: CostUsageCache(), loadedFromStore: false)
        #expect(!failed.scoped(to: [root]).loadedFromStore)
    }
}
