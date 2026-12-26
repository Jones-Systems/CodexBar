import Foundation
import Testing
@testable import CodexBarCore

struct CodexDirectoryCursorTests {
    private static func makeRoot() throws -> URL {
        let root = TestFixtureScratch.root.appendingPathComponent("cursors-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @Test
    func `directory restart replays the checkpoint without spending the new page budget`() throws {
        let root = try Self.makeRoot()
        defer {
            CostUsageScanner.resetCodexDirectoryCursorsForTesting(under: root)
            try? FileManager.default.removeItem(at: root)
        }
        let names = (0..<600).map { "\($0).jsonl" }
        for name in names {
            try Data().write(to: root.appendingPathComponent(name), options: .withoutOverwriting)
        }
        func page(from offset: Int64) -> CostUsageScanner.CodexDirectoryPage {
            CostUsageScanner.listCodexDirectoryPage(
                directoryURL: root,
                resumeOffset: offset,
                visitLimit: 512,
                filter: { $0.hasSuffix(".jsonl") },
                workRecorder: nil)
        }

        let first = page(from: 0)
        #expect(first.files.count == 512)
        #expect(first.nextOffset == 512)
        CostUsageScanner.resetCodexDirectoryCursorsForTesting(under: root)
        let rest = try page(from: #require(first.nextOffset))
        #expect(rest.files.count == 88)
        #expect(rest.visits == 88)
        #expect(rest.nextOffset == nil)
        #expect(Set((first.files + rest.files).map(\.lastPathComponent)) == Set(names))
    }

    @Test
    func `directory cursor eviction reopens only the least recently used directory`() throws {
        let root = try Self.makeRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let registry = CostUsageScanner.CodexDirectoryCursorRegistry(capacity: 2)
        defer { registry.reset(under: root) }
        for name in ["a", "b", "c"] {
            let directory = root.appendingPathComponent(name, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            for index in 0..<3 {
                try Data().write(to: directory.appendingPathComponent("\(index).jsonl"), options: .withoutOverwriting)
            }
        }
        func readEntry(_ name: String, offset: Int64) -> Int {
            let recorder = CostUsageScanner.CodexScanWorkRecorder()
            let page = registry.page(
                directoryURL: root.appendingPathComponent(name, isDirectory: true),
                resumeOffset: offset,
                visitLimit: 1,
                filter: { _ in true },
                workRecorder: recorder)
            #expect(page.files.count == 1)
            #expect(page.nextOffset == offset + 1)
            return recorder.snapshot().codexDiscoveryVisits
        }

        #expect(readEntry("a", offset: 0) == 1)
        #expect(readEntry("b", offset: 0) == 1)
        #expect(readEntry("a", offset: 1) == 1)
        #expect(readEntry("c", offset: 0) == 1)
        #expect(readEntry("a", offset: 2) == 1)
        #expect(readEntry("b", offset: 1) == 2)
    }
}
