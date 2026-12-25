import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import CodexBarCore

@Suite(.serialized)
struct A4ScratchLaunchTests {
    struct Transport: ProviderHTTPTransport {
        let plan: String
        func data(for request: URLRequest) async throws -> (Data, URLResponse) {
            let path = request.url!.path
            let body = path.hasSuffix("/wham/usage") ? """
            {"plan_type":"\(self.plan)","rate_limit":{"primary_window":{"used_percent":4,"limit_window_seconds":18000,
            "reset_at":1776216359},"secondary_window":{"used_percent":19,"limit_window_seconds":604800,"reset_at":1776395384}},
            "credits":{"has_credits":false,"unlimited":false,"overage_limit_reached":false,"balance":"0E-10"}}
            """ : #"{"credits":[],"available_count":0}"#
            return (Data(body.utf8), HTTPURLResponse(
                url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!)
        }
    }

    @Test(arguments: ["pro", "plus", "prolite", "enterprise", "not-a-plan"])
    func `launches per refresh`(plan: String) async throws {
        let root = TestFixtureScratch.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let log = root.appendingPathComponent("launches")
        let cli = root.appendingPathComponent("codex")
        try FakeExecutable.install("""
        #!/bin/sh
        echo x >> '\(log.path)'
        while IFS= read -r line; do
          id=$(printf '%s' "$line" | sed -n 's/.*"id": *\\([0-9]*\\).*/\\1/p')
          [ -n "$id" ] || continue
          case "$line" in
            *rateLimits*) printf '{"id":%s,"result":{"rateLimits":{"planType":"\(plan)","primary":{"usedPercent":4,"windowDurationMins":300},"credits":{"hasCredits":false,"unlimited":false,"balance":"0"}}}}\\n' "$id" ;;
            *) printf '{"id":%s,"result":{}}\\n' "$id" ;;
          esac
        done
        """, at: cli)
        let accounts = 4, refreshes = 3
        let started = Date()
        for _ in 0..<refreshes {
            for index in 0..<accounts {
                let home = root.appendingPathComponent("home\(index)", isDirectory: true)
                let env = ["PATH": "/usr/bin:/bin", "CODEX_CLI_PATH": cli.path, "CODEX_HOME": home.path]
                let detection = BrowserDetection(cacheTTL: 0)
                let context = ProviderFetchContext(
                    runtime: .app, sourceMode: .auto, includeCredits: true, webTimeout: 60,
                    webDebugDumpHTML: false, verbose: false, env: env, settings: nil,
                    fetcher: UsageFetcher(environment: env),
                    claudeFetcher: ClaudeUsageFetcher(browserDetection: detection), browserDetection: detection)
                let result = try await CodexAuthenticatedHTTPTransport.$overrideForTesting
                    .withValue(Transport(plan: plan)) {
                        try await CodexOAuthFetchStrategy._fetchForTesting(context: context, credentials: .init(
                            accessToken: "a", refreshToken: "r", idToken: nil, accountId: "acc-\(index)",
                            lastRefresh: Date()))
                    }
                #expect(result.credits?.codexCreditLimit == nil)
            }
        }
        let text = (try? String(contentsOf: log, encoding: .utf8)) ?? ""
        let launches = text.split(separator: "\n").count
        print("A4 plan=\(plan) accounts=\(accounts) refreshes=\(refreshes) app-server launches=\(launches) "
            + "elapsed=\(String(format: "%.2f", Date().timeIntervalSince(started)))s")
    }

    @Test(.enabled(if: FileManager.default.fileExists(atPath: "/work/.build/A4_CRASH")))
    func `huge reset number`() throws {
        let json = #"{"rate_limit":{},"individual_limit":{"limit":10,"used":1,"reset_at":1e30}}"#
        _ = try CodexOAuthUsageFetcher._decodeUsageResponseForTesting(Data(json.utf8))
        print("A4 survived huge number")
    }
}
