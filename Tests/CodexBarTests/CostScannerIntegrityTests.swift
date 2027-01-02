#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation
import Testing
@testable import CodexBarCore

struct CostScannerIntegrityTests {
    @Test(arguments: [false, true])
    func `completed Codex rollouts reject rewritten prefixes before appending`(atomic: Bool) throws {
        let env = try CostUsageTestEnvironment()
        defer { env.cleanup() }
        let day = try env.makeLocalNoon(year: 2026, month: 5, day: 10)
        let iso = env.isoString(for: day)
        let original = """
        {"type":"session_meta","timestamp":"\(iso)","payload":{"session_id":"rewrite"}}
        {"type":"event_msg","timestamp":"\(iso)","payload":{"type":"token_count","info":\
        {"total_token_usage":{"input_tokens":500,"cached_input_tokens":0,"output_tokens":0},"model":"gpt-5.4"}}}

        """
        let file = try env.writeCodexSessionFile(day: day, filename: "rewrite.jsonl", contents: original)
        func report(cache: URL) -> CostUsageDailyReport {
            var options = CostUsageScanner.Options(
                codexSessionsRoot: env.codexSessionsRoot,
                cacheRoot: cache,
                codexTraceDatabaseURL: env.root.appendingPathComponent("missing.sqlite"))
            options.refreshMinIntervalSeconds = 0
            return CostUsageScanner.loadDailyReport(
                provider: .codex, since: day, until: day, now: day, options: options)
        }
        #expect(report(cache: env.cacheRoot).summary?.totalInputTokens == 500)
        let prior = try #require(CostUsageStoreAccess.read(cacheRoot: env.cacheRoot).files.values.first)
        #expect(prior.codexScanComplete == true)
        let rewritten = original.replacingOccurrences(of: "\"input_tokens\":500", with: "\"input_tokens\":900")
        #expect(rewritten.utf8.count == original.utf8.count)
        try (rewritten + "{}\n").write(to: file, atomically: atomic, encoding: .utf8)
        let stamp = CostUsageScanner.codexFileMetadata(fileURL: file)
        #expect((stamp.fileId != prior.codexScanFileId) == atomic)
        #expect(stamp.size > prior.size)
        let warm = report(cache: env.cacheRoot)
        let reopened = try #require(CostUsageStoreAccess.read(cacheRoot: env.cacheRoot).files.values.first)
        let cold = report(cache: env.root.appendingPathComponent("cold"))
        #expect(warm.summary?.totalInputTokens == 900)
        #expect(reopened.lastCountedTotals?.input == 900)
        #expect(report(cache: env.cacheRoot).data == cold.data)
        #expect(cold.summary?.totalInputTokens == 900)
    }

    @Test(arguments: [false, true])
    func `a narrow rescan refreshes older days in a replaced Codex rollout`(atomic: Bool) throws {
        let env = try CostUsageTestEnvironment()
        defer { env.cleanup() }
        let older = try env.makeLocalNoon(year: 2026, month: 5, day: 10)
        let today = try env.makeLocalNoon(year: 2026, month: 5, day: 18)
        func rollout(olderInput: Int) -> String {
            """
            {"type":"session_meta","timestamp":"\(env.isoString(for: older))","payload":{"session_id":"multi"}}
            {"type":"event_msg","timestamp":"\(env.isoString(for: older))","payload":{"type":"token_count","info":\
            {"last_token_usage":{"input_tokens":\(olderInput),"cached_input_tokens":0,"output_tokens":0},\
            "model":"gpt-5.4"}}}
            {"type":"event_msg","timestamp":"\(env.isoString(for: today))","payload":{"type":"token_count","info":\
            {"last_token_usage":{"input_tokens":10,"cached_input_tokens":0,"output_tokens":0},"model":"gpt-5.4"}}}

            """
        }
        let file = try env.writeCodexSessionFile(
            day: today, filename: "multi.jsonl", contents: rollout(olderInput: 500))
        var options = CostUsageScanner.Options(
            codexSessionsRoot: env.codexSessionsRoot,
            cacheRoot: env.cacheRoot,
            codexTraceDatabaseURL: env.root.appendingPathComponent("missing.sqlite"))
        options.refreshMinIntervalSeconds = 0
        func load(since: Date) -> CostUsageDailyReport {
            CostUsageScanner.loadDailyReport(provider: .codex, since: since, until: today, now: today, options: options)
        }
        #expect(load(since: older).summary?.totalInputTokens == 510)
        try (rollout(olderInput: 900) + "{}\n").write(to: file, atomically: atomic, encoding: .utf8)
        #expect(load(since: today).summary?.totalInputTokens == 10)
        options.refreshMinIntervalSeconds = 60
        let reopened = load(since: older)
        #expect(reopened.data.first { $0.date == "2026-05-10" }?.inputTokens == 900)
        #expect(reopened.summary?.totalInputTokens == 910)
        options.cacheRoot = env.root.appendingPathComponent("cold")
        #expect(reopened.data == load(since: older).data)
    }

    @Test(arguments: [false, true])
    func `Pi rejects larger replacements and in-place rewrites`(atomic: Bool) throws {
        let env = try CostUsageTestEnvironment()
        defer { env.cleanup() }
        let day = try env.makeLocalNoon(year: 2026, month: 5, day: 10)
        let original = self.line(day: day, id: "a", input: 500, pi: true)
        let file = try env.writePiSessionFile(relativePath: "session.jsonl", contents: original)
        let originalID = try #require(CostUsageScanner.codexFileMetadata(fileURL: file).fileId)
        let options = PiSessionCostScanner.Options(
            piSessionsRoot: env.piSessionsRoot, cacheRoot: env.cacheRoot, refreshMinIntervalSeconds: 0)
        func report(_ options: PiSessionCostScanner.Options) -> CostUsageDailyReport {
            PiSessionCostScanner.loadDailyReport(provider: .codex, since: day, until: day, now: day, options: options)
        }
        #expect(report(options).summary?.totalInputTokens == 500)
        let rewritten = self.line(day: day, id: "a", input: 900, pi: true)
        #expect(rewritten.utf8.count == original.utf8.count)
        let tail = self.line(day: day, id: "b", input: 20, pi: true)
        try (rewritten + tail).write(to: file, atomically: atomic, encoding: .utf8)
        #expect((CostUsageScanner.codexFileMetadata(fileURL: file).fileId != originalID) == atomic)
        let warm = report(options)
        var fresh = options
        fresh.cacheRoot = env.root.appendingPathComponent("cold")
        let cold = report(fresh)
        #expect(cold.summary?.totalInputTokens == 920)
        #expect(warm.data == cold.data)
        #expect(report(options).data == cold.data)
    }

    @Test
    func `Claude detects an equal-size edit after a restart inside the refresh interval`() throws {
        let env = try CostUsageTestEnvironment()
        defer { env.cleanup() }
        let day = try env.makeLocalNoon(year: 2026, month: 5, day: 10)
        let file = try env.writeClaudeProjectFile(
            relativePath: "project/session.jsonl", contents: self.line(day: day, id: "a", input: 500, pi: false))
        var options = CostUsageScanner.Options(claudeProjectsRoots: [env.claudeProjectsRoot], cacheRoot: env.cacheRoot)
        options.refreshMinIntervalSeconds = 60
        func tokens(after seconds: TimeInterval) -> Int? {
            CostUsageScanner.loadDailyReport(
                provider: .claude, since: day, until: day, now: day.addingTimeInterval(seconds), options: options)
                .summary?.totalInputTokens
        }
        try FileManager.default.setAttributes([.modificationDate: day], ofItemAtPath: file.path)
        #expect(tokens(after: 0) == 500)
        let old = try #require(CostUsageClaudeFileStamp.read(at: file))
        try self.line(day: day, id: "a", input: 900, pi: false).write(to: file, atomically: false, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: day.addingTimeInterval(2)], ofItemAtPath: file.path)
        let new = try #require(CostUsageClaudeFileStamp.read(at: file))
        #expect(old.fileID == new.fileID)
        #expect(old.size == new.size)
        #expect(old.mtimeUnixMs != new.mtimeUnixMs)
        CostUsageScanner.evictClaudeReportMemoForTesting(provider: .claude, cacheRoot: env.cacheRoot)
        #expect(tokens(after: 3) == 900)
        #expect(tokens(after: 61) == 900)
    }

    @Test(.enabled(if: geteuid() != 0), arguments: [true, false])
    func `a read failure retains the prior cache and retries after restart`(pi: Bool) throws {
        try self.checkTailRetry(pi: pi, readFailure: true)
    }

    @Test(arguments: [true, false])
    func `transcript retries an unfinished tail with unchanged metadata`(pi: Bool) throws {
        try self.checkTailRetry(pi: pi, readFailure: false)
    }

    private func checkTailRetry(pi: Bool, readFailure: Bool) throws {
        let env = try CostUsageTestEnvironment()
        defer { env.cleanup() }
        let day = try env.makeLocalNoon(year: 2026, month: 5, day: 10)
        let original = self.line(day: day, id: "a", input: 500, pi: pi)
        let file = try pi
            ? env.writePiSessionFile(relativePath: "session.jsonl", contents: original)
            : env.writeClaudeProjectFile(relativePath: "project/session.jsonl", contents: original)
        func tokens(after seconds: TimeInterval = 0) -> Int? {
            if pi {
                let options = PiSessionCostScanner.Options(
                    piSessionsRoot: env.piSessionsRoot, cacheRoot: env.cacheRoot, refreshMinIntervalSeconds: 0)
                return PiSessionCostScanner.loadDailyReport(
                    provider: .codex, since: day, until: day, now: day, options: options).summary?.totalInputTokens
            }
            var options = CostUsageScanner.Options(
                claudeProjectsRoots: [env.claudeProjectsRoot], cacheRoot: env.cacheRoot)
            options.refreshMinIntervalSeconds = 60
            return CostUsageScanner.loadDailyReport(
                provider: .claude, since: day, until: day, now: day.addingTimeInterval(seconds), options: options)
                .summary?.totalInputTokens
        }
        #expect(tokens() == 500)
        let tail = String(self.line(day: day, id: "b", input: 400, pi: pi).dropLast())
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        try handle.write(contentsOf: Data((readFailure ? tail : String(tail.dropLast()) + " ").utf8))
        try FileManager.default.setAttributes([.modificationDate: day], ofItemAtPath: file.path)
        let stamp = try #require(CostUsageClaudeFileStamp.read(at: file))
        if readFailure {
            try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: file.path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
            #expect(tokens() == 500)
            let savedSize = pi
                ? PiSessionCostCacheIO.load(cacheRoot: env.cacheRoot).files.values.first?.size
                : CostUsageClaudeCacheIO.load(provider: .claude, cacheRoot: env.cacheRoot)
                .usage.files.values.first?.size
            #expect(savedSize == Int64(original.utf8.count))
            if !pi {
                CostUsageScanner.evictClaudeReportMemoForTesting(provider: .claude, cacheRoot: env.cacheRoot)
            }
        } else {
            #expect(tokens() == 500)
            #expect(tokens() == 500)
            try handle.seek(toOffset: UInt64(stamp.size - 1))
            try handle.write(contentsOf: Data("}".utf8))
            try FileManager.default.setAttributes([.modificationDate: day], ofItemAtPath: file.path)
        }
        #expect(CostUsageClaudeFileStamp.read(at: file) == stamp)
        #expect(tokens(after: 1) == 900)
        #expect(tokens(after: 61) == 900)
    }

    private func line(day: Date, id: String, input: Int, pi: Bool) -> String {
        let timestamp = ISO8601DateFormatter().string(from: day)
        if pi {
            return """
            {"type":"message","id":"\(id)","timestamp":"\(timestamp)","message":{"role":"assistant",\
            "provider":"openai-codex","model":"gpt-5.4","usage":{"input":\(input),"output":0,"totalTokens":\(input)}}}

            """
        }
        return """
        {"type":"assistant","timestamp":"\(timestamp)","sessionId":"s","requestId":"\(id)",\
        "message":{"id":"message-\(id)","model":"claude-sonnet-4-20250514","usage":{"input_tokens":\(input)}}}

        """
    }
}
