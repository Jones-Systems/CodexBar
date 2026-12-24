#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

// MARK: - Failure classification

/// Sanitized Antigravity quota failures. Raw CLI output never reaches the UI: it can contain
/// account-identifying URLs, proxy details or local paths.
enum AntigravityQuotaError: LocalizedError, Equatable {
    case missingCLI
    case updateCLI
    case signedOut
    case timedOut
    case setupFailed
    case commandFailed
    case invalidOutput
    case noQuota

    var errorDescription: String? {
        switch self {
        case .missingCLI:
            "Install the official Antigravity CLI (agy) and sign in with your Google account."
        case .updateCLI:
            "Update Antigravity CLI to version 1.1.11 or later to read quota."
        case .signedOut:
            "Antigravity CLI is signed out. Run agy in Terminal and sign in with your Google account."
        case .timedOut:
            "Antigravity CLI did not report quota in time. Try again, or check /usage in agy."
        case .setupFailed:
            "CodexBar could not prepare a private directory for the Antigravity CLI quota check."
        case .commandFailed:
            "Antigravity CLI could not read quota. Check Google sign-in and /usage in agy."
        case .invalidOutput:
            "Antigravity CLI returned an unrecognized quota response. Check /usage in agy."
        case .noQuota:
            "Antigravity CLI has no current percentage limits to show."
        }
    }

    static func classify(_ error: SubprocessRunnerError) -> AntigravityQuotaError {
        switch error {
        case .timedOut:
            .timedOut
        case let .nonZeroExit(_, stderr):
            AntigravitySignInEvidence.contains(stderr) ? .signedOut : .commandFailed
        case .binaryNotFound:
            .missingCLI
        case .launchFailed:
            .commandFailed
        case .outputTooLarge:
            .invalidOutput
        }
    }
}

/// Text that establishes the CLI cannot read quota until the user signs in again.
enum AntigravitySignInEvidence {
    private static let patterns = [
        #"select\s+login\s+method"#,
        #"not\s+logged\s+in"#,
        #"not\s+signed\s+in"#,
        #"\bunauthenticated\b"#,
        #"authentication\s+required"#,
        #"login\s+required"#,
        #"please\s+(log|sign)\s+in"#,
        #"keyring\s*auth\s*:\s*timed\s+out"#,
    ]

    static func contains(_ text: String) -> Bool {
        self.patterns.contains { text.range(of: $0, options: [.regularExpression, .caseInsensitive]) != nil }
    }
}

// MARK: - Executable version cache

/// Remembers the version reported by each resolved `agy` executable while its file is unchanged.
///
/// The version is a property of the executable, not of the selected Jones Code profile, so no account,
/// environment or usage data is part of the key or the value. Unknown versions, failures and cancelled
/// probes are never stored and are probed again on the next refresh.
actor AntigravityVersionCache {
    typealias Version = (major: Int, minor: Int, patch: Int)

    static let shared = AntigravityVersionCache()

    struct ExecutableIdentity: Equatable {
        let path: String
        let modified: Date
        let size: UInt64
        let inode: UInt64
        let device: UInt64
    }

    private let maxEntries: Int
    private var entries: [String: (identity: ExecutableIdentity, version: Version)] = [:]
    private var recency: [String] = []

    init(maxEntries: Int = 4) {
        self.maxEntries = max(1, maxEntries)
    }

    func version(
        binary: String,
        probe: @Sendable () async throws -> Version?) async throws -> Version?
    {
        guard let identity = Self.identity(binary: binary) else { return try await probe() }
        if let entry = self.entries[identity.path], entry.identity == identity {
            self.touch(identity.path)
            return entry.version
        }
        let version = try await probe()
        try Task.checkCancellation()
        guard let version else { return nil }
        // A replacement can land while the probe runs; record only a version observed for the current file.
        guard Self.identity(binary: binary) == identity else { return version }
        self.entries[identity.path] = (identity, version)
        self.touch(identity.path)
        while self.recency.count > self.maxEntries {
            self.entries.removeValue(forKey: self.recency.removeFirst())
        }
        return version
    }

    private func touch(_ path: String) {
        self.recency.removeAll { $0 == path }
        self.recency.append(path)
    }

    static func identity(binary: String) -> ExecutableIdentity? {
        let path = URL(fileURLWithPath: binary).resolvingSymlinksInPath().path
        guard FileManager.default.isExecutableFile(atPath: path),
              let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let modified = attributes[.modificationDate] as? Date,
              let size = (attributes[.size] as? NSNumber)?.uint64Value,
              let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value,
              let device = (attributes[.systemNumber] as? NSNumber)?.uint64Value
        else { return nil }
        return ExecutableIdentity(path: path, modified: modified, size: size, inode: inode, device: device)
    }
}

// MARK: - Passive runner

/// Runs `agy` for a background quota read without giving it a way to start interactive sign-in.
///
/// Each run gets a private `0700` working directory holding failing `open` and `xdg-open` launchers.
/// That directory is first on `PATH` and `BROWSER` names its failing launcher, so a signed-out CLI cannot
/// open a browser. After the CLI exits, times out or is cancelled, processes still in the CLI's own process
/// group are terminated (see ``AntigravityProcessGroupCleanup``), then the directory is removed.
/// Profile-scoped variables in `environment` (such as `GEMINI_HOME`) are passed through unchanged.
enum AntigravityCLIRunner {
    /// Records the shell's PID, then replaces the shell with `agy`, which keeps that PID. `SubprocessRunner`
    /// makes the launched process its own group leader, so the recorded PID also names the spawned group.
    private static let trampoline = #"printf '%s' "$$" > "$0" && exec "$@""#

    static func run(
        binary: String,
        arguments: [String],
        environment: [String: String],
        timeout: TimeInterval,
        maxOutputBytes: Int) async throws -> SubprocessResult
    {
        try Task.checkCancellation()
        guard FileManager.default.isExecutableFile(atPath: binary) else { throw AntigravityQuotaError.missingCLI }
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("codexbar-agy-" + UUID().uuidString, isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        } catch {
            throw AntigravityQuotaError.setupFailed
        }
        defer { try? FileManager.default.removeItem(at: directory) }

        var environment = environment
        for command in ["open", "xdg-open"] {
            guard FileManager.default.createFile(
                atPath: directory.appendingPathComponent(command).path,
                contents: Data("#!/bin/sh\nexit 1\n".utf8),
                attributes: [.posixPermissions: 0o700])
            else { throw AntigravityQuotaError.setupFailed }
        }
        let inheritedPATH = environment["PATH"].flatMap { $0.isEmpty ? nil : $0 } ?? "/usr/bin:/bin"
        environment["PATH"] = directory.path + ":" + inheritedPATH
        environment["BROWSER"] = directory.appendingPathComponent("open").path

        let pidFile = directory.appendingPathComponent(".agy-pid")
        let cleanup = AntigravityProcessGroupCleanup()
        do {
            let result = try await SubprocessRunner.run(
                binary: "/bin/sh",
                arguments: ["-c", Self.trampoline, pidFile.path, binary] + arguments,
                environment: environment,
                timeout: timeout,
                maxOutputBytes: maxOutputBytes,
                standardInput: FileHandle.nullDevice,
                currentDirectoryURL: directory,
                label: "Antigravity CLI quota")
            await cleanup.reapOffCooperativePool(groupFile: pidFile)
            return result
        } catch {
            await cleanup.reapOffCooperativePool(groupFile: pidFile)
            throw error
        }
    }
}

// MARK: - Spawned-group cleanup

/// Terminates processes left in the process group of one Antigravity CLI launch.
///
/// A process is signalled only while it belongs to the current user, is a member of exactly that group,
/// started after the launch and still has the start identity it was observed with; all of this is checked
/// again before every signal. CodexBar's own process group is never targeted, and processes are never
/// selected by name, executable or directory. A helper that moves to a new process group or session
/// leaves this boundary and is not touched.
struct AntigravityProcessGroupCleanup: Sendable {
    #if canImport(Darwin)
    private let launchedAt = Date()
    #else
    private let launchTicks = Self.uptimeTicks()
    #endif

    func reapOffCooperativePool(groupFile: URL) async {
        guard let text = try? String(contentsOf: groupFile, encoding: .utf8),
              let group = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines))
        else { return }
        await self.reapOffCooperativePool(group: group)
    }

    func reapOffCooperativePool(group: pid_t) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DispatchQueue.global(qos: .utility).async {
                self.reap(group: group)
                continuation.resume()
            }
        }
    }

    func reap(group: pid_t, grace: TimeInterval = 0.4) {
        var identities = self.members(of: group)
        guard !identities.isEmpty else { return }
        for identity in identities {
            self.signal(identity, group: group, SIGTERM)
        }
        let deadline = Date().addingTimeInterval(grace)
        while Date() < deadline {
            usleep(20000)
            identities = identities.filter(TTYProcessTreeTerminator.isCurrent(_:))
            if identities.isEmpty { break }
        }
        // Include members that started during the grace period.
        for identity in Set(identities).union(self.members(of: group)) {
            self.signal(identity, group: group, SIGKILL)
        }
    }

    func members(of group: pid_t) -> [TTYProcessTreeTerminator.ProcessIdentity] {
        guard group > 1, group != getpgrp() else { return [] }
        return self.candidatePIDs().compactMap { pid in
            guard Self.isMember(pid, of: group),
                  let identity = TTYProcessTreeTerminator.processIdentity(for: pid)
            else { return nil }
            return identity
        }
    }

    /// Revalidates membership and start identity at every signal: a remembered PID is never authority to kill.
    private func signal(_ identity: TTYProcessTreeTerminator.ProcessIdentity, group: pid_t, _ signal: Int32) {
        guard group > 1, group != getpgrp(), Self.isMember(identity.pid, of: group),
              TTYProcessTreeTerminator.isCurrent(identity)
        else { return }
        kill(identity.pid, signal)
    }

    private static func isMember(_ pid: pid_t, of group: pid_t) -> Bool {
        guard pid > 0, pid != getpid(), self.isOwnedByCurrentUser(pid) else { return false }
        return getpgid(pid) == group
    }

    // MARK: Platform enumeration

    #if canImport(Darwin)
    /// Same-user processes that started no earlier than one second before the launch.
    private func candidatePIDs() -> [pid_t] {
        let earliest = self.launchedAt.timeIntervalSince1970 - 1
        return DarwinProcessEnumerator.allPIDs().filter { pid in
            guard let info = Self.bsdInfo(pid), info.pbi_uid == getuid() else { return false }
            return TimeInterval(info.pbi_start_tvsec) + TimeInterval(info.pbi_start_tvusec) / 1_000_000 >= earliest
        }
    }

    private static func isOwnedByCurrentUser(_ pid: pid_t) -> Bool {
        self.bsdInfo(pid)?.pbi_uid == getuid()
    }

    private static func bsdInfo(_ pid: pid_t) -> proc_bsdinfo? {
        var info = proc_bsdinfo()
        let size = Int32(MemoryLayout<proc_bsdinfo>.size)
        guard proc_pidinfo(pid, PROC_PIDTBSDINFO, 0, &info, size) == size else { return nil }
        return info
    }
    #else
    /// Processes that started no earlier than one second before the launch, in clock ticks since boot.
    /// Without a readable launch time no process is a candidate.
    private func candidatePIDs() -> [pid_t] {
        guard let launchTicks = self.launchTicks else { return [] }
        let earliest = launchTicks - min(launchTicks, Self.ticksPerSecond)
        let entries = (try? FileManager.default.contentsOfDirectory(atPath: "/proc")) ?? []
        return entries.compactMap { pid_t($0) }.filter { pid in
            guard pid > 0, let identity = TTYProcessTreeTerminator.processIdentity(for: pid) else { return false }
            return identity.startToken >= earliest
        }
    }

    private static var ticksPerSecond: UInt64 {
        UInt64(max(1, sysconf(Int32(_SC_CLK_TCK))))
    }

    private static func uptimeTicks() -> UInt64? {
        guard let text = try? String(contentsOfFile: "/proc/uptime", encoding: .utf8),
              let field = text.split(separator: " ").first, let seconds = Double(field), seconds >= 0
        else { return nil }
        return UInt64(seconds * Double(self.ticksPerSecond))
    }

    private static func isOwnedByCurrentUser(_ pid: pid_t) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: "/proc/\(pid)") else { return false }
        return (attributes[.ownerAccountID] as? NSNumber)?.uint32Value == getuid()
    }
    #endif
}
