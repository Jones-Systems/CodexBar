import Foundation
import Testing
@testable import CodexBarCore

/// Replays the checked-in provider payload corpus (`Fixtures/ProviderPayloads`) through the real portable
/// parsers. Each case directory is integrity-checked against its `SHA256SUMS` before its normalized output is
/// compared byte-for-byte with `expected.json`. Expected snapshots are regenerated manually only; see the
/// corpus README.
struct ProviderPayloadCorpusTests {
    @Test(arguments: ProviderPayloadCorpus.caseIDs())
    func `payload case matches its checksums and normalized snapshot`(caseID: String) throws {
        let directory = ProviderPayloadCorpus.root.appendingPathComponent(caseID, isDirectory: true)
        let problems = try ProviderPayloadCorpus.checksumProblems(in: directory)
        try #require(problems.isEmpty, "\(caseID) fails SHA256SUMS verification: \(problems)")

        let manifest = try ProviderPayloadCorpus.manifest(in: directory)
        let actual = try ProviderPayloadCorpus.normalizedOutput(manifest: manifest, directory: directory)
            .canonicalText() + "\n"
        let expected = try String(contentsOf: directory.appendingPathComponent("expected.json"), encoding: .utf8)
        #expect(actual == expected, """
        \(caseID): normalized parser output differs from expected.json. If the change is intended, review it, \
        replace expected.json with the output below and regenerate SHA256SUMS by hand:
        \(actual)
        """)
    }

    @Test(arguments: [
        ("tampered", ["digest mismatch: input.txt"]),
        ("missing", ["required file absent: PROVENANCE.md", "listed but missing: PROVENANCE.md"]),
        ("unlisted", ["not listed in SHA256SUMS: notes.json"]),
    ])
    func `checksum verification rejects a changed case directory`(change: String, problems: [String]) throws {
        let fileManager = FileManager.default
        let copy = TestFixtureScratch.root.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fileManager.removeItem(at: copy) }
        try fileManager.copyItem(
            at: ProviderPayloadCorpus.root.appendingPathComponent("claude/cli-usage-weekly-only", isDirectory: true),
            to: copy)
        #expect(try ProviderPayloadCorpus.checksumProblems(in: copy).isEmpty)

        switch change {
        case "tampered":
            let input = copy.appendingPathComponent("input.txt")
            try (Data(contentsOf: input) + Data(" ".utf8)).write(to: input)
        case "missing":
            try fileManager.removeItem(at: copy.appendingPathComponent("PROVENANCE.md"))
        default:
            try Data("{}\n".utf8).write(to: copy.appendingPathComponent("notes.json"))
        }
        #expect(try ProviderPayloadCorpus.checksumProblems(in: copy) == problems)
    }

    @Test
    func `corpus layout contains only checksummed provider cases`() throws {
        let fileManager = FileManager.default
        let rootEntries = try ProviderPayloadCorpus.visibleEntries(at: ProviderPayloadCorpus.root)
        for entry in rootEntries where entry != "README.md" {
            let url = ProviderPayloadCorpus.root.appendingPathComponent(entry)
            #expect(ProviderPayloadCorpus.isDirectory(url), "Unexpected corpus root file: \(entry)")
            for caseEntry in try ProviderPayloadCorpus.visibleEntries(at: url) {
                let caseURL = url.appendingPathComponent(caseEntry)
                #expect(ProviderPayloadCorpus.isDirectory(caseURL), "Unexpected provider file: \(entry)/\(caseEntry)")
                #expect(fileManager.fileExists(atPath: caseURL.appendingPathComponent("SHA256SUMS").path))
            }
        }
        #expect(rootEntries.contains("README.md"))

        let caseIDs = ProviderPayloadCorpus.caseIDs()
        #expect(caseIDs.count >= 6, "The corpus walk found too few cases: \(caseIDs)")
        let parsers = try Set(caseIDs.map { caseID in
            try ProviderPayloadCorpus.manifest(in: ProviderPayloadCorpus.root.appendingPathComponent(caseID)).parser
        })
        #expect(parsers == ProviderPayloadCorpus.supportedParsers)
    }
}

// MARK: - Corpus access

enum ProviderPayloadCorpus {
    struct Manifest: Decodable {
        let parser: String
        let input: String
        /// Local wall-clock time (`yyyy-MM-dd'T'HH:mm`) used as the parser's `now`.
        let now: String?
        let home: String?
        let settingsPath: String?
        let subscriptionType: String?
        let rateLimitTier: String?
    }

    static let supportedParsers: Set<String> = [
        "claude-cli-usage",
        "claude-oauth-usage",
        "codex-cli-status",
        "jones-code-settings",
    ]

    static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()
        .deletingLastPathComponent()
        .appendingPathComponent("Fixtures/ProviderPayloads", isDirectory: true)

    /// `<provider>/<case>` identifiers in a stable order; empty when the corpus root is missing, which the
    /// layout test reports.
    static func caseIDs() -> [String] {
        guard let providers = try? self.visibleEntries(at: self.root) else { return [] }
        return providers.flatMap { provider -> [String] in
            let providerURL = self.root.appendingPathComponent(provider, isDirectory: true)
            guard self.isDirectory(providerURL), let cases = try? self.visibleEntries(at: providerURL) else {
                return []
            }
            return cases.filter { self.isDirectory(providerURL.appendingPathComponent($0)) }
                .map { "\(provider)/\($0)" }
        }
    }

    static func visibleEntries(at url: URL) throws -> [String] {
        // Finder metadata is the only ignored entry; every other file must be accounted for.
        try FileManager.default.contentsOfDirectory(atPath: url.path)
            .filter { $0 != ".DS_Store" }
            .sorted()
    }

    static func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) && isDirectory.boolValue
    }

    static func manifest(in directory: URL) throws -> Manifest {
        let data = try Data(contentsOf: directory.appendingPathComponent("case.json"))
        return try JSONDecoder().decode(Manifest.self, from: data)
    }

    /// Every problem that keeps a case directory from matching its `SHA256SUMS`: a malformed or duplicate line,
    /// a listed file that is missing or whose digest differs, a required file that is absent, and any file or
    /// directory the listing does not account for. Empty when the case is intact.
    static func checksumProblems(in directory: URL) throws -> [String] {
        let sums = try String(contentsOf: directory.appendingPathComponent("SHA256SUMS"), encoding: .utf8)
        var problems: [String] = []
        var listed: [String: String] = [:]
        for line in sums.split(separator: "\n") {
            let fields = line.split(separator: " ", maxSplits: 1, omittingEmptySubsequences: false)
            let digest = String(fields[0])
            let name = fields.count == 2 && fields[1].hasPrefix(" ") ? String(fields[1].dropFirst()) : ""
            guard digest.count == 64, digest.allSatisfy({ $0.isHexDigit && !$0.isUppercase }),
                  !name.isEmpty, !name.contains("/")
            else {
                problems.append("malformed SHA256SUMS line: \(line)")
                continue
            }
            if listed.updateValue(digest, forKey: name) != nil {
                problems.append("listed twice: \(name)")
            }
        }

        let present = try Set(self.visibleEntries(at: directory).filter { $0 != "SHA256SUMS" })
        let manifest = try self.manifest(in: directory)
        let required: Set = ["case.json", "expected.json", "PROVENANCE.md", manifest.input]
        problems += required.subtracting(present).sorted().map { "required file absent: \($0)" }
        problems += present.subtracting(listed.keys).sorted().map { "not listed in SHA256SUMS: \($0)" }
        for (name, digest) in listed.sorted(by: { $0.key < $1.key }) {
            let url = directory.appendingPathComponent(name)
            if !present.contains(name) {
                problems.append("listed but missing: \(name)")
            } else if self.isDirectory(url) {
                problems.append("nested directory: \(name)")
            } else if try CanonicalSyncJSON.hash(data: Data(contentsOf: url)) != digest {
                problems.append("digest mismatch: \(name)")
            }
        }
        return problems
    }

    static func normalizedOutput(manifest: Manifest, directory: URL) throws -> PayloadJSON {
        let data = try Data(contentsOf: directory.appendingPathComponent(manifest.input))
        let text = try #require(String(bytes: data, encoding: .utf8), "\(manifest.input) is not UTF-8")
        let parse: () throws -> PayloadJSON
        switch manifest.parser {
        case "claude-cli-usage":
            parse = { try Self.normalized(ClaudeStatusProbe.parse(text: text)) }
        case "claude-oauth-usage":
            parse = {
                let usage = try ClaudeUsageFetcher._mapOAuthUsageForTesting(
                    data,
                    rateLimitTier: manifest.rateLimitTier,
                    subscriptionType: manifest.subscriptionType)
                return Self.normalized(ClaudeOAuthFetchStrategy._snapshotForTesting(from: usage))
            }
        case "codex-cli-status":
            let now = try #require(manifest.now.flatMap(Self.localDate), "codex-cli-status requires now")
            parse = { try Self.normalized(CodexStatusProbe.parse(text: text, now: now)) }
        case "jones-code-settings":
            let home = try #require(manifest.home, "jones-code-settings requires home")
            let settingsPath = try #require(manifest.settingsPath, "jones-code-settings requires settingsPath")
            parse = {
                Self.normalized(JonesCodeProviderDiscovery.parse(
                    data: data,
                    settingsURL: URL(fileURLWithPath: settingsPath),
                    home: URL(fileURLWithPath: home, isDirectory: true)))
            }
        default:
            Issue.record("Unsupported parser \(manifest.parser)")
            return .null
        }
        do {
            return try parse()
        } catch {
            // Rejections are part of the contract: snapshot the typed error instead of failing the case.
            return .object([
                "error": .object([
                    "type": .string(String(reflecting: type(of: error))),
                    "value": .string(String(describing: error)),
                ]),
            ])
        }
    }
}

// MARK: - Normalization

extension ProviderPayloadCorpus {
    /// Drops `rawText` and the reset dates derived from the wall clock; reset descriptions stay exact.
    static func normalized(_ snapshot: ClaudeStatusSnapshot) -> PayloadJSON {
        .object([
            "accountEmail": .string(snapshot.accountEmail),
            "accountOrganization": .string(snapshot.accountOrganization),
            "extraRateWindows": .array(snapshot.extraRateWindows.map { Self.normalized($0, resetsAt: false) }),
            "loginMethod": .string(snapshot.loginMethod),
            "opusPercentLeft": .int(snapshot.opusPercentLeft),
            "opusResetDescription": .string(snapshot.opusResetDescription),
            "primaryResetDescription": .string(snapshot.primaryResetDescription),
            "secondaryResetDescription": .string(snapshot.secondaryResetDescription),
            "sessionPercentLeft": .int(snapshot.sessionPercentLeft),
            "weeklyPercentLeft": .int(snapshot.weeklyPercentLeft),
        ])
    }

    /// Drops `updatedAt` and host-formatted reset descriptions; absolute reset instants stay exact.
    static func normalized(_ snapshot: UsageSnapshot) -> PayloadJSON {
        .object([
            "extraRateWindows": snapshot.extraRateWindows.map { .array($0.map { Self.normalized($0) }) } ?? .null,
            "identity": snapshot.identity.map { identity in
                .object([
                    "accountEmail": .string(identity.accountEmail),
                    "accountOrganization": .string(identity.accountOrganization),
                    "loginMethod": .string(identity.loginMethod),
                ])
            } ?? .null,
            "primary": self.normalized(snapshot.primary),
            "providerCost": snapshot.providerCost.map { cost in
                .object([
                    "currencyCode": .string(cost.currencyCode),
                    "limit": .double(cost.limit),
                    "period": .string(cost.period),
                    "used": .double(cost.used),
                ])
            } ?? .null,
            "secondary": self.normalized(snapshot.secondary),
            "tertiary": self.normalized(snapshot.tertiary),
        ])
    }

    static func normalized(_ snapshot: CodexStatusSnapshot) -> PayloadJSON {
        .object([
            "codexCreditLimit": snapshot.codexCreditLimit.map { limit in
                .object([
                    "limit": .double(limit.limit),
                    "remaining": .double(limit.remaining),
                    "remainingPercent": .double(limit.remainingPercent),
                    "resetsAtLocal": .string(limit.resetsAt.map(Self.localText)),
                    "title": .string(limit.title),
                    "used": .double(limit.used),
                ])
            } ?? .null,
            "credits": .double(snapshot.credits),
            "fiveHourPercentLeft": .int(snapshot.fiveHourPercentLeft),
            "fiveHourResetDescription": .string(snapshot.fiveHourResetDescription),
            "fiveHourResetsAtLocal": .string(snapshot.fiveHourResetsAt.map(self.localText)),
            "weeklyPercentLeft": .int(snapshot.weeklyPercentLeft),
            "weeklyResetDescription": .string(snapshot.weeklyResetDescription),
            "weeklyResetsAtLocal": .string(snapshot.weeklyResetsAt.map(self.localText)),
        ])
    }

    static func normalized(_ profiles: JonesCodeProviderDiscovery.Profiles) -> PayloadJSON {
        .object([
            "antigravity": .array(profiles.antigravity.map { profile in
                .object([
                    "authMethod": .string(profile.authMethod),
                    "binaryPath": .string(profile.binaryPath),
                    "displayName": .string(profile.displayName),
                    "geminiHomePath": .string(profile.geminiHomePath),
                    "instanceId": .string(profile.instanceId),
                ])
            }),
            "claude": .array(profiles.claude.map { profile in
                .object([
                    "binaryPath": .string(profile.binaryPath),
                    "configDirectoryPath": .string(profile.configDirectoryPath),
                    "displayName": .string(profile.displayName),
                    "instanceId": .string(profile.instanceId),
                    "isDefaultInstance": .bool(profile.isDefaultInstance),
                    "nativeCLI": .string(profile.nativeCLI(enrolledCLI: nil)),
                    "secureStorageConfigDirectoryPath": .string(profile.secureStorageConfigDirectoryPath),
                ])
            }),
            "codex": .array(profiles.codex.map { profile in
                .object([
                    "binaryPath": .string(profile.binaryPath),
                    "displayName": .string(profile.displayName),
                    "homePath": .string(profile.homePath),
                    "instanceId": .string(profile.instanceId),
                    "isDefaultInstance": .bool(profile.isDefaultInstance),
                ])
            }),
            "codexHomePaths": .array(profiles.codexHomePaths.map { .string($0) }),
            "hasAntigravityConfiguration": .bool(profiles.hasAntigravityConfiguration),
            "hasClaudeConfiguration": .bool(profiles.hasClaudeConfiguration),
            "hasCodexConfiguration": .bool(profiles.hasCodexConfiguration),
        ])
    }

    static func normalized(_ named: NamedRateWindow, resetsAt: Bool = true) -> PayloadJSON {
        .object([
            "id": .string(named.id),
            "title": .string(named.title),
            "usageKnown": .bool(named.usageKnown),
            "window": self.normalized(named.window, resetsAt: resetsAt, resetDescription: !resetsAt),
        ])
    }

    /// CLI windows keep their scraped reset text; API windows keep their absolute reset instant instead.
    static func normalized(
        _ window: RateWindow?,
        resetsAt: Bool = true,
        resetDescription: Bool = false) -> PayloadJSON
    {
        guard let window else { return .null }
        var fields: [String: PayloadJSON] = [
            "isSyntheticPlaceholder": .bool(window.isSyntheticPlaceholder),
            "usedPercent": .double(window.usedPercent),
            "windowMinutes": .int(window.windowMinutes),
        ]
        if resetsAt {
            fields["resetsAt"] = .string(window.resetsAt.map(Self.utcText))
        }
        if resetDescription {
            fields["resetDescription"] = .string(window.resetDescription)
        }
        return .object(fields)
    }

    private static var localCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    static func localDate(_ text: String) -> Date? {
        let parts = text.split(whereSeparator: { "-T:".contains($0) }).compactMap { Int($0) }
        guard parts.count == 5 else { return nil }
        return self.localCalendar.date(from: DateComponents(
            year: parts[0], month: parts[1], day: parts[2], hour: parts[3], minute: parts[4]))
    }

    /// Reset dates parsed in the host time zone render in that same zone, so snapshots are zone-independent.
    static func localText(_ date: Date) -> String {
        let parts = self.localCalendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        let pad = { (value: Int?, width: Int) -> String in
            let digits = String(value ?? 0)
            return String(repeating: "0", count: max(0, width - digits.count)) + digits
        }
        return "\(pad(parts.year, 4))-\(pad(parts.month, 2))-\(pad(parts.day, 2))T"
            + "\(pad(parts.hour, 2)):\(pad(parts.minute, 2)):\(pad(parts.second, 2))"
    }

    static func utcText(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: date)
    }
}

// MARK: - Canonical JSON

/// Minimal JSON value with one fixed rendering (sorted keys, two-space indent, Swift's shortest round-trip
/// doubles) so snapshots are byte-identical on Darwin and Linux Foundation.
indirect enum PayloadJSON: Equatable {
    case null
    case bool(Bool)
    case integer(Int)
    case number(Double)
    case text(String)
    case array([PayloadJSON])
    case object([String: PayloadJSON])

    static func string(_ value: String?) -> PayloadJSON {
        value.map(PayloadJSON.text) ?? .null
    }

    static func int(_ value: Int?) -> PayloadJSON {
        value.map(PayloadJSON.integer) ?? .null
    }

    static func double(_ value: Double?) -> PayloadJSON {
        value.map(PayloadJSON.number) ?? .null
    }

    func canonicalText(indent: Int = 0) -> String {
        let inner = String(repeating: "  ", count: indent + 1)
        let outer = String(repeating: "  ", count: indent)
        switch self {
        case .null:
            return "null"
        case let .bool(value):
            return value ? "true" : "false"
        case let .integer(value):
            return String(value)
        case let .number(value):
            return value.isFinite ? String(describing: value) : Self.quoted(String(describing: value))
        case let .text(value):
            return Self.quoted(value)
        case let .array(values):
            guard !values.isEmpty else { return "[]" }
            let items = values.map { inner + $0.canonicalText(indent: indent + 1) }
            return "[\n" + items.joined(separator: ",\n") + "\n" + outer + "]"
        case let .object(fields):
            guard !fields.isEmpty else { return "{}" }
            let keys = fields.keys.sorted { Array($0.utf8).lexicographicallyPrecedes(Array($1.utf8)) }
            let items = keys.map { key in
                inner + Self.quoted(key) + ": " + (fields[key] ?? .null).canonicalText(indent: indent + 1)
            }
            return "{\n" + items.joined(separator: ",\n") + "\n" + outer + "}"
        }
    }

    private static func quoted(_ value: String) -> String {
        var result = "\""
        for scalar in value.unicodeScalars {
            switch scalar {
            case "\"": result += "\\\""
            case "\\": result += "\\\\"
            case "\n": result += "\\n"
            case "\r": result += "\\r"
            case "\t": result += "\\t"
            case _ where scalar.value < 0x20 || scalar.value == 0x7F:
                let hex = String(scalar.value, radix: 16)
                result += "\\u" + String(repeating: "0", count: 4 - hex.count) + hex
            default:
                result.unicodeScalars.append(scalar)
            }
        }
        return result + "\""
    }
}
