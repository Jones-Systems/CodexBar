import Foundation

enum AntigravityQuota {
    private struct Result: Decodable {
        let status: String
        let numTurns: Int
        let command: Command?

        enum CodingKeys: String, CodingKey {
            case status, command
            case numTurns = "num_turns"
        }
    }

    private struct Command: Decodable {
        let name: String
        let data: Payload
    }

    private struct Payload: Decodable {
        let groups: [Group]
    }

    private struct Group: Decodable {
        let name: String
        let buckets: [Bucket]
    }

    private struct Bucket: Decodable {
        let id: String
        let name: String
        let window: String
        let remainingFraction: Double?
        let resetTime: String?
        let disabled: Bool?

        enum CodingKeys: String, CodingKey {
            case id, name, window, disabled
            case remainingFraction = "remaining_fraction"
            case resetTime = "reset_time"
        }
    }

    static func fetch(environment: [String: String]) async throws -> UsageSnapshot {
        guard let binary = BinaryLocator.resolveAntigravityBinary(env: environment) else {
            throw QuotaError.missingCLI
        }
        var environment = environment
        environment["AGY_CLI_DISABLE_AUTO_UPDATE"] = "true"
        do {
            let version = try await Self.run(binary, arguments: ["--version"], environment: environment)
            guard Self.supportsQuotaCommand(version.stdout) else { throw QuotaError.updateCLI }
            let result = try await Self.run(
                binary,
                arguments: ["-p", "/usage", "--output-format", "json"],
                environment: environment)
            return try Self.parse(result.stdout)
        } catch let error as QuotaError {
            throw error
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw QuotaError.commandFailed
        }
    }

    private static func run(
        _ binary: String,
        arguments: [String],
        environment: [String: String]) async throws -> SubprocessResult
    {
        try await SubprocessRunner.run(
            binary: binary,
            arguments: arguments,
            environment: environment,
            timeout: 12,
            maxOutputBytes: 256 * 1024,
            standardInput: FileHandle.nullDevice,
            currentDirectoryURL: URL(fileURLWithPath: "/", isDirectory: true),
            label: "Antigravity CLI quota")
    }

    static func supportsQuotaCommand(_ output: String) -> Bool {
        guard let match = output.firstMatch(of: /(?:^|\s)v?([0-9]+)\.([0-9]+)\.([0-9]+)(?=\s|$)/),
              let major = Int(match.1), let minor = Int(match.2), let patch = Int(match.3)
        else { return false }
        return (major, minor, patch) >= (1, 1, 11)
    }

    static func parse(_ output: String, now: Date = Date()) throws -> UsageSnapshot {
        guard let result = try? JSONDecoder().decode(Result.self, from: Data(output.utf8)),
              result.status == "SUCCESS", result.numTurns == 0,
              let command = result.command, command.name == "usage"
        else { throw QuotaError.invalidOutput }

        var seen: Set<String> = []
        let windows = command.data.groups.flatMap { group in
            group.buckets.compactMap { bucket -> NamedRateWindow? in
                guard let window = Self.rateWindow(group: group.name, bucket: bucket, now: now),
                      seen.insert(bucket.id).inserted
                else { return nil }
                return window
            }
        }
        let primary = Self.bindingWindow(windows, minutes: 300)
        let secondary = Self.bindingWindow(windows, minutes: 10080)
        guard primary != nil || secondary != nil else { throw QuotaError.noQuota }
        return UsageSnapshot(
            primary: primary,
            secondary: secondary,
            extraRateWindows: nil,
            updatedAt: now,
            dataConfidence: .percentOnly)
    }

    private static func rateWindow(group: String, bucket: Bucket, now: Date) -> NamedRateWindow? {
        guard bucket.disabled != true,
              let remaining = bucket.remainingFraction, (0...1).contains(remaining),
              !bucket.id.isEmpty
        else { return nil }

        let reset = bucket.resetTime.flatMap(Self.resetDate)
        if let reset, reset <= now { return nil }
        let minutes: Int? = switch bucket.window.lowercased() {
        case "weekly", "7d": 10080
        case "5h", "five-hour", "five_hour": 300
        default: nil
        }
        return NamedRateWindow(
            id: bucket.id,
            title: "\(group) · \(bucket.name)",
            window: RateWindow(
                usedPercent: (1 - remaining) * 100,
                windowMinutes: minutes,
                resetsAt: reset,
                resetDescription: nil))
    }

    private static func resetDate(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions.insert(.withFractionalSeconds)
        return formatter.date(from: value)
    }

    private static func bindingWindow(_ windows: [NamedRateWindow], minutes: Int) -> RateWindow? {
        windows.lazy.map(\.window).filter { $0.windowMinutes == minutes }
            .max { $0.usedPercent < $1.usedPercent }
    }

    private enum QuotaError: LocalizedError {
        case missingCLI, updateCLI, commandFailed, invalidOutput, noQuota

        var errorDescription: String? {
            switch self {
            case .missingCLI:
                "Install the official Antigravity CLI (agy) and sign in with your Google account."
            case .updateCLI:
                "Update Antigravity CLI to version 1.1.11 or later to read quota."
            case .commandFailed:
                "Antigravity CLI could not read quota. Check Google sign-in and /usage in agy."
            case .invalidOutput:
                "Antigravity CLI returned an unrecognized quota response. Check /usage in agy."
            case .noQuota:
                "Antigravity CLI has no current percentage limits to show."
            }
        }
    }
}
