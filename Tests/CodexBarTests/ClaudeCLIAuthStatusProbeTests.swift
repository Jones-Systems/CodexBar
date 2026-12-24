import Foundation
import Testing
@testable import CodexBarCore

struct ClaudeCLIAuthStatusProbeTests {
    @Test
    func `parses logged in status`() {
        #expect(ClaudeCLIAuthStatusProbe.parseLoggedIn(#"{"loggedIn":true,"authMethod":"claude.ai"}"#))
    }

    @Test
    func `rejects logged out and malformed status`() {
        #expect(!ClaudeCLIAuthStatusProbe.parseLoggedIn(#"{"loggedIn":false,"authMethod":"none"}"#))
        #expect(!ClaudeCLIAuthStatusProbe.parseLoggedIn("not-json"))
        #expect(!ClaudeCLIAuthStatusProbe.parseLoggedIn(#"{"authMethod":"none"}"#))
        #expect(ClaudeCLIAuthStatusProbe.parseStatus(#"{"loggedIn":false}"#) == .loggedOut)
        #expect(ClaudeCLIAuthStatusProbe.parseStatus("not-json") == nil)
    }

    @Test
    func `auth status uses the Claude owner working directory for relative profiles`() async throws {
        let root = TestFixtureScratch.root
            .appendingPathComponent("ClaudeCLIAuthStatusProbe-\(UUID().uuidString)", isDirectory: true)
        let workingDirectory = root.appendingPathComponent("probe", isDirectory: true)
        let profile = workingDirectory.appendingPathComponent("relative-profile", isDirectory: true)
        let invocationLog = root.appendingPathComponent("invocation.log")
        let binary = root.appendingPathComponent("claude")
        try FileManager.default.createDirectory(at: profile, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: profile.appendingPathComponent(".config.json"))
        defer { try? FileManager.default.removeItem(at: root) }

        let script = """
        #!/bin/sh
        if [ -f "$CLAUDE_CONFIG_DIR/.config.json" ]; then
          FOUND=yes
        else
          FOUND=no
        fi
        printf '%s|%s\n' "$PWD" "$FOUND" > '\(invocationLog.path)'
        printf '%s\n' '{"loggedIn":true,"authMethod":"claude.ai"}'
        """
        try script.write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)

        let loggedIn = await ClaudeCLIAuthStatusProbe.isLoggedIn(
            binary: binary.path,
            environment: [ClaudeConfigPaths.configDirectoryEnvironmentKey: "relative-profile"],
            workingDirectory: workingDirectory)

        #expect(loggedIn)
        #expect(try String(contentsOf: invocationLog, encoding: .utf8) == "\(workingDirectory.path)|yes\n")
    }

    @Test
    func `nonzero logged out status remains definitive`() async throws {
        let root = TestFixtureScratch.root
            .appendingPathComponent("ClaudeCLIAuthStatusProbe-\(UUID().uuidString)", isDirectory: true)
        let binary = root.appendingPathComponent("claude")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try Data("#!/bin/sh\nprintf '%s\\n' '{\"loggedIn\":false}'\nexit 1\n".utf8).write(to: binary)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)

        let status = await ClaudeCLIAuthStatusProbe.authenticationStatus(
            binary: binary.path,
            environment: [:],
            workingDirectory: root)

        #expect(status == .loggedOut)
    }

    @Test
    func `slow auth checks finish saving and never overlap`() async throws {
        let (binary, events) = try Self.makeFakeClaude("""
        echo start >> events
        /bin/sleep 1
        echo saved >> events
        echo '{"loggedIn":true}'
        """)
        let root = binary.deletingLastPathComponent()
        defer { try? FileManager.default.removeItem(at: root) }

        async let first = ClaudeCLIAuthStatusProbe.authenticationStatus(
            binary: binary.path, environment: [:], workingDirectory: root, timeout: 0.3)
        async let second = ClaudeCLIAuthStatusProbe.authenticationStatus(
            binary: binary.path, environment: [:], workingDirectory: root, timeout: 0.3)

        let statuses = await [first, second]
        #expect(statuses == [.loggedIn, .loggedIn])
        #expect((try? String(contentsOf: events, encoding: .utf8)) == "start\nsaved\nstart\nsaved\n")
    }

    /// Creates a fake `claude` in its own directory; `events` is relative to that working directory.
    private static func makeFakeClaude(_ body: String) throws -> (binary: URL, events: URL) {
        let root = TestFixtureScratch.root
            .appendingPathComponent("ClaudeCLIAuthStatusProbe-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let binary = root.appendingPathComponent("claude")
        try "#!/bin/sh\n\(body)\n".write(to: binary, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: binary.path)
        return (binary, root.appendingPathComponent("events"))
    }
}
