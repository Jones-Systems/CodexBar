import Foundation
import Testing
@testable import CodexBarCore

/// Reader tests use fake executables only: no real
/// claude-swap install, no credentials, no Keychain access.
struct ClaudeSwapAccountReaderTests {
    private func makeFakeExecutable(_ script: String) throws -> String {
        let directory = TestFixtureScratch.root
            .appendingPathComponent("claude-swap-reader-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let url = directory.appendingPathComponent("cswap")
        try "#!/bin/sh\n\(script)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url.path
    }

    @Test
    func `reads and parses a schema v1 list from the executable`() async throws {
        let path = try self.makeFakeExecutable("""
        [ "$1" = "--list" ] || exit 2
        [ "$2" = "--json" ] || exit 2
        cat <<'EOF'
        {"schemaVersion": 1, "activeAccountNumber": 1, "accounts": [
          {"number": 1, "email": "a@b.c", "active": true, "usageStatus": "ok",
           "usage": {
             "fiveHour": {"pct": 12.5},
             "scoped": [{"pct": 33.0, "name": "Fable", "resetsAt": "2026-07-21T08:00:00Z"}]
           }}
        ]}
        EOF
        """)

        let list = try await ClaudeSwapAccountReader.readAccountList(executablePath: path)
        #expect(list.activeAccountNumber == 1)
        #expect(list.accounts.first?.fiveHour?.usedPercent == 12.5)
        #expect(list.accounts.first?.scoped == [
            ClaudeSwapScopedUsageWindow(
                name: "Fable",
                usedPercent: 33,
                resetsAt: Date(timeIntervalSince1970: 1_784_620_800)),
        ])
    }

    @Test
    func `surfaces the error envelope from a non zero exit`() async throws {
        let path = try self.makeFakeExecutable("""
        echo '{"schemaVersion": 1, "error": {"type": "SwitchError", "message": "store locked"}}'
        exit 1
        """)

        await #expect(throws: ClaudeSwapListParserError.reportedError(type: "SwitchError", message: "store locked")) {
            try await ClaudeSwapAccountReader.readAccountList(executablePath: path)
        }
    }

    private func waitForFile(_ url: URL, timeout: TimeInterval = 5) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while !FileManager.default.fileExists(atPath: url.path) {
            guard Date() < deadline else {
                Issue.record("Timed out waiting for \(url.lastPathComponent)")
                return
            }
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    @Test
    func `terminates executables that exceed the timeout`() async throws {
        let ready = TestFixtureScratch.root
            .appendingPathComponent("claude-swap-timeout-ready-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: ready) }
        let path = try self.makeFakeExecutable("""
        : > '\(ready.path)'
        exec sleep 30
        """)

        #if DEBUG
        let timeouts = AsyncStream.makeStream(of: (@Sendable () -> Void).self)
        let scheduleTimeout: SubprocessRunner.TimeoutScheduler = { _, fire in
            timeouts.continuation.yield(fire)
        }
        let task = Task {
            defer { timeouts.continuation.finish() }
            return try await SubprocessRunner.$scheduleTimeoutForTesting.withValue(scheduleTimeout) {
                try await ClaudeSwapAccountReader.readAccountList(executablePath: path, timeout: 15)
            }
        }
        defer { task.cancel() }
        var iterator = timeouts.stream.makeAsyncIterator()
        let fireTimeout = try #require(await iterator.next())
        try await self.waitForFile(ready)
        Thread.detachNewThread { fireTimeout() }
        await #expect(throws: (any Error).self) {
            try await task.value
        }
        #else
        await #expect(throws: (any Error).self) {
            try await ClaudeSwapAccountReader.readAccountList(executablePath: path, timeout: 0.5)
        }
        #endif
    }

    @Test
    func `rejects oversized output before parsing`() async throws {
        let path = try self.makeFakeExecutable("""
        /usr/bin/awk 'BEGIN {
          s = "{\\"filler\\": \\"AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA\\"}"
          for (i = 0; i < 5000; i++) printf "%s", s
        }'
        """)

        await #expect(throws: (any Error).self) {
            try await ClaudeSwapAccountReader.readAccountList(executablePath: path)
        }
    }

    @Test
    func `fails cleanly when the executable is missing`() async throws {
        await #expect(throws: (any Error).self) {
            try await ClaudeSwapAccountReader.readAccountList(
                executablePath: "/nonexistent/path/to/cswap")
        }
        await #expect(throws: ClaudeSwapAccountReaderError.self) {
            try await ClaudeSwapAccountReader.readAccountList(executablePath: "   ")
        }
    }

    @Test
    func `reads the executable version`() async throws {
        let path = try self.makeFakeExecutable("""
        [ "$1" = "--version" ] || exit 2
        echo 'cswap 0.16.0'
        """)

        let version = await ClaudeSwapAccountReader.readVersion(executablePath: path)
        #expect(version == "0.16.0")
    }

    @Test
    func `switches only by validated numeric slot with fixed arguments`() async throws {
        let path = try self.makeFakeExecutable("""
        [ "$1" = "--switch-to" ] || exit 2
        [ "$2" = "7" ] || exit 2
        [ "$3" = "--json" ] || exit 2
        [ -z "$4" ] || exit 2
        echo '{"schemaVersion":1,"switched":true,"from":{"number":1},"to":{"number":7},"reason":"switched"}'
        """)

        let result = try await ClaudeSwapAccountReader.switchAccount(
            executablePath: path,
            accountNumber: 7)

        #expect(result.switched)
        #expect(result.fromAccountNumber == 1)
        #expect(result.toAccountNumber == 7)
    }

    @Test
    func `rejects switch result for another slot`() async throws {
        let path = try self.makeFakeExecutable("""
        echo '{"schemaVersion":1,"switched":true,"from":{"number":1},"to":{"number":8},"reason":"switched"}'
        """)

        await #expect(throws: ClaudeSwapSwitchParserError.mismatchedTarget(expected: 7, actual: 8)) {
            try await ClaudeSwapAccountReader.switchAccount(executablePath: path, accountNumber: 7)
        }
    }

    @Test
    func `surfaces switch error envelope from non zero exit`() async throws {
        let path = try self.makeFakeExecutable("""
        echo '{"schemaVersion":1,"error":{"type":"SwitchError","message":"credentials missing"}}'
        exit 1
        """)

        await #expect(throws: ClaudeSwapSwitchParserError.reportedError(
            type: "SwitchError",
            message: "credentials missing"))
        {
            try await ClaudeSwapAccountReader.switchAccount(executablePath: path, accountNumber: 2)
        }
    }

    @Test
    func `started credential switch reaches natural exit after caller cancellation`() async throws {
        let started = TestFixtureScratch.root
            .appendingPathComponent("claude-swap-switch-started-\(UUID().uuidString)")
        let release = TestFixtureScratch.root
            .appendingPathComponent("claude-swap-switch-release-\(UUID().uuidString)")
        let marker = TestFixtureScratch.root
            .appendingPathComponent("claude-swap-switch-finished-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: started)
            try? FileManager.default.removeItem(at: release)
            try? FileManager.default.removeItem(at: marker)
        }
        let path = try self.makeFakeExecutable("""
        : > '\(started.path)'
        i=0
        while [ ! -e '\(release.path)' ] && [ "$i" -lt 2000 ]; do /bin/sleep 0.005; i=$((i + 1)); done
        : > '\(marker.path)'
        echo '{"schemaVersion":1,"switched":true,"from":{"number":1},"to":{"number":2},"reason":"switched"}'
        """)
        let task = Task {
            try await ClaudeSwapAccountReader.switchAccount(executablePath: path, accountNumber: 2)
        }
        defer {
            try? Data().write(to: release)
            task.cancel()
        }

        try await self.waitForFile(started)
        task.cancel()
        await Task.yield()
        try Data().write(to: release)
        let result = try await task.value

        #expect(result.switched)
        #expect(FileManager.default.fileExists(atPath: marker.path))
    }

    @Test
    func `version probe returns nil when the executable fails`() async throws {
        let path = try self.makeFakeExecutable("exit 3")

        let version = await ClaudeSwapAccountReader.readVersion(executablePath: path)
        #expect(version == nil)
    }

    @Test
    func `cancellation during version probe prevents account list launch`() async throws {
        let started = TestFixtureScratch.root
            .appendingPathComponent("claude-swap-version-started-\(UUID().uuidString)")
        let marker = TestFixtureScratch.root
            .appendingPathComponent("claude-swap-list-launched-\(UUID().uuidString)")
        defer {
            try? FileManager.default.removeItem(at: started)
            try? FileManager.default.removeItem(at: marker)
        }
        let path = try self.makeFakeExecutable("""
        if [ "$1" = "--version" ]; then
          : > '\(started.path)'
          exec sleep 30
        fi
        : > '\(marker.path)'
        echo '{"schemaVersion":1,"activeAccountNumber":null,"accounts":[]}'
        """)
        let task = Task {
            _ = await ClaudeSwapAccountReader.readVersion(executablePath: path)
            return try await ClaudeSwapAccountReader.readAccountList(executablePath: path)
        }

        try await self.waitForFile(started)
        task.cancel()

        await #expect(throws: CancellationError.self) {
            try await task.value
        }
        #expect(!FileManager.default.fileExists(atPath: marker.path))
    }

    @Test
    func `expands tilde in configured paths`() throws {
        let resolved = try ClaudeSwapAccountReader.resolvedExecutablePath("~/bin/cswap")
        #expect(resolved.hasPrefix("/"))
        #expect(!resolved.contains("~"))
        #expect(resolved.hasSuffix("/bin/cswap"))
    }
}
