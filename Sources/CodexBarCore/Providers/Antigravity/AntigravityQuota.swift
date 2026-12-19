import Foundation

enum AntigravityQuota {
    enum Route {
        case direct, headless

        var arguments: [String] {
            switch self {
            case .direct: ["usage", "--json"]
            case .headless: ["-p", "/usage", "--output-format", "json"]
            }
        }
    }

    private struct Result: Decodable {
        let status: String
        let numTurns: Int?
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
        let groups: [DecodedEntry<Group>]
    }

    private struct Group: Decodable {
        let name: String?
        let buckets: [DecodedEntry<Bucket>]?
    }

    /// A malformed group or bucket must leave its siblings available.
    private struct DecodedEntry<Value: Decodable>: Decodable {
        let value: Value?

        init(from decoder: Decoder) {
            self.value = try? Value(from: decoder)
        }
    }

    private struct Bucket: Decodable {
        let id: String
        let name: String?
        let window: String?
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
            let route = try Self.quotaRoute(version.stdout)
            let result = try await Self.run(
                binary,
                arguments: route.arguments,
                environment: environment)
            return try Self.parse(result.stdout, route: route)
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

    private static func quotaRoute(_ output: String) throws -> Route {
        guard let match = output.firstMatch(of: /(?:^|\s)v?([0-9]+)\.([0-9]+)\.([0-9]+)(?=\s|$)/),
              let major = Int(match.1), let minor = Int(match.2), let patch = Int(match.3),
              (major, minor, patch) >= (1, 1, 11)
        else { throw QuotaError.updateCLI }
        // The direct command was introduced in 1.5.22. Select the legacy route by version
        // so a failure of the direct command never starts a headless prompt.
        if (major, minor, patch) >= (1, 5, 22) {
            return .direct
        }
        return .headless
    }

    static func parse(_ output: String, route: Route = .direct, now: Date = Date()) throws -> UsageSnapshot {
        guard let result = try? JSONDecoder().decode(Result.self, from: Data(output.utf8)),
              result.status == "SUCCESS", route == .direct || result.numTurns == 0,
              let command = result.command, command.name == "usage"
        else { throw QuotaError.invalidOutput }

        var seen: Set<String> = []
        let windows = command.data.groups.compactMap(\.value).flatMap { group in
            (group.buckets ?? []).compactMap { entry -> NamedRateWindow? in
                guard let bucket = entry.value,
                      let window = Self.rateWindow(group: group.name, bucket: bucket, now: now),
                      seen.insert(bucket.id).inserted
                else { return nil }
                return window
            }
        }
        let primary = Self.geminiWindow(windows, id: "gemini-5h", minutes: 300)
        let secondary = Self.geminiWindow(windows, id: "gemini-weekly", minutes: 10080)
        guard primary != nil || secondary != nil else { throw QuotaError.noQuota }
        let thirdPartyWeekly = windows.first { $0.id == "3p-weekly" }
        return UsageSnapshot(
            primary: primary,
            secondary: secondary,
            extraRateWindows: thirdPartyWeekly.map { [$0] },
            updatedAt: now,
            dataConfidence: .percentOnly)
    }

    private static func rateWindow(group: String?, bucket: Bucket, now: Date) -> NamedRateWindow? {
        guard bucket.disabled != true,
              let remaining = bucket.remainingFraction, (0...1).contains(remaining),
              !bucket.id.isEmpty
        else { return nil }

        let reset = bucket.resetTime.flatMap(Self.resetDate)
        // The CLI reports a Unix-epoch reset when the quota window has yet to start.
        let untouched = reset.map { $0.timeIntervalSince1970 <= 0 } ?? false
        if let reset, !untouched, reset <= now { return nil }
        let minutes: Int? = switch bucket.window?.lowercased() {
        case "weekly", "7d": 10080
        case "5h", "five-hour", "five_hour": 300
        default: nil
        }
        return NamedRateWindow(
            id: bucket.id,
            title: "\(group ?? "Antigravity") · \(bucket.name ?? "Quota")",
            window: RateWindow(
                usedPercent: untouched ? 0 : (1 - remaining) * 100,
                windowMinutes: minutes,
                resetsAt: untouched ? nil : reset,
                resetDescription: nil))
    }

    private static func resetDate(_ value: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        if let date = formatter.date(from: value) { return date }
        formatter.formatOptions.insert(.withFractionalSeconds)
        return formatter.date(from: value)
    }

    private static func geminiWindow(_ windows: [NamedRateWindow], id: String, minutes: Int) -> RateWindow? {
        let eligible = windows.filter { $0.window.windowMinutes == minutes && !$0.id.hasPrefix("3p-") }
        return eligible.first { $0.id == id }?.window ?? eligible.map(\.window)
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
