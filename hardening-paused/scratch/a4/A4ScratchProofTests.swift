import Foundation
import Testing
@testable import CodexBarCore

@Suite(.serialized)
struct A4ScratchProofTests {
    final class Counter: @unchecked Sendable {
        let lock = NSLock()
        var reads = 0
        var probes = 0
        func add(_ op: CodexCredentialFileAccess.Operation) {
            self.lock.lock(); defer { self.lock.unlock() }
            if case .read = op { self.reads += 1 } else { self.probes += 1 }
        }
    }

    struct NoLive: CodexSystemAccountObserving {
        func loadSystemAccount(environment _: [String: String]) throws -> ObservedSystemCodexAccount? { nil }
    }

    static func jwt(_ email: String, _ account: String) -> String {
        let payload: [String: Any] = [
            "email": email,
            "https://api.openai.com/auth": ["chatgpt_account_id": account, "chatgpt_plan_type": "pro"],
            "padding": String(repeating: "x", count: 900),
        ]
        let body = try! JSONSerialization.data(withJSONObject: payload).base64EncodedString()
            .replacingOccurrences(of: "=", with: "").replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
        return "e30.\(body).sig"
    }

    static func makeHomes(_ count: Int, root: URL) throws -> [String] {
        try (0..<count).map { index in
            let home = root.appendingPathComponent("home\(index)", isDirectory: true)
            try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
            let auth: [String: Any] = ["tokens": [
                "access_token": self.jwt("u\(index)@example.com", "acc-\(index)"), "refresh_token": "r\(index)",
                "id_token": self.jwt("u\(index)@example.com", "acc-\(index)"), "account_id": "acc-\(index)",
            ], "last_refresh": "2026-12-25T00:00:00Z"]
            try JSONSerialization.data(withJSONObject: auth)
                .write(to: home.appendingPathComponent("auth.json"))
            return home.path
        }
    }

    @Test
    func `reads per snapshot load`() throws {
        let root = TestFixtureScratch.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for count in [2, 4, 8, 12] {
            let dir = root.appendingPathComponent("n\(count)", isDirectory: true)
            let homes = try Self.makeHomes(count, root: dir)
            let counter = Counter()
            let load = {
                DefaultCodexAccountReconciler(
                    storeLoader: { ManagedCodexAccountSet(version: 1, accounts: []) },
                    systemObserver: NoLive(),
                    activeSource: .profileHome(path: homes[0]),
                    baseEnvironment: [:],
                    profileHomePaths: homes).loadSnapshot()
            }
            CodexCredentialFileAccess.withFixtureScope(.init(roots: [root])) {
                CodexCredentialFileAccess.$testIO.withValue({ op, url in
                    counter.add(op)
                    if case .metadata = op { return Data(url.path.utf8) }
                    return try Data(contentsOf: url)
                }) {
                    #expect(load().profileHomeAccounts.count == count)
                }
                let start = Date()
                for _ in 0..<20 { _ = load() }
                let ms = Date().timeIntervalSince(start) * 1000 / 20
                print("A4 homes=\(count) authReads=\(counter.reads) load=\(String(format: "%.2f", ms))ms(debug)")
            }
        }
    }

    @Test
    func `discovery cost per call`() throws {
        let root = TestFixtureScratch.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var instances: [String: Any] = [:]
        for index in 0..<8 {
            instances["codex_\(index)"] = ["driver": "codex", "displayName": "Work \(index) Codex",
                                           "config": ["homePath": "~/.codex-t3/a\(index)"]]
            instances["claudeAgent_\(index)"] = ["driver": "claudeAgent", "displayName": "Work \(index) Claude",
                                                 "config": ["homePath": "~/.claude-t3/a\(index)"]]
        }
        let settings = root.appendingPathComponent("settings.json")
        try JSONSerialization.data(withJSONObject: ["providerInstances": instances], options: [.prettyPrinted])
            .write(to: settings)
        let start = Date()
        for _ in 0..<50 { #expect(JonesCodeProviderDiscovery.discover(settingsURL: settings).codex.count == 8) }
        print("A4 jonesDiscover=\(String(format: "%.2f", Date().timeIntervalSince(start) * 1000 / 50))ms(debug)")

        let accounts: [[String: Any]] = (0..<8).map { index in
            ["provider": "codex", "alias": "a\(index)", "store": "codex-file",
             "config_dir": root.path + "/.codex-t3/a\(index)", "path": root.path + "/.codex-t3/a\(index)/auth.json",
             "native_cli": "/usr/local/bin/codex", "metadata_path": "/x"]
        }
        let binding = try JSONSerialization.data(withJSONObject: [
            "schema": "host-tooling.auth-fleet-binding/v1", "home": root.path, "host_id": "h",
            "role": "node", "accounts": accounts])
        let s2 = Date()
        for _ in 0..<50 {
            guard case .available = CodexFleetProfileDiscovery.parse(data: binding, actualHome: root)
            else { Issue.record("not available"); return }
        }
        print("A4 fleetParse=\(String(format: "%.2f", Date().timeIntervalSince(s2) * 1000 / 50))ms(debug)")
    }
}
