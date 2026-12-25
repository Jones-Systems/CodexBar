import CodexBarCore
import Foundation
import Testing
@testable import CodexBar

struct PlanUtilizationHistoryUnreadableFileTests {
    @Test(arguments: [
        #"{"version": 999, "unscoped": [], "accounts": {}}"#,
        #"{"version": 1, "unscoped": ["#,
    ])
    func `saving another provider keeps a history file that could not be read`(contents: String) throws {
        let directory = TestFixtureScratch.root
            .appendingPathComponent("plan-history-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = Data(contents.utf8)
        try original.write(to: directory.appendingPathComponent("codex.json"))
        let store = PlanUtilizationHistoryStore(directoryURL: directory)
        let entry = PlanUtilizationHistoryEntry(
            capturedAt: Date(timeIntervalSince1970: 1_750_000_000),
            usedPercent: 12,
            resetsAt: nil)
        let claude = PlanUtilizationHistoryBuckets(unscoped: [
            PlanUtilizationSeriesHistory(name: .session, windowMinutes: 300, entries: [entry]),
        ])

        #expect(store.load().isEmpty)
        store.save([.claude: claude])

        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        let keptName = try #require(names.first { $0.hasPrefix("codex.json") })
        #expect(try Data(contentsOf: directory.appendingPathComponent(keptName)) == original)
        #expect(store.load() == [.claude: claude])
    }
}
