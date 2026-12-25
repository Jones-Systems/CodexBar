#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

actor ClaudeCLISessionOperationGate {
    private struct Waiter {
        let id: UUID
        let continuation: CheckedContinuation<Bool, Never>
    }

    private var ownerID: UUID?
    private var waiters: [Waiter] = []

    func acquire(id: UUID, rejectIfCancelled: Bool) async -> Bool {
        if rejectIfCancelled, Task.isCancelled {
            return false
        }
        guard self.ownerID != nil else {
            self.ownerID = id
            return true
        }
        return await withCheckedContinuation { continuation in
            self.waiters.append(Waiter(id: id, continuation: continuation))
        }
    }

    func cancel(id: UUID) {
        if self.ownerID == id {
            return
        }
        guard let index = self.waiters.firstIndex(where: { $0.id == id }) else { return }
        let waiter = self.waiters.remove(at: index)
        waiter.continuation.resume(returning: false)
    }

    func release(id: UUID) {
        guard self.ownerID == id else { return }
        guard !self.waiters.isEmpty else {
            self.ownerID = nil
            return
        }
        let waiter = self.waiters.removeFirst()
        self.ownerID = waiter.id
        waiter.continuation.resume(returning: true)
    }
}

actor ClaudeCLISession {
    static let shared = ClaudeCLISession()
    private static let log = CodexBarLog.logger(LogCategories.provider(.claude, scope: "cli"))
    private static let probeSessionIDFilename = ".codexbar-session-id"
    private static let fallbackProbeSessionID = UUID()
    #if DEBUG
    @TaskLocal private static var sessionOverrideForTesting: ClaudeCLISession?
    @TaskLocal private static var startupDelayOverrideForTesting: TimeInterval?

    static var current: ClaudeCLISession {
        self.sessionOverrideForTesting ?? self.shared
    }

    static func withIsolatedSessionForTesting<T>(operation: () async throws -> T) async rethrows -> T {
        let session = ClaudeCLISession()
        defer { Task { await session.reset() } }
        return try await self.$sessionOverrideForTesting.withValue(session) {
            try await operation()
        }
    }

    static func withStartupDelayOverrideForTesting<T>(
        _ delay: TimeInterval?,
        operation: () async throws -> T) async rethrows -> T
    {
        try await self.$startupDelayOverrideForTesting.withValue(delay) {
            try await operation()
        }
    }
    #else
    static var current: ClaudeCLISession {
        self.shared
    }
    #endif

    private static var resolvedStartupDelay: TimeInterval {
        #if DEBUG
        self.startupDelayOverrideForTesting ?? 2.0
        #else
        2.0
        #endif
    }

    enum SessionError: LocalizedError {
        case launchFailed(String)
        case ioFailed(String)
        case timedOut
        case processExited
        case outputTooLarge

        var errorDescription: String? {
            switch self {
            case let .launchFailed(msg): "Failed to launch Claude CLI session: \(msg)"
            case let .ioFailed(msg): "Claude CLI PTY I/O failed: \(msg)"
            case .timedOut: "Claude CLI session timed out."
            case .processExited: "Claude CLI session exited."
            case .outputTooLarge: "Claude CLI session produced more output than CodexBar can safely process."
            }
        }
    }

    private struct SessionIdentity: Equatable {
        let binaryPath: String
        let accountScope: String?
        let environment: [String: String]
    }

    private struct CaptureRequest {
        let subcommand: String
        let binary: String
        let accountScope: String?
        let timeout: TimeInterval
        let environment: [String: String]
        let idleTimeout: TimeInterval?
        let stopOnSubstrings: [String]
        let stopWhenNormalized: (@Sendable (String) -> Bool)?
        let settleAfterStop: TimeInterval
        let sendEnterEvery: TimeInterval?
    }

    private var process: Process?
    private var primaryFD: Int32 = -1
    private var primaryHandle: FileHandle?
    private var secondaryHandle: FileHandle?
    private var processGroup: pid_t?
    private var rootProcessIdentity: TTYProcessTreeTerminator.ProcessIdentity?
    private var sessionIdentity: SessionIdentity?
    private var startedAt: Date?
    private let operationGate = ClaudeCLISessionOperationGate()

    private let promptSends: [String: String] = [
        "Do you trust the files in this folder?": "y\r",
        "Quick safety check:": "\r",
        "Yes, I trust this folder": "\r",
        "Ready to code here?": "\r",
        "Press Enter to continue": "\r",
    ]

    private struct RollingBuffer {
        private let maxNeedle: Int
        private var tail = Data()

        init(maxNeedle: Int) {
            self.maxNeedle = max(0, maxNeedle)
        }

        mutating func append(_ data: Data) -> Data {
            guard !data.isEmpty else { return Data() }
            var combined = Data()
            combined.reserveCapacity(self.tail.count + data.count)
            combined.append(self.tail)
            combined.append(data)
            if self.maxNeedle > 1 {
                if combined.count >= self.maxNeedle - 1 {
                    self.tail = combined.suffix(self.maxNeedle - 1)
                } else {
                    self.tail = combined
                }
            } else {
                self.tail.removeAll(keepingCapacity: true)
            }
            return combined
        }
    }

    private static func normalizedNeedle(_ text: String) -> String {
        String(text.lowercased().filter { !$0.isWhitespace })
    }

    private static func commandPaletteSends(for subcommand: String) -> [String: String] {
        let normalized = subcommand.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch normalized {
        case "/usage":
            // Claude's command palette can render several "Show ..." actions together; only auto-confirm the
            // usage-related actions here so we do not accidentally execute /status.
            return [
                "Show plan": "\r",
                "Show plan usage limits": "\r",
            ]
        case "/status":
            return [
                "Show Claude Code": "\r",
                "Show Claude Code status": "\r",
            ]
        default:
            return [:]
        }
    }

    func capture(
        subcommand: String,
        binary: String,
        accountScope: String? = nil,
        timeout: TimeInterval,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        idleTimeout: TimeInterval? = 3.0,
        stopOnSubstrings: [String] = [],
        stopWhenNormalized: (@Sendable (String) -> Bool)? = nil,
        settleAfterStop: TimeInterval = 0.25,
        sendEnterEvery: TimeInterval? = nil) async throws -> String
    {
        let operationID = UUID()
        let acquired = await withTaskCancellationHandler {
            await self.operationGate.acquire(id: operationID, rejectIfCancelled: true)
        } onCancel: {
            Task { await self.operationGate.cancel(id: operationID) }
        }
        guard acquired else { throw CancellationError() }

        do {
            try Task.checkCancellation()
            let output = try await self.captureExclusive(request: CaptureRequest(
                subcommand: subcommand,
                binary: binary,
                accountScope: accountScope,
                timeout: timeout,
                environment: environment,
                idleTimeout: idleTimeout,
                stopOnSubstrings: stopOnSubstrings,
                stopWhenNormalized: stopWhenNormalized,
                settleAfterStop: settleAfterStop,
                sendEnterEvery: sendEnterEvery))
            await self.operationGate.release(id: operationID)
            return output
        } catch {
            if case SessionError.outputTooLarge = error {
                await self.cleanup()
            }
            await self.operationGate.release(id: operationID)
            throw error
        }
    }

    private func captureExclusive(request: CaptureRequest) async throws -> String {
        // A passive probe must not keep the Mac awake after it answers, even while the session stays alive.
        defer { self.releaseSleepInhibitors() }
        let subcommand = request.subcommand
        let binary = request.binary
        let accountScope = request.accountScope
        let timeout = request.timeout
        let environment = request.environment
        let idleTimeout = request.idleTimeout
        let stopOnSubstrings = request.stopOnSubstrings
        let stopWhenNormalized = request.stopWhenNormalized
        let settleAfterStop = request.settleAfterStop
        let sendEnterEvery = request.sendEnterEvery

        try await self.ensureStarted(binary: binary, accountScope: accountScope, environment: environment)
        if let startedAt {
            let sinceStart = Date().timeIntervalSince(startedAt)
            let requiredStartupDelay = Self.resolvedStartupDelay
            // Claude's TUI can drop early keystrokes while it's still initializing. Wait a bit longer than the
            // original 0.4s to ensure slash commands reliably open their panels.
            if requiredStartupDelay > 0, sinceStart < requiredStartupDelay {
                let delay = UInt64((requiredStartupDelay - sinceStart) * 1_000_000_000)
                try await Task.sleep(nanoseconds: delay)
            }
        }
        self.drainOutput()

        let trimmed = subcommand.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            try self.send(trimmed)
            try self.send("\r")
        }

        let stopNeedles = stopOnSubstrings.map { Self.normalizedNeedle($0) }
        var sendMap = self.promptSends
        for (needle, keys) in Self.commandPaletteSends(for: trimmed) {
            sendMap[needle] = keys
        }
        let sendNeedles = sendMap.map { (needle: Self.normalizedNeedle($0.key), keys: $0.value) }
        let cursorQuery = Data([0x1B, 0x5B, 0x36, 0x6E])
        let needleLengths =
            stopOnSubstrings.map(\.utf8.count) +
            sendMap.keys.map(\.utf8.count) +
            [cursorQuery.count]
        let maxNeedle = needleLengths.max() ?? cursorQuery.count
        var scanBuffer = RollingBuffer(maxNeedle: maxNeedle)
        var triggeredSends = Set<String>()

        var buffer = BoundedOutputBuffer()
        func appendOutput(_ data: Data) throws {
            guard buffer.append(data) else { throw SessionError.outputTooLarge }
        }
        var scanTailText = ""
        var normalizedScan = ""
        var utf8Carry = Data()
        let deadline = Date().addingTimeInterval(timeout)
        var lastOutputAt = Date()
        var lastEnterAt = Date()
        var lastCommandSentAt = Date()
        var commandResendCount = 0
        var stoppedEarly = false
        // Only send periodic Enter when the caller explicitly asks for it (used for /usage rendering).
        // For /status, periodic input can keep producing output and prevent idle-timeout short-circuiting.
        let effectiveEnterEvery: TimeInterval? = sendEnterEvery

        while Date() < deadline {
            let newData = self.readChunk()
            if !newData.isEmpty {
                try appendOutput(newData)
                lastOutputAt = Date()
                Self.appendScanText(newData: newData, scanTailText: &scanTailText, utf8Carry: &utf8Carry)
                if scanTailText.count > 8192 {
                    scanTailText = String(scanTailText.suffix(8192))
                }
                normalizedScan = Self.normalizedNeedle(TextParsing.stripANSICodes(scanTailText))

                let scanData = scanBuffer.append(newData)
                if scanData.range(of: cursorQuery) != nil {
                    try? self.send("\u{1b}[1;1R")
                }

                for item in sendNeedles where !triggeredSends.contains(item.needle) {
                    if normalizedScan.contains(item.needle) {
                        try? self.send(item.keys)
                        triggeredSends.insert(item.needle)
                    }
                }

                if stopNeedles
                    .contains(where: normalizedScan.contains) || (stopWhenNormalized?(normalizedScan) == true)
                {
                    stoppedEarly = true
                    break
                }
            }

            if self.shouldStopForIdleTimeout(
                idleTimeout: idleTimeout,
                bufferIsEmpty: buffer.isEmpty,
                lastOutputAt: lastOutputAt)
            {
                stoppedEarly = true
                break
            }

            if trimmed == "/usage",
               commandResendCount < 2,
               Date().timeIntervalSince(lastCommandSentAt) >= 4.0,
               !Self.usageCommandAppearsActive(normalizedScan)
            {
                try? self.send(trimmed)
                try? self.send("\r")
                lastCommandSentAt = Date()
                commandResendCount += 1
            }

            self.sendPeriodicEnterIfNeeded(every: effectiveEnterEvery, lastEnterAt: &lastEnterAt)

            if let proc = self.process, !proc.isRunning {
                throw SessionError.processExited
            }

            try await Task.sleep(nanoseconds: 60_000_000)
        }

        if stoppedEarly {
            let settle = max(0, min(settleAfterStop, deadline.timeIntervalSinceNow))
            if settle > 0 {
                let settleDeadline = Date().addingTimeInterval(settle)
                while Date() < settleDeadline {
                    let newData = self.readChunk()
                    if !newData.isEmpty {
                        try appendOutput(newData)
                    }
                    try await Task.sleep(nanoseconds: 50_000_000)
                }
            }
        }

        guard !buffer.data.isEmpty, let text = String(data: buffer.data, encoding: .utf8) else {
            throw SessionError.timedOut
        }
        return text
    }

    private static func appendScanText(newData: Data, scanTailText: inout String, utf8Carry: inout Data) {
        // PTY reads can split multibyte UTF-8 sequences. Keep a small carry buffer so prompt/stop scanning doesn't
        // drop chunks when the decode fails due to an incomplete trailing sequence.
        var combined = Data()
        combined.reserveCapacity(utf8Carry.count + newData.count)
        combined.append(utf8Carry)
        combined.append(newData)

        if let chunk = String(data: combined, encoding: .utf8) {
            scanTailText.append(chunk)
            utf8Carry.removeAll(keepingCapacity: true)
            return
        }

        for trimCount in 1...3 where combined.count > trimCount {
            let prefix = combined.dropLast(trimCount)
            if let chunk = String(data: prefix, encoding: .utf8) {
                scanTailText.append(chunk)
                utf8Carry = Data(combined.suffix(trimCount))
                return
            }
        }

        // If the data is still not UTF-8 decodable, keep only a small suffix to avoid unbounded growth.
        utf8Carry = Data(combined.suffix(12))
    }

    /// Closes the session and returns once Claude has exited. Waiting suspends the caller instead of blocking a
    /// thread, so a CodexBar command cannot quit while Claude is still saving its login.
    func reset() async {
        let operationID = UUID()
        _ = await self.operationGate.acquire(id: operationID, rejectIfCancelled: false)
        await self.cleanup()
        await self.operationGate.release(id: operationID)
    }

    private func ensureStarted(
        binary: String,
        accountScope: String?,
        environment: [String: String]) async throws
    {
        let sessionIdentity = SessionIdentity(
            binaryPath: binary,
            accountScope: accountScope,
            environment: Self.launchEnvironment(baseEnv: environment))
        if let proc = self.process, proc.isRunning, self.sessionIdentity == sessionIdentity {
            Self.log.debug("Claude CLI session reused")
            return
        }
        // The next launch reuses the probe session ID and clears its transcript, so the previous CLI must be gone.
        await self.cleanup()
        try Task.checkCancellation()

        // This session answers Claude's workspace trust prompts, so it may only start in CodexBar's own directory.
        let workingDirectory = try Self.isolatedProbeWorkingDirectoryURL()

        var primaryFD: Int32 = -1
        var secondaryFD: Int32 = -1
        // The PTY and the parser's replay screen share one geometry, so a tall inline /usage panel stays on screen.
        var win = winsize(
            ws_row: UInt16(ClaudeCLIScreen.rows),
            ws_col: UInt16(ClaudeCLIScreen.columns),
            ws_xpixel: 0,
            ws_ypixel: 0)
        guard openpty(&primaryFD, &secondaryFD, nil, nil, &win) == 0 else {
            Self.log.warning("Claude CLI PTY openpty failed")
            throw SessionError.launchFailed("openpty failed")
        }
        _ = fcntl(primaryFD, F_SETFL, O_NONBLOCK)

        let primaryHandle = FileHandle(fileDescriptor: primaryFD, closeOnDealloc: true)
        let secondaryHandle = FileHandle(fileDescriptor: secondaryFD, closeOnDealloc: true)

        let proc = Process()
        let resolvedURL = URL(fileURLWithPath: binary)
        // A crashed probe can leave a JSONL behind. Claude treats `--session-id` as creation-only when that local
        // transcript exists, so clear the probe-owned artifact before reusing the account-side identifier.
        ClaudeProbeSessionArtifactCleaner.cleanupProbeSessionArtifacts(
            probeDirectory: workingDirectory,
            environment: sessionIdentity.environment)
        let sessionID = Self.loadOrCreateProbeSessionID(in: workingDirectory)
        let claudeArguments = Self.launchArguments(sessionID: sessionID)
        let disableWatchdog = sessionIdentity.environment["CODEXBAR_DISABLE_CLAUDE_WATCHDOG"] == "1"
        if !disableWatchdog,
           resolvedURL.lastPathComponent == "claude",
           let watchdog = TTYCommandRunner.locateBundledHelper(
               "CodexBarClaudeWatchdog",
               environment: sessionIdentity.environment)
        {
            proc.executableURL = URL(fileURLWithPath: watchdog)
            proc.arguments = ["--", binary] + claudeArguments
        } else {
            proc.executableURL = resolvedURL
            proc.arguments = claudeArguments
        }
        proc.standardInput = secondaryHandle
        proc.standardOutput = secondaryHandle
        proc.standardError = secondaryHandle

        proc.currentDirectoryURL = workingDirectory
        var env = sessionIdentity.environment
        env["PWD"] = workingDirectory.path
        proc.environment = env

        guard TTYCommandRunner.beginActiveProcessLaunchForAppShutdown() else {
            try? primaryHandle.close()
            try? secondaryHandle.close()
            throw SessionError.launchFailed("App shutdown in progress")
        }
        defer { TTYCommandRunner.endActiveProcessLaunchForAppShutdown() }

        do {
            try TestLiveAccess.checkTool(binary)
            try proc.run()
            Self.log.debug(
                "Claude CLI session started",
                metadata: ["binary": URL(fileURLWithPath: binary).lastPathComponent])
        } catch {
            Self.log.warning("Claude CLI launch failed", metadata: ["error": error.localizedDescription])
            try? primaryHandle.close()
            try? secondaryHandle.close()
            throw SessionError.launchFailed(error.localizedDescription)
        }

        let pid = proc.processIdentifier
        guard TTYCommandRunner.registerActiveProcessForAppShutdown(
            pid: pid,
            binary: URL(fileURLWithPath: binary).lastPathComponent)
        else {
            proc.terminate()
            kill(pid, SIGKILL)
            try? primaryHandle.close()
            try? secondaryHandle.close()
            throw SessionError.launchFailed("App shutdown in progress")
        }

        var processGroup: pid_t?
        // Foundation may already have made the child a group leader at spawn, in which case setpgid fails.
        if setpgid(pid, pid) == 0 || getpgid(pid) == pid {
            processGroup = pid
            TTYCommandRunner.updateActiveProcessGroupForAppShutdown(pid: pid, processGroup: processGroup)
        }

        self.process = proc
        self.primaryFD = primaryFD
        self.primaryHandle = primaryHandle
        self.secondaryHandle = secondaryHandle
        self.processGroup = processGroup
        self.rootProcessIdentity = TTYProcessTreeTerminator.processIdentity(for: pid)
        self.sessionIdentity = sessionIdentity
        self.startedAt = Date()
    }

    /// Probes never use MCP tools and are killed on timeout, so they must not start ambient servers from
    /// `~/.claude.json`, project `.mcp.json`, or any other MCP configuration: a probe that exits while a server is
    /// still registering can leave that server's shared state wedged for every other Claude or Codex session.
    /// `--strict-mcp-config` admits only `--mcp-config` servers, and the explicit empty config leaves none.
    /// `--mcp-config` is variadic, so the boolean flag stays last to end it before any following operand.
    static let mcpIsolationArguments = ["--mcp-config", #"{"mcpServers":{}}"#, "--strict-mcp-config"]

    /// Process-local settings for short-lived usage probes: opt out of Remote Control so background refreshes do not
    /// register empty cloud/mobile sessions, and disable the user's hooks so polling cannot run SessionStart or other
    /// hook commands. Saved user settings are unchanged and managed policy still applies.
    static let probeSettingsArguments = ["--settings", #"{"remoteControlAtStartup":false,"disableAllHooks":true}"#]

    static func isolatedProbeWorkingDirectoryURL() throws -> URL {
        let directory = ClaudeStatusProbe.preparedProbeWorkingDirectoryURL()
        guard ClaudeStatusProbe.isDedicatedProbeWorkingDirectory(directory) else {
            throw SessionError.ioFailed("Cannot prepare Claude's isolated probe directory.")
        }
        return directory
    }

    static func launchArguments(sessionID: UUID) -> [String] {
        // `/usage` is interactive, while Claude's no-persistence option is print-only. Reusing one explicit ID keeps
        // repeated probe launches from registering a fresh empty account session every time.
        ["--allowed-tools", ""] + self.mcpIsolationArguments + self.probeSettingsArguments
            + ["--session-id", sessionID.uuidString.lowercased()]
    }

    static func loadOrCreateProbeSessionID(
        in directory: URL,
        fileManager fm: FileManager = .default) -> UUID
    {
        let url = directory.appendingPathComponent(self.probeSessionIDFilename, isDirectory: false)
        if let existing = self.readProbeSessionID(from: url) {
            return existing
        }

        let sessionID = UUID()
        do {
            try fm.createDirectory(
                at: directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700])
            try sessionID.uuidString.lowercased().write(to: url, atomically: true, encoding: .utf8)
        } catch {
            Self.log.warning(
                "Claude probe session identity persistence failed",
                metadata: ["error": error.localizedDescription])
            return self.fallbackProbeSessionID
        }

        #if os(macOS) || os(Linux)
        do {
            try fm.setAttributes(
                [.posixPermissions: NSNumber(value: Int16(0o600))],
                ofItemAtPath: url.path)
        } catch {
            Self.log.warning(
                "Claude probe session identity permission hardening failed",
                metadata: ["error": error.localizedDescription])
        }
        #endif
        return sessionID
    }

    private static func readProbeSessionID(from url: URL) -> UUID? {
        guard let raw = try? String(contentsOf: url, encoding: .utf8) else { return nil }
        return UUID(uuidString: raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    static func launchEnvironment(baseEnv: [String: String] = ProcessInfo.processInfo.environment) -> [String: String] {
        var env = self.scrubbedClaudeEnvironment(from: TTYCommandRunner.enrichedEnvironment(baseEnv: baseEnv))
        // Passive status and auth probes must not mutate or update the user's Claude CLI installation.
        env["DISABLE_AUTOUPDATER"] = "1"
        // The fullscreen renderer diffs /usage against a startup screen the capture has dropped, losing unchanged
        // cells such as "Current week (all models)". This overrides CLAUDE_CODE_NO_FLICKER and the `tui` setting.
        env["CLAUDE_CODE_DISABLE_ALTERNATE_SCREEN"] = "1"
        return env
    }

    private static func scrubbedClaudeEnvironment(from base: [String: String]) -> [String: String] {
        var env = base
        let explicitKeys: [String] = [
            ClaudeOAuthCredentialsStore.environmentTokenKey,
            ClaudeOAuthCredentialsStore.environmentScopesKey,
        ]
        for key in explicitKeys {
            env.removeValue(forKey: key)
        }
        for key in env.keys where key.hasPrefix("ANTHROPIC_") {
            env.removeValue(forKey: key)
        }
        return env
    }

    #if canImport(Darwin)
    /// Current identities of the live session tree, revalidated against the launch-time root identity.
    private func currentLiveTreeIdentities() -> Set<TTYProcessTreeTerminator.ProcessIdentity> {
        guard let proc = self.process, proc.isRunning,
              let rootIdentity = self.rootProcessIdentity
              ?? TTYProcessTreeTerminator.processIdentity(for: proc.processIdentifier),
              TTYProcessTreeTerminator.isCurrent(rootIdentity)
        else { return [] }
        let rootPID = rootIdentity.pid
        let treePIDs = Set([rootPID] + TTYProcessTreeTerminator.descendantPIDs(of: rootPID))
        let uid = getuid()
        var identities: Set<TTYProcessTreeTerminator.ProcessIdentity> = []
        for pid in treePIDs {
            guard let info = DarwinProcessEnumerator.processInfo(pid: pid),
                  info.pbi_uid == uid,
                  pid == rootPID || treePIDs.contains(pid_t(info.pbi_ppid)),
                  let identity = TTYProcessTreeTerminator.processIdentity(for: pid),
                  TTYProcessTreeTerminator.isCurrent(identity)
            else { continue }
            identities.insert(identity)
        }
        return identities
    }

    /// A process is session-owned when it is in the live session tree, or when it stays in a process group led by
    /// a live tree member (including the watchdog's isolated Claude group after its launcher shell exited).
    /// The caller's own group is never adopted.
    private func ownsProcess(
        _ identity: TTYProcessTreeTerminator.ProcessIdentity,
        liveTreeIdentities: Set<TTYProcessTreeTerminator.ProcessIdentity>) -> Bool
    {
        let pid = identity.pid
        guard pid > 1, pid != getpid(),
              let info = DarwinProcessEnumerator.processInfo(pid: pid),
              info.pbi_uid == getuid(),
              TTYProcessTreeTerminator.isCurrent(identity)
        else { return false }
        if liveTreeIdentities.contains(identity) {
            return true
        }
        let group = getpgid(pid)
        guard group > 1, group != getpgrp(),
              liveTreeIdentities.contains(where: { leader in
                  leader.pid == group
                      && identity.startToken >= leader.startToken
                      && TTYProcessTreeTerminator.isCurrent(leader)
                      && getpgid(leader.pid) == group
              })
        else { return false }
        return TTYProcessTreeTerminator.isCurrent(identity) && getpgid(pid) == group
    }
    #endif

    /// Sends SIGTERM only to `/usr/bin/caffeinate` processes owned by this session. Other executables and unrelated
    /// process groups are left alone, and there is no recurring scan.
    private func releaseSleepInhibitors() {
        #if canImport(Darwin)
        let liveTreeIdentities = self.currentLiveTreeIdentities()
        guard !liveTreeIdentities.isEmpty else { return }
        for pid in DarwinProcessEnumerator.allPIDs() {
            guard DarwinProcessEnumerator.executablePath(pid: pid) == "/usr/bin/caffeinate",
                  let identity = TTYProcessTreeTerminator.processIdentity(for: pid),
                  self.ownsProcess(identity, liveTreeIdentities: liveTreeIdentities),
                  TTYProcessTreeTerminator.isCurrent(identity)
            else { continue }
            kill(identity.pid, SIGTERM)
        }
        #endif
    }

    /// Callers hold the operation gate, so no other capture or reset can run while this waits.
    private func cleanup() async {
        guard let proc = self.process else { return }
        self.releaseSleepInhibitors()
        Self.log.debug("Claude CLI session stopping")
        // Signal descendants by launch identity, so a recycled PID is never targeted after they exit.
        let descendants = TTYProcessTreeTerminator.descendantPIDs(of: proc.processIdentifier)
            .compactMap { TTYProcessTreeTerminator.processIdentity(for: $0) }
        if proc.isRunning {
            try? self.writeAllToPrimary(Data("/exit\r".utf8))
        }
        try? self.secondaryHandle?.close()

        let primaryFD = self.primaryFD
        let primaryHandle = self.primaryHandle
        let processGroup = self.processGroup
        self.process = nil
        self.primaryHandle = nil
        self.secondaryHandle = nil
        self.primaryFD = -1
        self.processGroup = nil
        self.rootProcessIdentity = nil
        self.sessionIdentity = nil
        self.startedAt = nil

        // The process stays registered for app shutdown until it is gone, so quitting can still kill it at once.
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .utility).async {
                TTYCommandRunner.drainUntilExit(primaryFD: primaryFD, isRunning: { proc.isRunning })
                Self.terminateRemaining(proc, processGroup: processGroup, descendants: descendants)
                try? primaryHandle?.close()
                continuation.resume()
            }
        }
        TTYCommandRunner.unregisterActiveProcessForAppShutdown(pid: proc.processIdentifier)
    }

    /// Stops whatever this session still owns: SIGTERM, up to one second to exit, then SIGKILL.
    private static func terminateRemaining(
        _ proc: Process,
        processGroup: pid_t?,
        descendants: [TTYProcessTreeTerminator.ProcessIdentity])
    {
        func liveDescendants() -> [pid_t] {
            descendants.filter(TTYProcessTreeTerminator.isCurrent).map(\.pid)
        }
        func signalRemaining(_ signal: Int32) {
            if proc.isRunning {
                TTYProcessTreeTerminator.terminateProcessTree(
                    rootPID: proc.processIdentifier,
                    processGroup: processGroup,
                    signal: signal,
                    knownDescendants: liveDescendants())
                return
            }
            for pid in liveDescendants() {
                kill(pid, signal)
            }
            // With its leader gone, the group can only hold processes this session left behind. A process that now
            // has the leader's PID means the ID was reused, so leave that group alone.
            if let processGroup, TTYProcessTreeTerminator.processIdentity(for: processGroup) == nil {
                kill(-processGroup, signal)
            }
        }

        signalRemaining(SIGTERM)
        let deadline = Date().addingTimeInterval(1.0)
        while proc.isRunning || !liveDescendants().isEmpty, Date() < deadline {
            usleep(20000)
        }
        signalRemaining(SIGKILL)
    }

    private func readChunk() -> Data {
        guard self.primaryFD >= 0 else { return Data() }
        var appended = Data()
        while true {
            var tmp = [UInt8](repeating: 0, count: 8192)
            let n = read(self.primaryFD, &tmp, tmp.count)
            if n > 0 {
                appended.append(contentsOf: tmp.prefix(n))
                continue
            }
            break
        }
        return appended
    }

    private func drainOutput() {
        _ = self.readChunk()
    }

    private func shouldStopForIdleTimeout(
        idleTimeout: TimeInterval?,
        bufferIsEmpty: Bool,
        lastOutputAt: Date) -> Bool
    {
        guard let idleTimeout, !bufferIsEmpty else { return false }
        return Date().timeIntervalSince(lastOutputAt) >= idleTimeout
    }

    private static func usageCommandAppearsActive(_ normalizedText: String) -> Bool {
        normalizedText.contains("currentsession")
            || normalizedText.contains("loadingusage")
            || normalizedText.contains("showplan")
            || normalizedText.contains("failedtoloadusagedata")
            || normalizedText.contains("currentlyusingyoursubscription")
    }

    private func sendPeriodicEnterIfNeeded(every: TimeInterval?, lastEnterAt: inout Date) {
        guard let every, Date().timeIntervalSince(lastEnterAt) >= every else { return }
        try? self.send("\r")
        lastEnterAt = Date()
    }

    private func send(_ text: String) throws {
        guard let data = text.data(using: .utf8) else { return }
        guard self.primaryFD >= 0 else { throw SessionError.processExited }
        try self.writeAllToPrimary(data)
    }

    private func writeAllToPrimary(_ data: Data) throws {
        guard self.primaryFD >= 0 else { throw SessionError.processExited }
        try data.withUnsafeBytes { rawBytes in
            guard let baseAddress = rawBytes.baseAddress else { return }
            var offset = 0
            var retries = 0
            while offset < rawBytes.count {
                let written = write(self.primaryFD, baseAddress.advanced(by: offset), rawBytes.count - offset)
                if written > 0 {
                    offset += written
                    retries = 0
                    continue
                }
                if written == 0 {
                    break
                }

                let err = errno
                if err == EINTR || err == EAGAIN || err == EWOULDBLOCK {
                    retries += 1
                    if retries > 200 {
                        throw SessionError.ioFailed("write to PTY would block")
                    }
                    usleep(5000)
                    continue
                }
                throw SessionError.ioFailed("write to PTY failed: \(String(cString: strerror(err)))")
            }
        }
    }
}
