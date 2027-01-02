#if canImport(SQLite3)
import SQLite3
#elseif canImport(CSQLite3)
import CSQLite3
#endif
import Foundation
import Testing
@testable import CodexBarCore

#if canImport(SQLite3) || canImport(CSQLite3)
struct CodexThreadMetadataScanLinuxTests {
    @Test(arguments: [0, 1, 2])
    func `metadata scan reads user config once and lists each SQLite home once`(homeCount: Int) throws {
        let root = TestFixtureScratch.root
            .appendingPathComponent("codex-metadata-scan-counts-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let codexHome = root.appendingPathComponent("codex", isDirectory: true)
        let configuredHome = root.appendingPathComponent("configured", isDirectory: true)
        let projects = ["first", "second"].map { root.appendingPathComponent($0, isDirectory: true) }
        let rollouts = (0..<(homeCount == 0 ? 0 : 20)).map { index in
            Self.rollout(id: "session-\(index)", cwd: projects[index % projects.count])
        }
        var configReads: [String] = []
        var directoryListings: [String] = []

        let metadata = LocalAgentSessionScanner.codexThreadMetadata(
            rollouts: rollouts,
            codexHomeDirectory: codexHome,
            environment: ["CODEX_SQLITE_HOME": "relative"])
        { codexHome, environment in
            CodexThreadMetadataReader.ScanResolver(
                codexHomeDirectory: codexHome,
                environment: environment,
                readConfigData: { url in
                    configReads.append(url.path)
                    return homeCount == 1 ? Data("sqlite_home = '\(configuredHome.path)'\n".utf8) : nil
                },
                listDirectory: { url in
                    directoryListings.append(url.path)
                    return []
                })
        }

        let expectedHomes: [String] = switch homeCount {
        case 0: []
        case 1: [configuredHome.path]
        default: projects.map { $0.appendingPathComponent("relative", isDirectory: true).path }
        }
        #expect(metadata.isEmpty)
        #expect(configReads == (homeCount == 0 ? [] : [codexHome.appendingPathComponent("config.toml").path]))
        #expect(directoryListings == expectedHomes)
    }

    @Test
    func `successive scans see user config state version and session index changes`() throws {
        let root = TestFixtureScratch.root
            .appendingPathComponent("codex-metadata-scan-refresh-\(UUID().uuidString)", isDirectory: true)
        let configuredHome = root.appendingPathComponent("configured", isDirectory: true)
        try FileManager.default.createDirectory(at: configuredHome, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Self.createDatabase(at: root.appendingPathComponent("state_5.sqlite"), title: "Default state")
        try Self.createDatabase(at: configuredHome.appendingPathComponent("state_5.sqlite"), title: "Configured state")

        let rollouts = [Self.rollout(id: "main", cwd: root)]
        func scan() -> CodexThreadMetadata? {
            LocalAgentSessionScanner.codexThreadMetadata(
                rollouts: rollouts,
                codexHomeDirectory: root,
                environment: [:])["main"]
        }

        #expect(scan()?.title == "Default state")
        try "sqlite_home = '\(configuredHome.path)'\n"
            .write(to: root.appendingPathComponent("config.toml"), atomically: true, encoding: .utf8)
        #expect(scan()?.title == "Configured state")
        try Self.createDatabase(at: configuredHome.appendingPathComponent("state_6.sqlite"), title: "New state version")
        #expect(scan()?.title == "New state version")
        try "{\"id\":\"main\",\"thread_name\":\"Index title\"}\n"
            .write(to: root.appendingPathComponent("session_index.jsonl"), atomically: true, encoding: .utf8)
        #expect(scan() == CodexThreadMetadata(title: "Index title", agentPath: "/fixture/agent"))
    }

    private static func rollout(id: String, cwd: URL) -> LocalAgentSessionScanner.Rollout {
        LocalAgentSessionScanner.Rollout(
            url: cwd.appendingPathComponent("\(id).jsonl"),
            modifiedAt: Date(timeIntervalSince1970: 0),
            metadata: CodexRolloutMetadata(sessionID: id, cwd: cwd.path, originator: nil, source: nil))
    }

    private static func createDatabase(at url: URL, title: String) throws {
        var database: OpaquePointer?
        let status = sqlite3_open(url.path, &database)
        defer { sqlite3_close(database) }
        try #require(status == SQLITE_OK)
        let sql = """
        CREATE TABLE threads (id TEXT PRIMARY KEY, title TEXT, agent_path TEXT);
        INSERT INTO threads VALUES ('main', '\(title)', '/fixture/agent');
        """
        try #require(sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK)
    }
}
#endif
