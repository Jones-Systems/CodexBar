import Foundation

enum ClaudeCLIAuthStatusProbe {
    /// Different profiles can share one credential store, so auth checks never overlap in this process.
    private static let gate = ClaudeCLISessionOperationGate()

    enum AuthenticationStatus: Equatable {
        case loggedIn
        case loggedOut
        case unavailable
    }

    private struct Response: Decodable {
        let loggedIn: Bool
    }

    @TaskLocal private static var resultOverrideForTesting: Bool?
    @TaskLocal private static var timeoutOverrideForTesting: TimeInterval?

    static func withResultOverrideForTesting<T>(
        _ result: Bool?,
        operation: () async throws -> T) async rethrows -> T
    {
        try await self.$resultOverrideForTesting.withValue(result) {
            try await operation()
        }
    }

    static func withTimeoutOverrideForTesting<T>(
        _ timeout: TimeInterval,
        operation: () async throws -> T) async rethrows -> T
    {
        try await self.$timeoutOverrideForTesting.withValue(timeout) {
            try await operation()
        }
    }

    static func isLoggedIn(
        binary: String,
        environment: [String: String],
        workingDirectory: URL? = nil,
        timeout: TimeInterval = 5) async -> Bool
    {
        await self.authenticationStatus(
            binary: binary,
            environment: environment,
            workingDirectory: workingDirectory,
            timeout: timeout) == .loggedIn
    }

    static func authenticationStatus(
        binary: String,
        environment: [String: String],
        workingDirectory: URL? = nil,
        timeout: TimeInterval = 5) async -> AuthenticationStatus
    {
        if let resultOverrideForTesting = self.resultOverrideForTesting {
            return resultOverrideForTesting ? .loggedIn : .loggedOut
        }
        let timeout = self.timeoutOverrideForTesting ?? timeout
        let id = UUID()
        guard await self.acquireGate(id: id, timeout: timeout) else { return .unavailable }
        let workingDirectory = workingDirectory ?? ClaudeStatusProbe.preparedProbeWorkingDirectoryURL()
        var launchEnvironment = ClaudeCLISession.launchEnvironment(baseEnv: environment)
        launchEnvironment["PWD"] = workingDirectory.path
        let command = ClaudeOneShotCommand(
            binary: binary,
            arguments: ["auth", "status", "--json"],
            environment: launchEnvironment,
            currentDirectoryURL: workingDirectory,
            label: "claude-auth-status")
        // The gate belongs to the child, not to this caller, who may be cancelled first.
        let result = try? await command.run(
            timeout: timeout,
            acceptsNonZeroExit: true,
            onExit: { await self.gate.release(id: id) })
        return result.flatMap { self.parseStatus($0.stdout) } ?? .unavailable
    }

    /// Waits for the previous check at most as long as that check may run.
    private static func acquireGate(id: UUID, timeout: TimeInterval) async -> Bool {
        let expiry = Task {
            try await Task.sleep(for: .seconds(timeout + TTYCommandRunner.exitGrace))
            await self.gate.cancel(id: id)
        }
        defer { expiry.cancel() }
        return await withTaskCancellationHandler {
            await self.gate.acquire(id: id, rejectIfCancelled: true)
        } onCancel: {
            Task { await self.gate.cancel(id: id) }
        }
    }

    static func parseLoggedIn(_ output: String) -> Bool {
        self.parseStatus(output) == .loggedIn
    }

    static func parseStatus(_ output: String) -> AuthenticationStatus? {
        guard let data = output.data(using: .utf8),
              let response = try? JSONDecoder().decode(Response.self, from: data)
        else {
            return nil
        }
        return response.loggedIn ? .loggedIn : .loggedOut
    }
}

/// Runs a non-interactive Claude command that may be saving a renewed login.
///
/// Unlike `SubprocessRunner`, a cancelled caller stops waiting but does not stop the child, which gets the exit grace
/// period on top of its timeout. The child is registered for app shutdown, so quitting still kills it at once.
struct ClaudeOneShotCommand: Sendable {
    let binary: String
    let arguments: [String]
    let environment: [String: String]
    let currentDirectoryURL: URL
    let label: String

    func run(
        timeout: TimeInterval,
        acceptsNonZeroExit: Bool = false,
        onExit: @escaping @Sendable () async -> Void = {}) async throws -> SubprocessResult
    {
        let limit = timeout + TTYCommandRunner.exitGrace
        let owner = Task {
            let result: Result<SubprocessResult, Error>
            do {
                try Task.checkCancellation()
                result = try await .success(self.runToExit(limit: limit))
            } catch {
                result = .failure(error)
            }
            await onExit()
            return try result.get()
        }
        // The child is stopped at `limit`; the margin only covers that stop and reading its output.
        let result: SubprocessResult
        switch await BoundedTaskJoin(sourceTask: owner).value(joinGrace: .seconds(limit + 5)) {
        case let .value(value): result = value
        case let .failure(error): throw error
        case .timedOut: throw SubprocessRunnerError.timedOut(self.label)
        }
        if result.exitCode != 0, !acceptsNonZeroExit {
            throw SubprocessRunnerError.nonZeroExit(code: result.exitCode, stderr: result.stderr)
        }
        return result
    }

    private func runToExit(limit: TimeInterval) async throws -> SubprocessResult {
        guard FileManager.default.isExecutableFile(atPath: self.binary) else {
            throw SubprocessRunnerError.binaryNotFound(self.binary)
        }
        let stdoutPipe = Pipe()
        let stderrPipe = Pipe()
        let stdoutCapture = ProcessPipeCapture(pipe: stdoutPipe)
        let stderrCapture = ProcessPipeCapture(pipe: stderrPipe)
        let process: SpawnedProcessGroup
        do {
            process = try self.launchTrackedForAppShutdown {
                try SpawnedProcessGroup.launch(
                    binary: self.binary,
                    arguments: self.arguments,
                    environment: self.environment,
                    stdoutPipe: stdoutPipe,
                    stderrPipe: stderrPipe,
                    workingDirectory: self.currentDirectoryURL)
            }
        } catch {
            stdoutCapture.stop()
            stderrCapture.stop()
            throw SubprocessRunnerError.launchFailed(error.localizedDescription)
        }
        stdoutCapture.start()
        stderrCapture.start()

        let watchdog = Task { () -> Bool in
            do {
                // Time spent asleep must not use up the child's grace period.
                try await Task.sleep(for: .seconds(limit), clock: .suspending)
            } catch {
                return false
            }
            return await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    var didStop = false
                    process.abortSynchronously(onlyIfRunning: true) { didStop = true }
                    continuation.resume(returning: didStop)
                }
            }
        }
        let exitCode = await process.wait()
        watchdog.cancel()
        let timedOut = await watchdog.value
        TTYCommandRunner.unregisterActiveProcessForAppShutdown(pid: process.pid)

        async let stdout = stdoutCapture.finish(timeout: .seconds(1))
        async let stderr = stderrCapture.finish(timeout: .seconds(1))
        let output = await (stdout: stdout, stderr: stderr)
        if timedOut {
            throw SubprocessRunnerError.timedOut(self.label)
        }
        return SubprocessResult(
            stdout: ProcessPipeCapture.decodeUTF8(output.stdout),
            stderr: ProcessPipeCapture.decodeUTF8(output.stderr),
            exitCode: exitCode)
    }

    private func launchTrackedForAppShutdown(
        launch: () throws -> SpawnedProcessGroup) throws -> SpawnedProcessGroup
    {
        let shutdownError = SubprocessRunnerError.launchFailed("App shutdown in progress")
        guard TTYCommandRunner.beginActiveProcessLaunchForAppShutdown() else { throw shutdownError }
        defer { TTYCommandRunner.endActiveProcessLaunchForAppShutdown() }
        let process = try launch()
        guard TTYCommandRunner.registerActiveProcessForAppShutdown(
            pid: process.pid,
            binary: URL(fileURLWithPath: self.binary).lastPathComponent)
        else {
            process.abortSynchronously()
            throw shutdownError
        }
        TTYCommandRunner.updateActiveProcessGroupForAppShutdown(pid: process.pid, processGroup: process.processGroup)
        return process
    }
}
