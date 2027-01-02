import Foundation
import Testing
@testable import CodexBarCore
#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif

#if DEBUG
extension KiroStatusProbeTests {
    @Test
    func `tty runner bounds hard stop while cleaning root TERM and third generation PTY holders`() async throws {
        let childPIDFile = TestFixtureScratch.root
            .appendingPathComponent("codexbar-kiro-double-fork-\(UUID().uuidString).pid")
        let termChildPIDFile = childPIDFile.appendingPathExtension("term-child")
        let lateChildPIDFile = childPIDFile.appendingPathExtension("late-child")
        let rootTermChildPIDFile = childPIDFile.appendingPathExtension("root-term-child")
        let preKillSnapshotTriggerFile = childPIDFile.appendingPathExtension("pre-kill-snapshot")
        let fixtureReadyFile = childPIDFile.appendingPathExtension("ready")
        let beginOutputFile = childPIDFile.appendingPathExtension("begin-output")
        let cliURL = try self.makeHardStopCLI()
        defer {
            for pidFile in [childPIDFile, termChildPIDFile, lateChildPIDFile, rootTermChildPIDFile] {
                if let text = try? String(contentsOf: pidFile, encoding: .utf8),
                   let childPID = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines))
                {
                    _ = kill(childPID, SIGKILL)
                }
                try? FileManager.default.removeItem(at: pidFile)
            }
            for file in [preKillSnapshotTriggerFile, fixtureReadyFile, beginOutputFile] {
                try? FileManager.default.removeItem(at: file)
            }
            try? FileManager.default.removeItem(at: cliURL.deletingLastPathComponent())
        }

        let hardStopBudget = 3 * TestTimingBudget.slowdownFactor
        let cleanupMaxLifetime = hardStopBudget + 15
        let preKillSnapshotTriggerPath = preKillSnapshotTriggerFile.path
        let cleanupStarted = KiroTestInstantMarker()
        let releaseDiscovery = DispatchSemaphore(value: 0)
        defer { releaseDiscovery.signal() }
        #expect(!FileManager.default.fileExists(atPath: preKillSnapshotTriggerPath))
        let runnerTask = Task.detached {
            try SpawnedProcessGroup.withOutputHolderBeforeDiscoveryHookForTesting {
                _ = releaseDiscovery.wait(timeout: .now() + 20)
            } operation: {
                try SpawnedProcessGroup.withOutputHolderCleanupMaxLifetimeForTesting(cleanupMaxLifetime) {
                    try SpawnedProcessGroup.withOutputHolderPreKillSnapshotHookForTesting {
                        try? KiroProcessTestSupport.touch(preKillSnapshotTriggerFile)
                        let deadline = Date().addingTimeInterval(5)
                        while KiroProcessTestSupport.readPID(from: lateChildPIDFile) == nil, Date() < deadline {
                            usleep(2000)
                        }
                    } operation: {
                        try TTYCommandRunner().run(
                            binary: cliURL.path,
                            send: "",
                            options: .init(
                                timeout: 30,
                                idleTimeout: 0.05,
                                extraArgs: [
                                    childPIDFile.path,
                                    termChildPIDFile.path,
                                    lateChildPIDFile.path,
                                    rootTermChildPIDFile.path,
                                    preKillSnapshotTriggerPath,
                                    fixtureReadyFile.path,
                                    beginOutputFile.path,
                                ],
                                initialDelay: 0,
                                settleAfterStop: 0),
                            onURLDetected: {
                                cleanupStarted.mark()
                            })
                    }
                }
            }
        }
        do {
            try await KiroProcessTestSupport.waitForFile(fixtureReadyFile)
        } catch {
            releaseDiscovery.signal()
            runnerTask.cancel()
            _ = try? await runnerTask.value
            throw error
        }
        try KiroProcessTestSupport.touch(beginOutputFile)
        let result = try await runnerTask.value
        let startedAt = try #require(cleanupStarted.value())
        let elapsed = startedAt.duration(to: ContinuousClock().now)
        print("PTY hard-stop latency after fixture readiness: \(elapsed)")

        #expect(result.completion == .idleTimeout)
        #expect(result.text.contains("KIRO FREE"))
        #expect(result.text.contains("12.50"))
        #expect(
            elapsed < .seconds(hardStopBudget),
            "Delayed holder discovery should not extend the PTY hard stop, took \(elapsed)s")

        let childPID = try await KiroProcessTestSupport.waitForPID(in: childPIDFile)
        #expect(kill(childPID, 0) == 0)
        releaseDiscovery.signal()

        let termChildPID = try await KiroProcessTestSupport.waitForPID(in: termChildPIDFile)
        let lateChildPID = try await KiroProcessTestSupport.waitForPID(in: lateChildPIDFile)
        #expect(FileManager.default.fileExists(atPath: preKillSnapshotTriggerPath))
        let rootTermChildPID = try await KiroProcessTestSupport.waitForPID(in: rootTermChildPIDFile)

        try await KiroProcessTestSupport.waitForExit(
            of: [childPID, termChildPID, lateChildPID, rootTermChildPID],
            timeout: .seconds(20),
            description: "all delayed PTY holder cleanup processes to exit")
        #expect(kill(childPID, 0) == -1)
        #expect(kill(termChildPID, 0) == -1)
        #expect(kill(lateChildPID, 0) == -1)
        #expect(kill(rootTermChildPID, 0) == -1)
    }

    @Test
    func `tty runner bounds hard stop when root exits during early stop settle`() async throws {
        let holderPIDFile = TestFixtureScratch.root
            .appendingPathComponent("codexbar-kiro-settle-holder-\(UUID().uuidString).pid")
        let allowRootExitFile = holderPIDFile.appendingPathExtension("allow-root-exit")
        let rootExitedFile = holderPIDFile.appendingPathExtension("root-exited")
        let fixtureReadyFile = holderPIDFile.appendingPathExtension("ready")
        let beginOutputFile = holderPIDFile.appendingPathExtension("begin-output")
        let cliURL = try self.makeSettleExitHardStopCLI()
        defer {
            if let text = try? String(contentsOf: holderPIDFile, encoding: .utf8),
               let holderPID = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines))
            {
                _ = kill(holderPID, SIGKILL)
            }
            for file in [holderPIDFile, allowRootExitFile, rootExitedFile, fixtureReadyFile, beginOutputFile] {
                try? FileManager.default.removeItem(at: file)
            }
            try? FileManager.default.removeItem(at: cliURL.deletingLastPathComponent())
        }

        let hardStopBudget = 3 * TestTimingBudget.slowdownFactor
        let cleanupMaxLifetime = hardStopBudget + 15
        let allowRootExitPath = allowRootExitFile.path
        let cleanupStarted = KiroTestInstantMarker()
        let releaseDiscovery = DispatchSemaphore(value: 0)
        defer { releaseDiscovery.signal() }
        #expect(!FileManager.default.fileExists(atPath: allowRootExitPath))
        #expect(!FileManager.default.fileExists(atPath: rootExitedFile.path))

        let runnerTask = Task.detached {
            try SpawnedProcessGroup.withOutputHolderBeforeDiscoveryHookForTesting {
                _ = releaseDiscovery.wait(timeout: .now() + 20)
            } operation: {
                try SpawnedProcessGroup.withOutputHolderCleanupMaxLifetimeForTesting(cleanupMaxLifetime) {
                    try TTYCommandRunner().run(
                        binary: cliURL.path,
                        send: "",
                        options: .init(
                            timeout: 30,
                            idleTimeout: 0,
                            extraArgs: [
                                holderPIDFile.path,
                                allowRootExitPath,
                                rootExitedFile.path,
                                fixtureReadyFile.path,
                                beginOutputFile.path,
                            ],
                            initialDelay: 0,
                            settleAfterStop: 0.12 * TestTimingBudget.slowdownFactor),
                        onURLDetected: {
                            cleanupStarted.mark()
                            try? KiroProcessTestSupport.touch(allowRootExitFile)
                        })
                }
            }
        }
        do {
            try await KiroProcessTestSupport.waitForFile(fixtureReadyFile)
        } catch {
            releaseDiscovery.signal()
            runnerTask.cancel()
            _ = try? await runnerTask.value
            throw error
        }
        try KiroProcessTestSupport.touch(beginOutputFile)
        let result = try await runnerTask.value
        let startedAt = try #require(cleanupStarted.value())
        let elapsed = startedAt.duration(to: ContinuousClock().now)
        print("PTY settle-exit hard-stop latency after fixture readiness: \(elapsed)")

        #expect(result.completion == .processExited(status: 0))
        #expect(FileManager.default.fileExists(atPath: rootExitedFile.path))
        #expect(result.text.contains("KIRO FREE"))
        #expect(result.text.contains("12.50"))
        #expect(
            elapsed < .seconds(hardStopBudget),
            "Delayed holder discovery should not extend cleanup after a settle exit, took \(elapsed)s")

        let holderPID = try await KiroProcessTestSupport.waitForPID(in: holderPIDFile)
        #expect(kill(holderPID, 0) == 0)
        releaseDiscovery.signal()
        try await KiroProcessTestSupport.waitForExit(
            of: holderPID,
            timeout: .seconds(20),
            description: "the delayed settle PTY holder to exit")
        #expect(kill(holderPID, 0) == -1)
    }

    private func makeHardStopCLI() throws -> URL {
        let root = TestFixtureScratch.root
            .appendingPathComponent("codexbar-kiro-cli-\(UUID().uuidString)", isDirectory: true)
        let cliURL = root.appendingPathComponent("kiro-cli")
        let script = """
        #!/usr/bin/python3 -S
        import os
        import signal
        import sys
        import time

        root_term_handled = False
        def handle_root_term(_signal, _frame):
            global root_term_handled
            if root_term_handled:
                return
            root_term_handled = True
            signal.signal(signal.SIGTERM, signal.SIG_IGN)
            root_term_child = os.fork()
            if root_term_child == 0:
                os.setsid()
                signal.signal(signal.SIGHUP, signal.SIG_IGN)
                signal.signal(signal.SIGTERM, signal.SIG_IGN)
                with open(sys.argv[4], "w") as handle:
                    handle.write(str(os.getpid()))
                time.sleep(30)
                os._exit(0)
            time.sleep(0.02)
            os._exit(0)
        signal.signal(signal.SIGTERM, handle_root_term)
        intermediate = os.fork()
        if intermediate == 0:
            child = os.fork()
            if child > 0:
                os._exit(0)
            os.setsid()
            signal.signal(signal.SIGHUP, signal.SIG_IGN)
            def handle_term(_signal, _frame):
                term_child = os.fork()
                if term_child == 0:
                    signal.signal(signal.SIGTERM, signal.SIG_IGN)
                    with open(sys.argv[2], "w") as handle:
                        handle.write(str(os.getpid()))
                    while not os.path.exists(sys.argv[5]):
                        time.sleep(0.002)
                    late_child = os.fork()
                    if late_child == 0:
                        with open(sys.argv[3], "w") as handle:
                            handle.write(str(os.getpid()))
                        time.sleep(30)
                        os._exit(0)
                    time.sleep(30)
                    os._exit(0)
                time.sleep(0.02)
                os._exit(0)
            signal.signal(signal.SIGTERM, handle_term)
            with open(sys.argv[1], "w") as handle:
                handle.write(str(os.getpid()))
            time.sleep(30)
            os._exit(0)

        os.waitpid(intermediate, 0)
        while not os.path.exists(sys.argv[1]):
            time.sleep(0.002)
        if os.path.exists(sys.argv[4]):
            raise RuntimeError("root TERM child started before TERM")
        if os.path.exists(sys.argv[5]):
            raise RuntimeError("pre-kill snapshot trigger existed before cleanup")
        with open(sys.argv[6], "w"):
            pass
        while not os.path.exists(sys.argv[7]):
            time.sleep(0.002)
        sys.stdout.write(
            "Estimated Usage | resets on 2026-06-01 | KIRO FREE\\n"
            "Credits (12.50 of 50 covered in plan)\\n"
            "https://example.com/idle-stop-ready\\n"
            "████████████████████ 25%\\n"
        )
        sys.stdout.flush()
        time.sleep(30)
        """
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try script.write(to: cliURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cliURL.path)
        return cliURL
    }

    private func makeSettleExitHardStopCLI() throws -> URL {
        let root = TestFixtureScratch.root
            .appendingPathComponent("codexbar-kiro-settle-cli-\(UUID().uuidString)", isDirectory: true)
        let cliURL = root.appendingPathComponent("kiro-cli")
        let script = """
        #!/usr/bin/python3 -S
        import os
        import signal
        import sys
        import time

        intermediate = os.fork()
        if intermediate == 0:
            holder = os.fork()
            if holder > 0:
                os._exit(0)
            os.setsid()
            signal.signal(signal.SIGHUP, signal.SIG_IGN)
            signal.signal(signal.SIGTERM, signal.SIG_IGN)
            with open(sys.argv[1], "w") as handle:
                handle.write(str(os.getpid()))
            time.sleep(30)
            os._exit(0)

        os.waitpid(intermediate, 0)
        while not os.path.exists(sys.argv[1]):
            time.sleep(0.002)
        with open(sys.argv[4], "w"):
            pass
        while not os.path.exists(sys.argv[5]):
            time.sleep(0.002)
        sys.stdout.write(
            "Estimated Usage | resets on 2026-06-01 | KIRO FREE\\n"
            "Credits (12.50 of 50 covered in plan)\\n"
            "https://example.com/idle-stop-ready\\n"
        )
        sys.stdout.flush()
        while not os.path.exists(sys.argv[2]):
            time.sleep(0.002)
        time.sleep(0.01)
        with open(sys.argv[3], "w") as handle:
            handle.write(str(os.getpid()))
        os._exit(0)
        """
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try script.write(to: cliURL, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: cliURL.path)
        return cliURL
    }
}
#endif
