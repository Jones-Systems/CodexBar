#if canImport(Darwin)
import Darwin
#else
import Glibc
#endif
import Foundation
import Testing
@testable import CodexBarCore

struct ShellCommandLocatorProcessTests {
    @Test
    func `shell probe pipe descriptors close across unrelated execs`() throws {
        let fds = try #require(ShellCommandLocator.test_makeCloseOnExecPipe())
        defer {
            close(fds.read)
            close(fds.write)
        }

        for fd in [fds.read, fds.write] {
            let flags = fcntl(fd, F_GETFD)
            #expect(flags >= 0)
            #expect(flags & FD_CLOEXEC != 0)
        }
    }

    @Test
    func `shell runner terminates session escaped partial output holders after timeout`() throws {
        let pidFile = TestFixtureScratch.root
            .appendingPathComponent("codexbar-shell-runner-timeout-\(UUID().uuidString)")
            .path
        let stdoutPIDFile = "\(pidFile).stdout"
        let stderrPIDFile = "\(pidFile).stderr"
        let pidFiles = [stdoutPIDFile, stderrPIDFile]
        defer {
            for file in pidFiles {
                if let pidText = try? String(contentsOfFile: file, encoding: .utf8)
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                    let pid = pid_t(pidText)
                {
                    kill(pid, SIGKILL)
                }
                try? FileManager.default.removeItem(atPath: file)
            }
        }
        let script = """
        import os
        import signal
        import sys
        import time

        for stream, suffix in ((1, ".stdout"), (2, ".stderr")):
            child = os.fork()
            if child == 0:
                os.setsid()
                signal.signal(signal.SIGHUP, signal.SIG_IGN)
                signal.signal(signal.SIGTERM, signal.SIG_IGN)
                os.close(2 if stream == 1 else 1)
                with open(sys.argv[1] + suffix, "w") as handle:
                    handle.write(str(os.getpid()))
                while True:
                    time.sleep(1)

        while not all(os.path.exists(sys.argv[1] + suffix) for suffix in (".stdout", ".stderr")):
            time.sleep(0.002)
        time.sleep(1000)
        """

        let start = Date()
        let data = ShellCommandLocator.test_runShellCommand(
            shell: "/usr/bin/python3",
            arguments: ["-S", "-c", script, pidFile],
            timeout: 0.05,
            beforeTimeoutDeadline: {
                let readyDeadline = Date().addingTimeInterval(10)
                while Date() < readyDeadline {
                    let allReady = pidFiles.allSatisfy { file in
                        guard let pidText = try? String(contentsOfFile: file, encoding: .utf8)
                            .trimmingCharacters(in: .whitespacesAndNewlines),
                            let pid = pid_t(pidText),
                            pid > 0
                        else {
                            return false
                        }
                        return true
                    }
                    if allReady {
                        break
                    }
                    usleep(2000)
                }
            })
        let elapsed = Date().timeIntervalSince(start)

        // The PID files are written by detached grandchildren; give the filesystem a
        // bounded grace period before reading so slow runners cannot race the writes.
        let fileDeadline = Date().addingTimeInterval(10)
        while Date() < fileDeadline,
              !pidFiles.allSatisfy({ FileManager.default.fileExists(atPath: $0) })
        {
            usleep(2000)
        }
        let pids = try pidFiles.map { file in
            let pidText = try String(contentsOfFile: file, encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return try #require(pid_t(pidText))
        }

        #expect(data == nil)
        #expect(elapsed < 8.0, "Timed-out PATH probes should remain bounded")
        for pid in pids {
            #expect(kill(pid, 0) != 0)
        }
    }
}
