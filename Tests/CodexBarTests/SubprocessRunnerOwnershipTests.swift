#if canImport(Darwin)
import Darwin
import Foundation
import Testing
@testable import CodexBarCore

/// Jones regressions for `SubprocessRunner` running over `SpawnedProcessGroup` (upstream #5465 adaptation).
/// Every child is a synthetic shell fixture; no provider CLI, account or credential is involved.
struct SubprocessRunnerOwnershipTests {
    private static let environment = ["PATH": "/usr/bin:/bin"]

    private static func makeDirectory(_ name: String) throws -> URL {
        let directory = TestFixtureScratch.root
            .appendingPathComponent("codexbar-subprocess-\(name)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func waitForFile(_ url: URL, timeout: TimeInterval = 5) async throws -> String {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if let text = try? String(contentsOf: url, encoding: .utf8),
               text.hasSuffix("\n")
            {
                return text
            }
            try await Task.sleep(for: .milliseconds(2))
        }
        throw CocoaError(.fileReadNoSuchFile, userInfo: [NSFilePathErrorKey: url.path])
    }

    private static func pids(in text: String) -> [pid_t] {
        text.split(whereSeparator: \.isWhitespace).compactMap { pid_t($0) }
    }

    private static func waitUntilGone(_ pids: [pid_t], timeout: TimeInterval = 2) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while pids.contains(where: { kill($0, 0) == 0 }), Date() < deadline {
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    /// The dedicated group is created by the spawn itself, never by a post-exec `setpgid` that can fail.
    @Test
    func `child leads a process group created at spawn`() async throws {
        let result = try await SubprocessRunner.run(
            binary: "/bin/sh",
            arguments: ["-c", #"printf '%s %s\n' "$$" "$(/bin/ps -o pgid= -p $$ | /usr/bin/tr -d ' ')""#],
            environment: Self.environment,
            timeout: 10,
            label: "spawn-group-fixture")
        let values = Self.pids(in: result.stdout)
        #expect(values.count == 2)
        let child = try #require(values.first)
        #expect(values.last == child)
        #expect(child != getpgrp())
    }

    @Test
    func `timeout cleans wrapper descendants and spares an unrelated process group`() async throws {
        let directory = try Self.makeDirectory("wrapper-timeout")
        defer { try? FileManager.default.removeItem(at: directory) }
        let pidsFile = directory.appendingPathComponent("pids.txt")

        let sentinel = Process()
        sentinel.executableURL = URL(fileURLWithPath: "/bin/sleep")
        sentinel.arguments = ["30"]
        try sentinel.run()
        let sentinelPID = sentinel.processIdentifier
        #expect(setpgid(sentinelPID, sentinelPID) == 0 || getpgid(sentinelPID) == sentinelPID)
        defer {
            if sentinel.isRunning { sentinel.terminate() }
        }

        // A launcher wrapper (like a fleet wrapper script) that ignores TERM and runs the real CLI as a child,
        // which in turn starts its own helper.
        let script = """
        trap '' TERM
        /bin/sh -c 'trap "" TERM; /bin/sleep 30 & printf "%s %s\\n" "$$" "$!" > "$1"; wait' wrapped '\(pidsFile.path)' &
        wait
        """
        let start = Date()
        #if DEBUG
        let timeouts = AsyncStream.makeStream(of: (@Sendable () -> Void).self)
        let scheduleTimeout: SubprocessRunner.TimeoutScheduler = { _, fire in
            timeouts.continuation.yield(fire)
        }
        let runTask = Task {
            defer { timeouts.continuation.finish() }
            return try await SubprocessRunner.$scheduleTimeoutForTesting.withValue(scheduleTimeout) {
                try await SubprocessRunner.run(
                    binary: "/bin/sh",
                    arguments: ["-c", script],
                    environment: Self.environment,
                    timeout: 15,
                    label: "wrapper-timeout-fixture")
            }
        }
        defer { runTask.cancel() }
        var iterator = timeouts.stream.makeAsyncIterator()
        let fireTimeout = try #require(await iterator.next())
        _ = try await Self.waitForFile(pidsFile)
        Thread.detachNewThread { fireTimeout() }
        await #expect(throws: SubprocessRunnerError.self) {
            try await runTask.value
        }
        #else
        await #expect(throws: SubprocessRunnerError.self) {
            try await SubprocessRunner.run(
                binary: "/bin/sh",
                arguments: ["-c", script],
                environment: Self.environment,
                timeout: 1,
                label: "wrapper-timeout-fixture")
        }
        #endif
        #expect(Date().timeIntervalSince(start) < 5)

        let descendants = try Self.pids(in: String(contentsOf: pidsFile, encoding: .utf8))
        #expect(descendants.count == 2)
        defer {
            for pid in descendants {
                _ = kill(pid, SIGKILL)
            }
        }
        try await Self.waitUntilGone(descendants)
        for pid in descendants {
            #expect(kill(pid, 0) != 0, "Wrapper descendant \(pid) survived the timeout")
        }
        #expect(sentinel.isRunning)
        #expect(getpgid(sentinelPID) == sentinelPID)
    }

    /// Before: Foundation `Process` already made the child a group leader, so the runner's `setpgid` failed with
    /// EACCES and it recorded no group. Timeout cleanup then walked only the live tree and missed group members
    /// whose launcher shell had already exited.
    @Test
    func `timeout cleans group members orphaned by an exited launcher shell`() async throws {
        let directory = try Self.makeDirectory("orphan-timeout")
        defer { try? FileManager.default.removeItem(at: directory) }
        let pidFile = directory.appendingPathComponent("orphan.pid")
        let script = """
        /bin/sh -c '/bin/sleep 30 & printf "%s\\n" "$!" > "$1.tmp"' launcher '\(pidFile.path)'
        /bin/mv '\(pidFile.path).tmp' '\(pidFile.path)'
        exec /bin/sleep 30
        """

        #if DEBUG
        let timeouts = AsyncStream.makeStream(of: (@Sendable () -> Void).self)
        let scheduleTimeout: SubprocessRunner.TimeoutScheduler = { _, fire in
            timeouts.continuation.yield(fire)
        }
        let runTask = Task {
            defer { timeouts.continuation.finish() }
            return try await SubprocessRunner.$scheduleTimeoutForTesting.withValue(scheduleTimeout) {
                try await SubprocessRunner.run(
                    binary: "/bin/sh",
                    arguments: ["-c", script],
                    environment: Self.environment,
                    timeout: 15,
                    label: "orphan-timeout-fixture")
            }
        }
        defer { runTask.cancel() }
        var iterator = timeouts.stream.makeAsyncIterator()
        let fireTimeout = try #require(await iterator.next())
        _ = try await Self.waitForFile(pidFile)
        Thread.detachNewThread { fireTimeout() }
        await #expect(throws: SubprocessRunnerError.self) {
            try await runTask.value
        }
        #else
        await #expect(throws: SubprocessRunnerError.self) {
            try await SubprocessRunner.run(
                binary: "/bin/sh",
                arguments: ["-c", script],
                environment: Self.environment,
                timeout: 1,
                label: "orphan-timeout-fixture")
        }
        #endif

        let orphan = try #require(Self.pids(in: String(contentsOf: pidFile, encoding: .utf8)).first)
        defer { _ = kill(orphan, SIGKILL) }
        try await Self.waitUntilGone([orphan])
        #expect(kill(orphan, 0) != 0, "Orphaned group member \(orphan) survived the timeout")
    }

    @Test
    func `cancellation reaps the child and terminates its group`() async throws {
        let directory = try Self.makeDirectory("cancel")
        defer { try? FileManager.default.removeItem(at: directory) }
        let pidsFile = directory.appendingPathComponent("pids.txt")
        let script = #"/bin/sleep 30 & printf '%s %s\n' "$$" "$!" > "$1"; wait"#

        let task = Task {
            try await SubprocessRunner.run(
                binary: "/bin/sh",
                arguments: ["-c", script, "cancel-fixture", pidsFile.path],
                environment: Self.environment,
                timeout: 30,
                label: "cancel-fixture")
        }
        let values = try await Self.pids(in: Self.waitForFile(pidsFile))
        #expect(values.count == 2)
        defer {
            for pid in values {
                _ = kill(pid, SIGKILL)
            }
        }
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }

        // The runner joins cleanup and reaps the root before returning, so neither PID remains.
        for pid in values {
            #expect(kill(pid, 0) != 0, "Cancelled process \(pid) survived")
        }
        let root = try #require(values.first)
        #expect(waitpid(root, nil, WNOHANG) == -1 && errno == ECHILD)
    }

    @Test
    func `pipe input and working directory reach the child`() async throws {
        let directory = try Self.makeDirectory("stdin-cwd")
        defer { try? FileManager.default.removeItem(at: directory) }
        let input = Pipe()
        input.fileHandleForWriting.write(Data("from-stdin\n".utf8))
        try input.fileHandleForWriting.close()

        let result = try await SubprocessRunner.run(
            binary: "/bin/sh",
            arguments: ["-c", "pwd -P; /bin/cat"],
            environment: Self.environment,
            timeout: 10,
            standardInput: input,
            currentDirectoryURL: directory,
            label: "stdin-cwd-fixture")
        #expect(result.stdout == "\(directory.resolvingSymlinksInPath().path)\nfrom-stdin\n")
    }

    @Test
    func `null device input and non zero exit status are preserved`() async throws {
        let result = try await SubprocessRunner.run(
            binary: "/bin/sh",
            arguments: ["-c", "/bin/cat; echo done; exit 7"],
            environment: Self.environment,
            timeout: 10,
            standardInput: FileHandle.nullDevice,
            acceptsNonZeroExit: true,
            label: "null-stdin-fixture")
        #expect(result.stdout == "done\n")
        #expect(result.exitCode == 7)
    }
}
#endif
