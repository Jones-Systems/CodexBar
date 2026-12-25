#if os(Linux)
import Foundation
import Glibc
import Testing
@testable import CodexBarCore

private func say(_ s: String) { FileHandle.standardError.write(Data(("A3 " + s + "\n").utf8)) }

@Suite(.serialized)
struct A3ScratchSession {
    private static func cli(_ body: String) throws -> (URL, URL) {
        let dir = TestFixtureScratch.root.appendingPathComponent("a3-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent("claude")
        try FakeExecutable.install(body, at: url)
        return (dir, url)
    }

    @Test(arguments: [false, true])
    func `split character at the start`(split: Bool) async throws {
        // First two bytes of U+2500, then the last byte after the session has drained the startup screen.
        let startup = split ? "printf '\\342\\224'; sleep 0.6; printf '\\200 ready\\n'" : "printf '\\342\\224\\200 ready\\n'"
        let (dir, url) = try Self.cli("""
        #!/bin/sh
        stty -echo 2>/dev/null
        \(startup)
        while read -r line; do case "$line" in *status*) echo "Account: ok done";; */exit*) exit 0;; esac; done
        """)
        defer { try? FileManager.default.removeItem(at: dir) }
        var env = ProcessInfo.processInfo.environment
        env["HOME"] = dir.path
        env["CODEXBAR_DISABLE_CLAUDE_WATCHDOG"] = "1"
        let session = ClaudeCLISession()
        let start = Date()
        do {
            let text = try await ClaudeCLISession.withStartupDelayOverrideForTesting(0.3) {
                try await session.capture(subcommand: "/status", binary: url.path, timeout: 4, environment: env,
                                          idleTimeout: 1, stopOnSubstrings: ["Account: ok done"])
            }
            say("split=\(split) ok \(text.debugDescription) in \(Date().timeIntervalSince(start))")
        } catch { say("split=\(split) ERROR \(error) in \(Date().timeIntervalSince(start))") }
        await session.reset()
    }

    @Test(arguments: [false, true])
    func `tty split at the deadline`(split: Bool) async throws {
        let tail = split ? "printf '\\342\\224'; sleep 5" : "sleep 5"
        var o = TTYCommandRunner.Options(timeout: 0.6, initialDelay: 0)
        o.extraArgs = ["-c", "echo 'https://example.test/login'; \(tail)"]
        do {
            let r = try TTYCommandRunner().run(binary: "/bin/sh", send: "", options: o)
            say("tty split=\(split) ok \(r.text.debugDescription) \(r.completion)")
        } catch { say("tty split=\(split) ERROR \(error)") }
    }
}
#endif
