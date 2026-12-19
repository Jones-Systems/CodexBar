#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

public enum SubprocessRunnerError: LocalizedError, Sendable {
    case binaryNotFound(String)
    case launchFailed(String)
    case timedOut(String)
    case outputTooLarge(String)
    case nonZeroExit(code: Int32, stderr: String)

    public var errorDescription: String? {
        switch self {
        case let .binaryNotFound(binary):
            return "Missing CLI '\(binary)'. Install it and restart CodexBar."
        case let .launchFailed(details):
            return "Failed to launch process: \(details)"
        case let .timedOut(label):
            return "Command timed out: \(label)"
        case let .outputTooLarge(label):
            return "Command produced too much output: \(label)"
        case let .nonZeroExit(code, stderr):
            let trimmed = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                return "Command failed with exit code \(code)."
            }
            return "Command failed (\(code)): \(trimmed)"
        }
    }
}

public struct SubprocessResult: Sendable {
    public let stdout: String
    public let stderr: String
    public let exitCode: Int32
    public let stdoutWasValidUTF8: Bool

    public init(stdout: String, stderr: String, exitCode: Int32 = 0, stdoutWasValidUTF8: Bool = true) {
        self.stdout = stdout
        self.stderr = stderr
        self.exitCode = exitCode
        self.stdoutWasValidUTF8 = stdoutWasValidUTF8
    }
}

public enum SubprocessRunner {
    private static let log = CodexBarLog.logger(LogCategories.subprocess)
    private static let timeoutQueue = DispatchQueue(
        label: "com.steipete.codexbar.subprocess.timeout",
        qos: .userInitiated,
        attributes: .concurrent)

    typealias TimeoutScheduler = @Sendable (TimeInterval, @escaping @Sendable () -> Void) -> Void

    #if DEBUG
    /// Replaces the dispatch timer; the closure receives the timeout and the production fire handler.
    @TaskLocal static var scheduleTimeoutForTesting: TimeoutScheduler?
    /// Runs on the cleanup queue immediately before a cancellation abort starts.
    @TaskLocal static var cancellationWillAbortForTesting: (@Sendable () -> Void)?
    #endif

    /// Timeout classification and timer ownership shared by the timer, cancellation and caller paths.
    private final class TimeoutState: @unchecked Sendable {
        private let lock = NSLock()
        private var fired = false
        private var timer: (any DispatchSourceTimer)?

        func set() {
            self.lock.withLock { self.fired = true }
        }

        var isSet: Bool {
            self.lock.withLock { self.fired }
        }

        func install(_ timer: any DispatchSourceTimer) {
            self.lock.withLock { self.timer = timer }
        }

        func cancelTimer() {
            let timer = self.lock.withLock {
                defer { self.timer = nil }
                return self.timer
            }
            timer?.setEventHandler(handler: nil)
            timer?.cancel()
        }
    }

    private static func timeoutInterval(_ timeout: TimeInterval) -> DispatchTimeInterval {
        guard timeout.isFinite else {
            return .seconds(Int.max)
        }
        let nanoseconds = max(0, min(timeout * 1_000_000_000, Double(Int.max)))
        return .nanoseconds(Int(nanoseconds))
    }

    /// Terminates a process and its process group, escalating from SIGTERM to SIGKILL.
    /// Returns `true` if the process was actually killed, `false` if it had already exited.
    @discardableResult
    package static func terminateProcess(_ process: Process, processGroup: pid_t?) -> Bool {
        guard process.isRunning else { return false }
        let descendants = TTYProcessTreeTerminator.descendantPIDs(of: process.processIdentifier)
        let descendantIdentities = descendants.compactMap(TTYProcessTreeTerminator.processIdentity(for:))
        TTYProcessTreeTerminator.terminateProcessTree(
            rootPID: process.processIdentifier,
            processGroup: processGroup,
            signal: SIGTERM,
            knownDescendants: descendants)
        let killDeadline = Date().addingTimeInterval(0.4)
        while process.isRunning, Date() < killDeadline {
            usleep(10000)
        }
        if process.isRunning {
            let currentDescendants = descendantIdentities
                .filter(TTYProcessTreeTerminator.isCurrent(_:))
                .map(\.pid)
            TTYProcessTreeTerminator.terminateProcessTree(
                rootPID: process.processIdentifier,
                processGroup: processGroup,
                signal: SIGKILL,
                knownDescendants: currentDescendants)
            let reapDeadline = Date().addingTimeInterval(0.4)
            while process.isRunning, Date() < reapDeadline {
                usleep(10000)
            }
        } else {
            for identity in descendantIdentities where TTYProcessTreeTerminator.isCurrent(identity) {
                kill(identity.pid, SIGKILL)
            }
        }
        return true
    }

    // MARK: - Public API

    /// Runs a process to natural exit without letting caller cancellation or a
    /// forced timeout interrupt an external mutation after launch.
    public static func runToCompletion(
        binary: String,
        arguments: [String],
        environment: [String: String],
        currentDirectoryURL: URL? = nil,
        acceptsNonZeroExit: Bool = false,
        label: String) async throws -> SubprocessResult
    {
        let task = Task.detached(priority: .userInitiated) {
            try await self.run(
                binary: binary,
                arguments: arguments,
                environment: environment,
                timeout: .infinity,
                currentDirectoryURL: currentDirectoryURL,
                acceptsNonZeroExit: acceptsNonZeroExit,
                label: label)
        }
        return try await task.value
    }

    public static func run(
        binary: String,
        arguments: [String],
        environment: [String: String],
        timeout: TimeInterval,
        // Preserve the legacy bounded-prefix capture when omitted. Structured-output callers can opt into
        // fail-closed rejection by supplying an explicit limit.
        maxOutputBytes: Int? = nil,
        standardInput: Any? = nil,
        currentDirectoryURL: URL? = nil,
        acceptsNonZeroExit: Bool = false,
        label: String) async throws -> SubprocessResult
    {
        guard FileManager.default.isExecutableFile(atPath: binary) else {
            throw SubprocessRunnerError.binaryNotFound(binary)
        }

        let start = Date()
        let binaryName = URL(fileURLWithPath: binary).lastPathComponent
        self.log.debug(
            "Subprocess start",
            metadata: ["label": label, "binary": binaryName, "timeout": "\(timeout)"])

        let input = (standardInput as? Pipe)?.fileHandleForReading ?? (standardInput as? FileHandle)
        guard standardInput == nil || input != nil else {
            throw SubprocessRunnerError.launchFailed("Unsupported standard input")
        }

        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        let normalizedMaxOutputBytes = maxOutputBytes.map { max(0, $0) }
        let captureMaxBytes = normalizedMaxOutputBytes.map { limit in
            limit == Int.max ? Int.max : limit + 1
        } ?? ProcessPipeCapture.defaultMaxBytes
        let stdoutCapture = ProcessPipeCapture(pipe: stdoutPipe, maxBytes: captureMaxBytes)
        let stderrCapture = ProcessPipeCapture(pipe: stderrPipe, maxBytes: captureMaxBytes)

        // Launch the child as the leader of a group created atomically at spawn and observe its exit with
        // waitid/waitpid. Foundation `Process` required a racy post-launch `setpgid` and reports exit through a
        // lifecycle channel that inheriting descendants can hold open.
        let process: SpawnedProcessGroup
        do {
            process = try SpawnedProcessGroup.launch(
                binary: binary,
                arguments: arguments,
                environment: environment,
                stdoutPipe: stdoutPipe,
                stderrPipe: stderrPipe,
                standardInput: input === FileHandle.nullDevice ? nil : input?.fileDescriptor,
                workingDirectory: currentDirectoryURL)
            (standardInput as? Pipe)?.fileHandleForReading.closeFile()
        } catch {
            stdoutCapture.stop()
            stderrCapture.stop()
            throw SubprocessRunnerError.launchFailed(error.localizedDescription)
        }
        // Every path has requested the reap by now; this only releases a still-pending waiter.
        defer { process.finishSynchronously(timeout: 0) }
        stdoutCapture.start()
        stderrCapture.start()

        let killedByTimeout = TimeoutState()
        if timeout.isFinite {
            // A completed child wins: the abort commits the timeout only while exit is unobserved.
            let fire: @Sendable () -> Void = {
                process.abortSynchronously(onlyIfRunning: true) { killedByTimeout.set() }
            }
            #if DEBUG
            let scheduleTimeout = self.scheduleTimeoutForTesting
            #else
            let scheduleTimeout: TimeoutScheduler? = nil
            #endif
            if let scheduleTimeout {
                scheduleTimeout(timeout, fire)
            } else {
                let timeoutTimer = DispatchSource.makeTimerSource(queue: self.timeoutQueue)
                timeoutTimer.schedule(deadline: .now() + self.timeoutInterval(timeout))
                timeoutTimer.setEventHandler(handler: fire)
                killedByTimeout.install(timeoutTimer)
                timeoutTimer.resume()
            }
        }
        defer { killedByTimeout.cancelTimer() }

        #if DEBUG
        let cancellationWillAbort = self.cancellationWillAbortForTesting
        #else
        let cancellationWillAbort: (@Sendable () -> Void)? = nil
        #endif
        do {
            let exitCode = try await withTaskCancellationHandler {
                try Task.checkCancellation()
                let code = await process.wait()
                try Task.checkCancellation()
                return code
            } onCancel: {
                killedByTimeout.cancelTimer()
                // Cancellation can arrive on any thread, including the main thread; escalate off it.
                self.timeoutQueue.async {
                    cancellationWillAbort?()
                    process.abortSynchronously(onlyIfRunning: true)
                }
            }
            killedByTimeout.cancelTimer()

            let duration = Date().timeIntervalSince(start)
            // Race guard: the timeout timer may kill the process just before the
            // exit code arrives. Key off the explicit kill flag so a completed
            // process is not misclassified when the awaiting task resumes late.
            if killedByTimeout.isSet {
                self.log.warning(
                    "Subprocess timed out",
                    metadata: [
                        "label": label,
                        "binary": binaryName,
                        "duration_ms": "\(Int(duration * 1000))",
                    ])
                throw SubprocessRunnerError.timedOut(label)
            }

            async let stdoutData = stdoutCapture.finish(timeout: .seconds(1))
            async let stderrData = stderrCapture.finish(timeout: .seconds(1))
            let capturedStdout = await stdoutData
            let capturedStderr = await stderrData
            if let normalizedMaxOutputBytes,
               capturedStdout.count > normalizedMaxOutputBytes || capturedStderr.count > normalizedMaxOutputBytes
            {
                self.log.warning(
                    "Subprocess output exceeded memory limit",
                    metadata: ["label": label, "binary": binaryName])
                throw SubprocessRunnerError.outputTooLarge(label)
            }
            let stdout = ProcessPipeCapture.decodeUTF8(capturedStdout)
            let stderr = ProcessPipeCapture.decodeUTF8(capturedStderr)

            if exitCode != 0, !acceptsNonZeroExit {
                let duration = Date().timeIntervalSince(start)
                self.log.warning(
                    "Subprocess failed",
                    metadata: [
                        "label": label,
                        "binary": binaryName,
                        "status": "\(exitCode)",
                        "duration_ms": "\(Int(duration * 1000))",
                    ])
                throw SubprocessRunnerError.nonZeroExit(code: exitCode, stderr: stderr)
            }

            self.log.debug(
                "Subprocess exit",
                metadata: [
                    "label": label,
                    "binary": binaryName,
                    "status": "\(exitCode)",
                    "duration_ms": "\(Int(duration * 1000))",
                ])
            return SubprocessResult(
                stdout: stdout,
                stderr: stderr,
                exitCode: exitCode,
                stdoutWasValidUTF8: String(data: capturedStdout, encoding: .utf8) != nil)
        } catch {
            let duration = Date().timeIntervalSince(start)
            self.log.warning(
                "Subprocess error",
                metadata: [
                    "label": label,
                    "binary": binaryName,
                    "duration_ms": "\(Int(duration * 1000))",
                ])
            // Cancellation can arrive before the first wait; always join any claimed cleanup and reap the root.
            process.abortSynchronously(onlyIfRunning: true)
            _ = await process.wait()
            stdoutCapture.stop()
            stderrCapture.stop()
            throw error
        }
    }
}
