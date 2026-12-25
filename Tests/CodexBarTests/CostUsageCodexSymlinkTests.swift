import Foundation
import Testing
@testable import CodexBarCore

struct CostUsageCodexSymlinkTests {
    @Test
    func `session directory links preserve inventory and accounting without following nested links`() throws {
        let env = try CostUsageTestEnvironment()
        defer { env.cleanup() }
        let fm = FileManager.default
        let day = try env.makeLocalNoon(year: 2026, month: 9, day: 1)
        let relatives = ["2026/09/01/dated.jsonl", "flat.jsonl", "legacy/nested.jsonl"]
        let contents = try env.jsonl([
            ["type": "turn_context", "timestamp": env.isoString(for: day), "payload": ["model": "gpt-5.4"]],
            [
                "type": "event_msg", "timestamp": env.isoString(for: day),
                "payload": ["type": "token_count", "info": [
                    "model": "gpt-5.4",
                    "last_token_usage": ["input_tokens": 101, "cached_input_tokens": 0, "output_tokens": 10],
                ]],
            ],
        ])
        for root in [env.codexSessionsRoot, env.codexArchivedSessionsRoot] {
            for relative in relatives {
                let file = root.appendingPathComponent(relative)
                try fm.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try contents.write(to: file, atomically: true, encoding: .utf8)
            }
        }
        var options = CostUsageScanner.Options(
            codexSessionsRoot: env.codexSessionsRoot,
            cacheRoot: env.cacheRoot,
            codexTraceDatabaseURL: env.root.appendingPathComponent("missing.sqlite"))
        options.refreshMinIntervalSeconds = 0
        func scan() -> CostUsageDailyReport {
            CostUsageScanner.loadDailyReport(provider: .codex, since: day, until: day, now: day, options: options)
        }
        let oracle = scan()
        #expect(oracle.data.first?.inputTokens == 606)
        #expect(oracle.data.first?.outputTokens == 60)
        // Different target parents/names catch deriving the archive sibling after resolving sessions.
        let live = env.root.appendingPathComponent("disk-a/live-history")
        let archive = env.root.appendingPathComponent("disk-b/archive-history")
        for (source, target) in [(env.codexSessionsRoot, live), (env.codexArchivedSessionsRoot, archive)] {
            try fm.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            try fm.moveItem(at: source, to: target)
            try fm.createSymbolicLink(at: source, withDestinationURL: target)
        }
        let outside = env.root.appendingPathComponent("outside")
        try fm.createDirectory(at: outside, withIntermediateDirectories: true)
        try contents.write(to: outside.appendingPathComponent("sentinel.jsonl"), atomically: true, encoding: .utf8)
        for root in [live, archive] {
            try fm.createSymbolicLink(at: root.appendingPathComponent("nested-link"), withDestinationURL: outside)
        }
        options.cacheRoot = env.root.appendingPathComponent("linked-cache")
        let recorder = CostUsageScanner.CodexScanWorkRecorder()
        options.codexScanWorkRecorderForTesting = recorder
        let cold = scan()
        #expect(cold.data.first?.inputTokens == 606)
        #expect(cold.data.first?.outputTokens == 60)
        #expect(recorder.snapshot().codexFileScanAttempts == 6)
        #expect(cold.data == oracle.data)
        #expect(scan().data == oracle.data)
        options.forceRescan = true
        #expect(scan().data == oracle.data)

        // Two selected roots pointing to the same directory must count each physical file once.
        options.forceRescan = true
        try fm.removeItem(at: env.codexArchivedSessionsRoot)
        try fm.createSymbolicLink(at: env.codexArchivedSessionsRoot, withDestinationURL: live)
        let deduplicated = scan()
        #expect(deduplicated.data.first?.inputTokens == 303)
        #expect(deduplicated.data.first?.outputTokens == 30)
    }

    @Test(arguments: [false, true], [false, true])
    func `individually linked sessions count like ordinary files in every round`(archived: Bool, linked: Bool) throws {
        let env = try CostUsageTestEnvironment()
        defer { env.cleanup() }
        let fm = FileManager.default
        let day = try env.makeLocalNoon(year: 2026, month: 8, day: 22)
        let external = env.root.appendingPathComponent("external-disk")
        let folder = archived
            ? env.codexArchivedSessionsRoot : env.codexSessionsRoot.appendingPathComponent("2026/08/22")
        for directory in [external, folder] {
            try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        }
        for id in ["a", "b", "c"] {
            let target = (linked ? external : folder).appendingPathComponent("rollout-2026-08-22T12-00-00-\(id).jsonl")
            try env.jsonl([
                ["type": "session_meta", "timestamp": env.isoString(for: day), "payload": ["id": id]],
                [
                    "timestamp": env.isoString(for: day), "model": "gpt-5.2-codex",
                    "usage": ["input_tokens": 10, "output_tokens": 4],
                ],
            ]).write(to: target, atomically: true, encoding: .utf8)
            guard linked else { continue }
            try fm.createSymbolicLink(
                at: folder.appendingPathComponent(target.lastPathComponent), withDestinationURL: target)
        }
        // A second name for a session that is already listed must not count twice.
        try fm.createSymbolicLink(
            at: env.codexArchivedSessionsRoot.appendingPathComponent("rollout-2026-08-22T12-00-00-alias.jsonl"),
            withDestinationURL: folder.appendingPathComponent("rollout-2026-08-22T12-00-00-c.jsonl"))
        var options = CostUsageScanner.Options(
            codexSessionsRoot: env.codexSessionsRoot,
            cacheRoot: env.cacheRoot,
            codexTraceDatabaseURL: env.root.appendingPathComponent("missing.sqlite"))
        options.refreshMinIntervalSeconds = 0
        options.maxCodexScanDurationPerRefresh = 60
        // Paged rounds and the exact inventory that follows them must agree on the name of a linked file.
        for round in 0..<8 {
            let report = CostUsageScanner.loadDailyReport(
                provider: .codex, since: day, until: day, now: day.addingTimeInterval(Double(round)), options: options)
            #expect(report.summary?.totalTokens == 42)
        }
        let files = CostUsageStoreAccess.read(cacheRoot: env.cacheRoot).files
        #expect(files.keys.allSatisfy { !$0.contains("external-disk") })
        #expect(files.count == 3)
    }

    @Test
    func `one current linked session vouches for every session on its disk`() {
        var devices = CostUsageStore.LinkedCodexDevices()
        var visits = 0
        func confirms(_ index: Int, on device: String, currentDevice: String) -> Bool {
            let file = CostUsageStoreFile(
                path: "/synthetic/linked-\(index).jsonl",
                mtimeUnixMs: 1,
                size: 1,
                scanState: CostUsageStoreScanState(isComplete: true, fileIdentity: "\(device):\(index)"),
                updatedAtUnixMs: 1)
            return devices.confirms(file) { _ in
                visits += 1
                return "\(currentDevice):\(index)"
            }
        }
        #expect(!confirms(1, on: "18", currentDevice: "19"))
        #expect((2..<2000).allSatisfy { confirms($0, on: "18", currentDevice: "18") })
        #expect(visits == 2)
        // A disk with a new device number is not probed once per session.
        #expect((0..<2000).allSatisfy { !confirms($0, on: "17", currentDevice: "20") })
        #expect(visits == 10)
    }
}
