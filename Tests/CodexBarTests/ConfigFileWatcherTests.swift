import CodexBarCore
import Foundation
import os.lock
import Testing
@testable import CodexBar

@Suite(.serialized)
@MainActor
struct ConfigFileWatcherTests {
    @Test
    func `config watcher starts silently and observes only the external replacement`() async throws {
        let url = TestFixtureScratch.root.appendingPathComponent("watcher-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        let original = Data("{\"value\":1}".utf8)
        try original.write(to: url, options: .atomic)
        let queue = DispatchQueue(label: "ConfigFileWatcherTests.app-write")
        let observed = OSAllocatedUnfairLock(initialState: [Data]())
        let changed = TestConditionSignal()
        let watcher = ConfigFileWatcher(fileURL: url, queue: queue) {
            if let data = try? Data(contentsOf: url) {
                observed.withLock { $0.append(data) }
                changed.signal()
            }
        }
        defer { watcher.stop() }
        watcher.start()

        let ownWrite = Data("{\"value\":2}".utf8)
        try queue.sync {
            watcher.reconcileCurrentFile()
            #expect(observed.withLock { $0 }.isEmpty)
            try ownWrite.write(to: url, options: .atomic)
            watcher.noteAppWrite(data: ownWrite)
            watcher.reconcileCurrentFile()
            #expect(observed.withLock { $0 }.isEmpty)
        }
        let external = Data("{\"value\":3}".utf8)
        try external.write(to: url, options: .atomic)
        try #require(await changed.wait())
        #expect(observed.withLock { $0 } == [external])
    }

    @Test
    func `acknowledging applied bytes detects a revert the watcher already ignored`() throws {
        let url = TestFixtureScratch.root.appendingPathComponent("watcher-revert-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("{\"value\":1}".utf8).write(to: url, options: .atomic)
        let firstEdit = Data("{\"value\":2}".utf8)
        let appliedEdit = Data("{\"value\":3}".utf8)
        let queue = DispatchQueue(label: "ConfigFileWatcherTests.revert")
        let observed = OSAllocatedUnfairLock(initialState: [Data]())
        let watcher = ConfigFileWatcher(fileURL: url, queue: queue) {
            if let data = try? Data(contentsOf: url) {
                observed.withLock { $0.append(data) }
            }
        }
        defer { watcher.stop() }
        watcher.start()

        try queue.sync {
            try firstEdit.write(to: url, options: .atomic)
            watcher.reconcileCurrentFile()
            #expect(observed.withLock { $0 } == [firstEdit])

            // The queued reload reads the intermediate edit while the watcher still remembers the first edit.
            try appliedEdit.write(to: url, options: .atomic)
            let appliedBytes = try Data(contentsOf: url)
            try firstEdit.write(to: url, options: .atomic)
            watcher.reconcileCurrentFile()
            #expect(observed.withLock { $0 } == [firstEdit])

            watcher.noteAppliedFile(data: appliedBytes)
            #expect(observed.withLock { $0 } == [firstEdit, firstEdit])
            watcher.reconcileCurrentFile()
            #expect(observed.withLock { $0 } == [firstEdit, firstEdit])
        }
    }

    @Test
    func `rearming observes a second atomic replacement in the gap`() async throws {
        let url = TestFixtureScratch.root.appendingPathComponent("watcher-rearm-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data("{\"value\":1}".utf8).write(to: url, options: .atomic)
        let firstEdit = Data("{\"value\":2}".utf8)
        let secondEdit = Data("{\"value\":3}".utf8)
        let queue = DispatchQueue(label: "ConfigFileWatcherTests.rearm")
        let observed = OSAllocatedUnfairLock(initialState: [Data]())
        let changed = TestConditionSignal()
        let watcher = ConfigFileWatcher(fileURL: url, queue: queue) {
            guard let data = try? Data(contentsOf: url) else { return }
            observed.withLock { $0.append(data) }
            if data == firstEdit {
                // This block runs after the old source is cancelled and before its delayed replacement arms.
                queue.async {
                    do {
                        try secondEdit.write(to: url, options: .atomic)
                    } catch {
                        Issue.record("Could not write the second fixture edit: \(error)")
                    }
                }
            }
            changed.signal()
        }
        defer { watcher.stop() }
        watcher.start()

        // The watcher has opened the original inode when this replacement runs.
        try queue.sync { try firstEdit.write(to: url, options: .atomic) }
        try #require(await changed.wait(until: 2))
        #expect(observed.withLock { $0 } == [firstEdit, secondEdit])
    }
}
