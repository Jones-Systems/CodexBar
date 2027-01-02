#if canImport(Darwin)
import Darwin
import Foundation
import Testing
@testable import CodexBarCore

struct ClaudeCLISleepInhibitorTests {
    private static let escapedGroupHelperSource = #"""
    #include <signal.h>
    #include <stdio.h>
    #include <stdlib.h>
    #include <string.h>
    #include <unistd.h>

    int main(int argc, char **argv) {
        if (argc != 3) { return 2; }
        signal(SIGTERM, SIG_IGN);
        pid_t target = (pid_t)strtol(argv[1], NULL, 10);
        if (target <= 0 || setpgid(0, target) != 0) { return 3; }
        size_t len = strlen(argv[2]) + 5;
        char *tmp = malloc(len);
        if (!tmp) { return 4; }
        snprintf(tmp, len, "%s.tmp", argv[2]);
        FILE *f = fopen(tmp, "w");
        if (!f) { free(tmp); return 5; }
        if (fprintf(f, "%d %d\n", (int)getpid(), (int)getpgrp()) < 0 || fclose(f) != 0) {
            unlink(tmp);
            free(tmp);
            return 6;
        }
        if (rename(tmp, argv[2]) != 0) {
            unlink(tmp);
            free(tmp);
            return 7;
        }
        free(tmp);
        unsigned int remaining = 30;
        while (remaining > 0) { remaining = sleep(remaining); }
        return 0;
    }
    """#

    /// Compiles the tiny C helper once per test process so escaped-group readiness is fast and atomic.
    private static let builtEscapedGroupHelper = Task<URL, any Error> {
        let directory = TestFixtureScratch.root
            .appendingPathComponent("codexbar-escaped-helper-build-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let sourceURL = directory.appendingPathComponent("escaped_group_helper.c")
        let outputURL = directory.appendingPathComponent("escaped_group_helper")
        try Self.escapedGroupHelperSource.write(to: sourceURL, atomically: true, encoding: .utf8)

        let compiler = Process()
        compiler.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        compiler.arguments = ["clang", "-O0", sourceURL.path, "-o", outputURL.path]
        try compiler.run()
        defer { if compiler.isRunning { compiler.terminate() } }
        try await ClaudeWatchdogTests.waitForExit(compiler, timeout: 60)
        guard compiler.terminationStatus == 0 else {
            throw CocoaError(.executableLoad, userInfo: [NSFilePathErrorKey: sourceURL.path])
        }
        return outputURL
    }

    @Test(arguments: [false, true])
    func `passive captures release only caffeinate in their owned process groups`(useWatchdog: Bool) async throws {
        let directory = TestFixtureScratch.root
            .appendingPathComponent("codexbar-sleep-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let companion = directory.appendingPathComponent("caffeinate")
        try FileManager.default.createSymbolicLink(atPath: companion.path, withDestinationPath: "/bin/sleep")
        let scriptName = useWatchdog ? "claude" : "synthetic-claude"
        let script = directory.appendingPathComponent(scriptName)
        try """
        #!/bin/sh
        while IFS= read -r line; do
          case "$line" in
            *"/status"*)
              /usr/bin/caffeinate -i -t 30 &
              inhibitor=$!
              '\(companion.path)' 30 &
              companion=$!
              while kill -0 "$inhibitor" 2>/dev/null; do
                case "$(/bin/ps -o comm= -p "$inhibitor" 2>/dev/null)" in
                  *caffeinate*) break ;;
                esac
                /bin/sleep 0.01
              done
              printf 'Probe ready: %s %s %s %s [DONE]\\n' "$$" "$PPID" "$inhibitor" "$companion"
              ;;
            *"/exit"*)
              exit 0
              ;;
          esac
        done
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        var environment: [String: String] = ["PATH": "/usr/bin:/bin", "HOME": directory.path]
        if useWatchdog {
            let watchdogURL = try await ClaudeWatchdogTests.buildWatchdogExecutable(in: directory)
            environment["CODEXBAR_HELPER_CODEXBARCLAUDEWATCHDOG"] = watchdogURL.path
        }

        // A real executable in a separate synthetic group proves the group boundary, without a live account.
        let outside = Process()
        outside.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        outside.arguments = ["-i", "-t", 30.description]
        try outside.run()
        defer {
            if outside.isRunning { outside.terminate() }
        }
        let session = ClaudeCLISession()
        try await ClaudeCLISession.withStartupDelayOverrideForTesting(0) {
            do {
                var previousGroup: pid_t?
                for _ in 0..<2 {
                    let output = try await session.capture(
                        subcommand: "/status",
                        binary: script.path,
                        timeout: 8,
                        environment: environment,
                        idleTimeout: nil,
                        stopOnSubstrings: ["[DONE]"],
                        settleAfterStop: 0)
                    let line = try #require(
                        output.components(separatedBy: "\n")
                            .first { $0.contains("Probe ready: ") && $0.contains("[DONE]") })
                    let pids = line.split(separator: " ")
                        .compactMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                    #expect(pids.count == 4)
                    let claudePID = try #require(pids.first)
                    let parentPID = try #require(pids.dropFirst().first)
                    let inhibitor = try #require(pids.dropFirst(2).first)
                    let companionPID = try #require(pids.last)
                    let claudeGroup = getpgid(claudePID)
                    if let previousGroup { #expect(claudeGroup == previousGroup) }
                    previousGroup = claudeGroup
                    #expect(claudeGroup == claudePID)
                    if useWatchdog {
                        #expect(getpgid(parentPID) == parentPID)
                        #expect(claudeGroup != getpgid(parentPID))
                    }
                    #expect(getpgid(companionPID) == claudeGroup)
                    #expect(getpgid(outside.processIdentifier) != claudeGroup)
                    let deadline = Date().addingTimeInterval(1)
                    while DarwinProcessEnumerator.executablePath(pid: inhibitor) == "/usr/bin/caffeinate",
                          Date() < deadline
                    {
                        try await Task.sleep(for: .milliseconds(20))
                    }
                    #expect(DarwinProcessEnumerator.executablePath(pid: inhibitor) != "/usr/bin/caffeinate")
                    #expect(kill(companionPID, 0) == 0)
                    #expect(outside.isRunning)
                }
                await session.reset()
            } catch {
                await session.reset()
                throw error
            }
        }
    }

    @Test
    func `session reset reaps watchdog child group and spares an unrelated isolated group`() async throws {
        let directory = TestFixtureScratch.root
            .appendingPathComponent("codexbar-reap-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let watchdogURL = try await ClaudeWatchdogTests.buildWatchdogExecutable(in: directory)
        let script = directory.appendingPathComponent("claude")
        try """
        #!/bin/sh
        trap '' TERM
        /bin/sleep 30 &
        descendant=$!
        while IFS= read -r line; do
          case "$line" in
            *"/status"*)
              printf 'Probe ready: %s %s [DONE]\\n' "$$" "$descendant"
              ;;
          esac
        done
        /bin/sleep 30
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        let unrelated = try IsolatedGroupChild(executablePath: "/usr/bin/caffeinate", arguments: ["-i", "-t", "30"])
        defer { unrelated.terminateAndReap() }
        #expect(getpgid(unrelated.pid) == unrelated.pid)

        let environment: [String: String] = [
            "PATH": "/usr/bin:/bin",
            "HOME": directory.path,
            "CODEXBAR_HELPER_CODEXBARCLAUDEWATCHDOG": watchdogURL.path,
        ]
        let session = ClaudeCLISession()
        try await ClaudeCLISession.withStartupDelayOverrideForTesting(0) {
            do {
                let output = try await session.capture(
                    subcommand: "/status",
                    binary: script.path,
                    timeout: 8,
                    environment: environment,
                    idleTimeout: nil,
                    stopOnSubstrings: ["[DONE]"],
                    settleAfterStop: 0)
                let line = try #require(
                    output.components(separatedBy: "\n")
                        .first { $0.contains("Probe ready: ") && $0.contains("[DONE]") })
                let pids = line.split(separator: " ")
                    .compactMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                #expect(pids.count == 2)
                let claudePID = try #require(pids.first)
                let descendantPID = try #require(pids.last)
                #expect(kill(claudePID, 0) == 0)
                #expect(kill(descendantPID, 0) == 0)
                #expect(unrelated.isRunning)

                await session.reset()

                let deadline = Date().addingTimeInterval(2.0)
                while kill(claudePID, 0) == 0 || kill(descendantPID, 0) == 0, Date() < deadline {
                    try await Task.sleep(for: .milliseconds(25))
                }
                #expect(kill(claudePID, 0) != 0)
                #expect(kill(descendantPID, 0) != 0)
                #expect(unrelated.isRunning)
            } catch {
                await session.reset()
                throw error
            }
        }
    }

    @Test(arguments: [false, true])
    func `passive capture releases owned caffeinate after intermediate launcher shell exits`(
        useWatchdog: Bool) async throws
    {
        let directory = TestFixtureScratch.root
            .appendingPathComponent("codexbar-orphan-inhibitor-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let inhibitorFile = directory.appendingPathComponent("inhibitor.pid")
        let scriptName = useWatchdog ? "claude" : "synthetic-claude"
        let script = directory.appendingPathComponent(scriptName)
        try """
        #!/bin/sh
        while IFS= read -r line; do
          case "$line" in
            *"/status"*)
              /bin/sh -c '/usr/bin/caffeinate -i -t 30 >/dev/null 2>&1 & printf "%s\\n" "$!" > "\(inhibitorFile.path)"'
              inhibitor=$(/bin/cat "\(inhibitorFile.path)")
              while kill -0 "$inhibitor" 2>/dev/null; do
                case "$(/bin/ps -o comm= -p "$inhibitor" 2>/dev/null)" in
                  *caffeinate*) break ;;
                esac
                /bin/sleep 0.01
              done
              ppid=$(/bin/ps -o ppid= -p "$inhibitor" | /usr/bin/tr -d ' ')
              printf 'Probe ready: %s %s [DONE]\\n' "$inhibitor" "$ppid"
              ;;
            *"/exit"*)
              exit 0
              ;;
          esac
        done
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        var environment: [String: String] = ["PATH": "/usr/bin:/bin", "HOME": directory.path]
        if useWatchdog {
            let watchdogURL = try await ClaudeWatchdogTests.buildWatchdogExecutable(in: directory)
            environment["CODEXBAR_HELPER_CODEXBARCLAUDEWATCHDOG"] = watchdogURL.path
        }

        let outside = Process()
        outside.executableURL = URL(fileURLWithPath: "/usr/bin/caffeinate")
        outside.arguments = ["-i", "-t", "30"]
        try outside.run()
        defer {
            if outside.isRunning { outside.terminate() }
        }

        let session = ClaudeCLISession()
        try await ClaudeCLISession.withStartupDelayOverrideForTesting(0) {
            do {
                let output = try await session.capture(
                    subcommand: "/status",
                    binary: script.path,
                    timeout: 8,
                    environment: environment,
                    idleTimeout: nil,
                    stopOnSubstrings: ["[DONE]"],
                    settleAfterStop: 0)
                let line = try #require(
                    output.components(separatedBy: "\n")
                        .first { $0.contains("Probe ready: ") && $0.contains("[DONE]") })
                let values = line.split(separator: " ")
                    .compactMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                #expect(values.count == 2)
                let inhibitorPID = try #require(values.first)
                let inhibitorPPID = try #require(values.last)
                #expect(inhibitorPPID == 1)

                let deadline = Date().addingTimeInterval(1.0)
                while DarwinProcessEnumerator.executablePath(pid: inhibitorPID) == "/usr/bin/caffeinate",
                      Date() < deadline
                {
                    try await Task.sleep(for: .milliseconds(20))
                }
                #expect(DarwinProcessEnumerator.executablePath(pid: inhibitorPID) != "/usr/bin/caffeinate")
                #expect(outside.isRunning)
                await session.reset()
            } catch {
                await session.reset()
                throw error
            }
        }
    }

    @Test
    func `session reset terminates escaped descendant without signaling external group sentinel`() async throws {
        let directory = TestFixtureScratch.root
            .appendingPathComponent("codexbar-escaped-group-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let watchdogURL = try await ClaudeWatchdogTests.buildWatchdogExecutable(in: directory)
        let escapedHelperURL = try await Self.builtEscapedGroupHelper.value
        // Outlives the longest wait for the child below, placed atomically into its own process group at spawn.
        let sentinel = try IsolatedGroupChild(executablePath: "/bin/sleep", arguments: ["120"])
        defer { sentinel.terminateAndReap() }
        let sentinelPID = sentinel.pid
        #expect(getpgid(sentinelPID) == sentinelPID)

        let escapedFile = directory.appendingPathComponent("escaped.txt")
        let script = directory.appendingPathComponent("claude")
        try """
        #!/bin/sh
        trap '' TERM
        while IFS= read -r line; do
          case "$line" in
            *"/status"*)
              '\(escapedHelperURL.path)' "\(sentinelPID)" "\(escapedFile.path)" >/dev/null 2>&1 &
              child=$!
              while [ ! -s "\(escapedFile.path)" ]; do
                kill -0 "$child" 2>/dev/null || exit 1
                /bin/sleep 0.02
              done
              escaped_info=$(/bin/cat "\(escapedFile.path)")
              printf 'Probe ready: %s %s [DONE]\\n' "$$" "$escaped_info"
              ;;
          esac
        done
        /bin/sleep 30
        """.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: script.path)

        let environment: [String: String] = [
            "PATH": "/usr/bin:/bin",
            "HOME": directory.path,
            "CODEXBAR_HELPER_CODEXBARCLAUDEWATCHDOG": watchdogURL.path,
        ]
        let session = ClaudeCLISession()
        try await ClaudeCLISession.withStartupDelayOverrideForTesting(0) {
            do {
                let output = try await session.capture(
                    subcommand: "/status",
                    binary: script.path,
                    timeout: 60,
                    environment: environment,
                    idleTimeout: nil,
                    stopOnSubstrings: ["[DONE]"],
                    settleAfterStop: 0)
                let line = try #require(
                    output.components(separatedBy: "\n")
                        .first { $0.contains("Probe ready: ") && $0.contains("[DONE]") })
                let values = line.split(separator: " ")
                    .compactMap { Int32($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
                #expect(values.count == 3)
                let claudePID = try #require(values.first)
                let escapedPID = try #require(values.dropFirst().first)
                let escapedPGID = try #require(values.last)
                #expect(escapedPGID == sentinelPID)
                #expect(getpgid(escapedPID) == sentinelPID)
                #expect(getpgid(sentinelPID) == sentinelPID)
                #expect(kill(claudePID, 0) == 0)
                #expect(kill(escapedPID, 0) == 0)
                #expect(sentinel.isRunning)

                await session.reset()

                let deadline = Date().addingTimeInterval(2.0)
                while kill(claudePID, 0) == 0 || kill(escapedPID, 0) == 0, Date() < deadline {
                    try await Task.sleep(for: .milliseconds(25))
                }
                #expect(kill(claudePID, 0) != 0)
                #expect(kill(escapedPID, 0) != 0)
                #expect(sentinel.isRunning)
                #expect(kill(sentinelPID, 0) == 0)
            } catch {
                await session.reset()
                throw error
            }
        }
    }
}

/// Spawns a child atomically into its own process group (`pgid == pid`) with `/dev/null` stdio and CLOEXEC defaults,
/// avoiding the post-`execve` `setpgid` `EACCES` race of `Foundation.Process`.
private final class IsolatedGroupChild {
    let pid: pid_t
    private var reaped = false

    init(executablePath: String, arguments: [String]) throws {
        var attr: posix_spawnattr_t?
        let initAttrRC = posix_spawnattr_init(&attr)
        guard initAttrRC == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: initAttrRC) ?? .EIO)
        }
        defer { posix_spawnattr_destroy(&attr) }
        var emptySignals = sigset_t()
        sigemptyset(&emptySignals)
        let flags = Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK)
        for rc in [
            posix_spawnattr_setflags(&attr, flags),
            posix_spawnattr_setpgroup(&attr, 0),
            posix_spawnattr_setsigmask(&attr, &emptySignals),
        ] where rc != 0 {
            throw POSIXError(POSIXErrorCode(rawValue: rc) ?? .EIO)
        }

        var fileActions: posix_spawn_file_actions_t?
        let initActionsRC = posix_spawn_file_actions_init(&fileActions)
        guard initActionsRC == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: initActionsRC) ?? .EIO)
        }
        defer { posix_spawn_file_actions_destroy(&fileActions) }
        for descriptor in [STDIN_FILENO, STDOUT_FILENO, STDERR_FILENO] {
            let mode = descriptor == STDIN_FILENO ? O_RDONLY : O_WRONLY
            let openRC = posix_spawn_file_actions_addopen(&fileActions, descriptor, "/dev/null", mode, 0)
            guard openRC == 0 else {
                throw POSIXError(POSIXErrorCode(rawValue: openRC) ?? .EIO)
            }
        }

        var argv = ([executablePath] + arguments).map { strdup($0) }
        argv.append(nil)
        defer {
            for pointer in argv {
                if let pointer { free(pointer) }
            }
        }

        var spawnedPID: pid_t = 0
        let rc = argv.withUnsafeMutableBufferPointer { buffer in
            posix_spawn(&spawnedPID, executablePath, &fileActions, &attr, buffer.baseAddress, environ)
        }
        guard rc == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: rc) ?? .EIO)
        }
        self.pid = spawnedPID
    }

    var isRunning: Bool {
        guard !self.reaped else { return false }
        var status: Int32 = 0
        let result = waitpid(self.pid, &status, WNOHANG)
        if result == 0 {
            return true
        }
        if result == self.pid || (result < 0 && errno == ECHILD) {
            self.reaped = true
        }
        return false
    }

    func terminateAndReap() {
        guard !self.reaped else { return }
        _ = kill(self.pid, SIGTERM)
        var status: Int32 = 0
        let deadline = Date().addingTimeInterval(1.0)
        while Date() < deadline {
            let result = waitpid(self.pid, &status, WNOHANG)
            if result == self.pid || (result < 0 && errno == ECHILD) {
                self.reaped = true
                return
            }
            usleep(10000)
        }
        _ = kill(self.pid, SIGKILL)
        while true {
            let result = waitpid(self.pid, &status, 0)
            if result == self.pid || (result < 0 && errno != EINTR) {
                self.reaped = true
                return
            }
        }
    }
}
#endif
