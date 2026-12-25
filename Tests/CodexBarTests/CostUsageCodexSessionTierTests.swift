import Foundation
import Testing
@testable import CodexBarCore

@Suite(.serialized)
struct CostUsageCodexSessionTierTests {
    @Test(arguments: ["legacy", "ledger", "bare"])
    func `session log priority tier prices the turn at the fast rate`(usageKind: String) throws {
        let standard = try Self.cost(serviceTier: "default", usageKind: usageKind)
        let priority = try Self.cost(serviceTier: "priority", usageKind: usageKind)
        #expect(abs(priority - standard * 2) < 1e-9)
    }

    @Test
    func `priority tier does not leak to an older explicit turn`() throws {
        let env = try CostUsageTestEnvironment()
        defer { env.cleanup() }
        let day = try env.makeLocalNoon(year: 2026, month: 9, day: 10)
        let timestamp = env.isoString(for: day)
        let records: [[String: Any]] = [
            ["type": "session_meta", "timestamp": timestamp, "payload": ["id": "tier-leak"]],
            ["type": "turn_context", "timestamp": timestamp, "payload": ["model": "gpt-5.4"]],
            ["type": "event_msg", "timestamp": timestamp, "payload": ["type": "task_started", "turn_id": "turn-a"]],
            ["type": "event_msg", "timestamp": timestamp, "payload": [
                "type": "token_count", "turn_id": "turn-a",
                "info": ["last_token_usage": ["input_tokens": 100, "output_tokens": 10]],
            ]],
            ["type": "event_msg", "timestamp": timestamp, "payload": [
                "type": "thread_settings_applied",
                "thread_settings": ["service_tier": "priority"],
            ]],
            ["type": "event_msg", "timestamp": timestamp, "payload": ["type": "task_started", "turn_id": "turn-b"]],
            ["type": "event_msg", "timestamp": timestamp, "payload": [
                "type": "token_count", "turn_id": "turn-a",
                "info": ["last_token_usage": ["input_tokens": 200, "output_tokens": 20]],
            ]],
        ]
        let file = try env.writeCodexSessionFile(day: day, filename: "tier-leak.jsonl", contents: env.jsonl(records))
        let range = CostUsageScanner.CostUsageDayRange(since: day, until: day)
        let result = CostUsageScanner.parseCodexFile(fileURL: file, range: range)
        #expect(result.rows.count == 2)
        #expect(result.rows.last?.pricingMode == nil)
    }

    private static func cost(serviceTier: String, usageKind: String) throws -> Double {
        let env = try CostUsageTestEnvironment()
        defer { env.cleanup() }
        let day = try env.makeLocalNoon(year: 2026, month: 9, day: 10)
        let timestamp = env.isoString(for: day)
        var records: [[String: Any]] = [
            ["type": "session_meta", "timestamp": timestamp, "payload": ["id": "tier-\(serviceTier)"]],
            ["type": "event_msg", "timestamp": timestamp, "payload": [
                "type": "thread_settings_applied",
                "thread_id": "tier-\(serviceTier)",
                "thread_settings": ["model": "gpt-5.4", "service_tier": serviceTier],
            ]],
            ["type": "event_msg", "timestamp": timestamp, "payload": ["type": "task_started", "turn_id": "tier-turn"]],
            ["type": "turn_context", "timestamp": timestamp, "payload": ["model": "gpt-5.4", "turn_id": "tier-turn"]],
            ["type": "event_msg", "timestamp": timestamp, "payload": [
                "type": "token_count", "turn_id": "tier-turn",
                "info": ["last_token_usage": [
                    "input_tokens": 200_000,
                    "cached_input_tokens": 0,
                    "output_tokens": 10000,
                ]],
            ]],
        ]
        let usage = ["input_tokens": 200_000, "output_tokens": 10000]
        if usageKind == "ledger" {
            records[records.count - 1] = ["type": "token_usage_record", "timestamp": timestamp, "payload": [
                "thread_id": "tier-\(serviceTier)", "response_id": "synthetic-response", "turn_id": "tier-turn",
                "model": "gpt-5.4", "usage": usage, "thread_token_usage": usage,
            ]]
        } else if usageKind == "bare" {
            records[records.count - 1] = ["timestamp": timestamp, "model": "gpt-5.4", "usage": usage]
        }
        _ = try env.writeCodexSessionFile(day: day, filename: "tier.jsonl", contents: env.jsonl(records))
        var options = CostUsageScanner.Options(
            codexSessionsRoot: env.codexSessionsRoot,
            claudeProjectsRoots: nil,
            cacheRoot: env.cacheRoot,
            codexTraceDatabaseURL: env.root.appendingPathComponent("missing-traces.sqlite"))
        options.refreshMinIntervalSeconds = 0
        let report = CostUsageScanner.loadDailyReport(
            provider: .codex,
            since: day,
            until: day,
            now: day,
            options: options)
        return try #require(report.summary?.totalCostUSD)
    }
}
