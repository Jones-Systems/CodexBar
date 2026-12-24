#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

public struct ClaudeStatusSnapshot: Sendable {
    public let sessionPercentLeft: Int?
    public let weeklyPercentLeft: Int?
    public let opusPercentLeft: Int?
    public let extraRateWindows: [NamedRateWindow]
    public let accountEmail: String?
    public let accountOrganization: String?
    public let loginMethod: String?
    public let primaryResetDescription: String?
    public let secondaryResetDescription: String?
    public let opusResetDescription: String?
    public let rawText: String
    /// The `Usage credits` spend line of the newest usage panel, when it renders one.
    public let providerCost: ProviderCostSnapshot?

    public init(
        sessionPercentLeft: Int?,
        weeklyPercentLeft: Int?,
        opusPercentLeft: Int?,
        accountEmail: String?,
        accountOrganization: String?,
        loginMethod: String?,
        primaryResetDescription: String?,
        secondaryResetDescription: String?,
        opusResetDescription: String?,
        rawText: String,
        extraRateWindows: [NamedRateWindow] = [],
        providerCost: ProviderCostSnapshot? = nil)
    {
        self.sessionPercentLeft = sessionPercentLeft
        self.weeklyPercentLeft = weeklyPercentLeft
        self.opusPercentLeft = opusPercentLeft
        self.extraRateWindows = extraRateWindows
        self.accountEmail = accountEmail
        self.accountOrganization = accountOrganization
        self.loginMethod = loginMethod
        self.primaryResetDescription = primaryResetDescription
        self.secondaryResetDescription = secondaryResetDescription
        self.opusResetDescription = opusResetDescription
        self.rawText = rawText
        self.providerCost = providerCost
    }
}

public struct ClaudeAccountIdentity: Sendable {
    public let accountEmail: String?
    public let accountOrganization: String?
    public let loginMethod: String?

    public init(accountEmail: String?, accountOrganization: String?, loginMethod: String?) {
        self.accountEmail = accountEmail
        self.accountOrganization = accountOrganization
        self.loginMethod = loginMethod
    }
}

public enum ClaudeStatusProbeError: LocalizedError, Sendable {
    case claudeNotInstalled
    case authenticationFailed(String)
    case parseFailed(String)
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .claudeNotInstalled:
            "Claude CLI is not installed or not on PATH."
        case let .authenticationFailed(message):
            message
        case let .parseFailed(msg):
            "Could not parse Claude usage: \(msg)"
        case .timedOut:
            "Claude usage probe timed out."
        }
    }
}

/// Runs `claude` inside a PTY, sends `/usage`, and parses the rendered text panel.
public struct ClaudeStatusProbe: Sendable {
    public static let subscriptionQuotaUnavailableDescription =
        "Claude CLI /usage returned a subscription notice without session quota data. " +
        "Local cost and token history remain available."

    public var claudeBinary: String = "claude"
    public var timeout: TimeInterval = 20.0
    public var keepCLISessionsAlive: Bool = false
    public var environment: [String: String] = ProcessInfo.processInfo.environment
    // Claude's interactive process binds account state at launch. Cross-refresh reuse is permitted only because the
    // session actor also requires the hashed config-root + active-account scope to match.
    static let accountScopedSessionReuseEnabled = true
    private static let log = CodexBarLog.logger(LogCategories.provider(.claude, scope: "probe"))
    #if DEBUG
    @TaskLocal static var dedicatedProbeDirectoryOverrideForTesting: URL?
    public typealias FetchOverride = @Sendable (String, TimeInterval, Bool) async throws -> ClaudeStatusSnapshot
    @TaskLocal static var fetchOverride: FetchOverride?

    struct CaptureTimingOverridesForTesting: Sendable {
        var usageSettleAfterStop: TimeInterval?
        var statusIdleTimeout: TimeInterval?
        var statusSettleAfterStop: TimeInterval?
    }

    @TaskLocal private static var captureTimingOverridesForTesting: CaptureTimingOverridesForTesting?
    #endif

    public init(
        claudeBinary: String = "claude",
        timeout: TimeInterval = 20.0,
        keepCLISessionsAlive: Bool = false,
        environment: [String: String] = ProcessInfo.processInfo.environment)
    {
        self.claudeBinary = claudeBinary
        self.timeout = timeout
        self.keepCLISessionsAlive = keepCLISessionsAlive
        self.environment = environment
    }

    #if DEBUG
    public static var currentFetchOverrideForTesting: FetchOverride? {
        self.fetchOverride
    }

    public static func withFetchOverrideForTesting<T>(
        _ override: FetchOverride?,
        operation: () async throws -> T) async rethrows -> T
    {
        try await self.$fetchOverride.withValue(override) {
            try await operation()
        }
    }

    public static func withFetchOverrideForTesting<T>(
        _ override: FetchOverride?,
        operation: () async -> T) async -> T
    {
        await self.$fetchOverride.withValue(override) {
            await operation()
        }
    }

    static func withCaptureTimingOverridesForTesting<T>(
        usageSettleAfterStop: TimeInterval? = nil,
        statusIdleTimeout: TimeInterval? = nil,
        statusSettleAfterStop: TimeInterval? = nil,
        operation: () async throws -> T) async rethrows -> T
    {
        let overrides = CaptureTimingOverridesForTesting(
            usageSettleAfterStop: usageSettleAfterStop,
            statusIdleTimeout: statusIdleTimeout,
            statusSettleAfterStop: statusSettleAfterStop)
        return try await self.$captureTimingOverridesForTesting.withValue(overrides) {
            try await operation()
        }
    }
    #endif

    public func fetch() async throws -> ClaudeStatusSnapshot {
        let resolved = Self.resolvedBinaryPath(binaryName: self.claudeBinary, environment: self.environment)
        guard let resolved, Self.isBinaryAvailable(resolved) else {
            throw ClaudeStatusProbeError.claudeNotInstalled
        }

        // Run commands sequentially through a shared Claude session to avoid warm-up churn.
        let timeout = self.timeout
        let keepAlive = Self.shouldKeepCLISessionAlive(requested: self.keepCLISessionsAlive)
        let accountScope = ClaudeAccountProfile.sessionScope(environment: self.environment)
        #if DEBUG
        if let override = Self.fetchOverride {
            return try await override(resolved, timeout, keepAlive)
        }
        #endif
        do {
            var usage = try await Self.capture(
                subcommand: "/usage",
                binary: resolved,
                accountScope: accountScope,
                timeout: timeout,
                environment: self.environment)
            if !Self.usageOutputLooksRelevant(usage) {
                Self.log.debug("Claude CLI /usage looked like startup output; retrying once")
                usage = try await Self.capture(
                    subcommand: "/usage",
                    binary: resolved,
                    accountScope: accountScope,
                    timeout: max(timeout, 14),
                    environment: self.environment)
            }
            // `/status` only enriches a valid usage snapshot with identity. Terminal usage errors and loading stalls
            // cannot be repaired by it, so fail now instead of paying for another interactive CLI round trip.
            try Self.validateUsageBeforeStatusProbe(usage)
            let status = try? await Self.capture(
                subcommand: "/status",
                binary: resolved,
                accountScope: accountScope,
                timeout: min(timeout, 12),
                environment: self.environment)
            let snap = try Self.parse(text: usage, statusText: status)

            Self.log.info("Claude CLI scrape ok", metadata: [
                "sessionPercentLeft": "\(snap.sessionPercentLeft ?? -1)",
                "weeklyPercentLeft": "\(snap.weeklyPercentLeft ?? -1)",
                "opusPercentLeft": "\(snap.opusPercentLeft ?? -1)",
            ])
            if !keepAlive {
                await Self.resetTransientCLISessionAndCleanupProbeArtifacts(environment: self.environment)
            }
            return snap
        } catch {
            if !keepAlive {
                await Self.resetTransientCLISessionAndCleanupProbeArtifacts(environment: self.environment)
            }
            throw error
        }
    }

    private static func resetTransientCLISessionAndCleanupProbeArtifacts(environment: [String: String]) async {
        await ClaudeCLISession.current.reset()
        let removed = ClaudeProbeSessionArtifactCleaner.cleanupProbeSessionArtifacts(environment: environment)
        guard !removed.isEmpty else { return }
        Self.log.debug("Claude probe session artifacts removed", metadata: ["count": "\(removed.count)"])
    }

    static func shouldKeepCLISessionAlive(requested: Bool) -> Bool {
        requested && self.accountScopedSessionReuseEnabled
    }
}

extension ClaudeStatusProbe {
    // MARK: - Parsing helpers

    private struct UsageWindow {
        enum Kind: Equatable {
            case session, allModels, opus, sonnetOnly, sonnet
            case scopedWeekly(String)
        }

        let kind: Kind
        let exactLabel: Bool
        let percentLeft: Int?
        let resetDescription: String?
    }

    /// Replays cursor-positioned redraws so unchanged cells survive; styling-only plain reports stay as plain text.
    private static func cleanCapture(_ text: String) -> String {
        ClaudeCLIScreen.render(text, preservePlainReports: true)
    }

    public static func parse(text: String, statusText: String? = nil) throws -> ClaudeStatusSnapshot {
        let clean = self.cleanCapture(text)
        let statusClean = statusText.map(self.cleanCapture)
        guard !clean.isEmpty else { throw ClaudeStatusProbeError.timedOut }

        let shouldDump = ProcessInfo.processInfo.environment["DEBUG_CLAUDE_DUMP"] == "1"

        if let usageError = self.extractUsageError(text: clean) {
            Self.dumpIfNeeded(
                enabled: shouldDump,
                reason: "usageError: \(usageError)",
                usage: clean,
                status: statusText)
            throw self.usageProbeError(message: usageError)
        }

        let usagePanelText = self.latestUsagePanel(in: clean)
        let windows = self.usageWindows(in: usagePanelText)
        if self.isUsageStillLoading(text: usagePanelText, windows: windows) {
            Self.dumpIfNeeded(
                enabled: shouldDump,
                reason: "usage still loading",
                usage: clean,
                status: statusText)
            throw ClaudeStatusProbeError.parseFailed("Claude CLI /usage is still loading usage data.")
        }

        let session = self.preferredWindow([.session], in: windows)
        let weekly = self.preferredWindow([.allModels], in: windows)
        let opus = self.preferredWindow([.opus, .sonnetOnly, .sonnet], in: windows)
        let extraRateWindows = self.extraRateWindows(from: windows, fallbackResetDescription: weekly?.resetDescription)
        let providerCost = ClaudeCLISpendCapParser.parse(usagePanelText)

        guard windows.contains(where: { $0.percentLeft != nil }) || providerCost != nil else {
            Self.dumpIfNeeded(
                enabled: shouldDump,
                reason: "missing session label",
                usage: clean,
                status: statusText)
            if shouldDump {
                let tail = usagePanelText.suffix(1800)
                let snippet = tail.isEmpty ? "(empty)" : String(tail)
                throw ClaudeStatusProbeError.parseFailed(
                    "Missing Current session.\n\n--- Clean usage tail ---\n\(snippet)")
            }
            throw ClaudeStatusProbeError.parseFailed("Missing Current session.")
        }

        let identity = Self.extractIdentity(usageText: clean, statusText: statusClean)
        return ClaudeStatusSnapshot(
            sessionPercentLeft: session?.percentLeft,
            weeklyPercentLeft: weekly?.percentLeft,
            opusPercentLeft: opus?.percentLeft,
            accountEmail: identity.accountEmail,
            accountOrganization: identity.accountOrganization,
            loginMethod: identity.loginMethod,
            primaryResetDescription: session?.resetDescription,
            secondaryResetDescription: weekly?.resetDescription,
            opusResetDescription: opus?.resetDescription,
            rawText: text + (statusText ?? ""),
            extraRateWindows: extraRateWindows,
            providerCost: providerCost)
    }

    public static func parseIdentity(usageText: String?, statusText: String?) -> ClaudeAccountIdentity {
        let usageClean = usageText.map(self.cleanCapture) ?? ""
        let statusClean = statusText.map(self.cleanCapture)
        return self.extractIdentity(usageText: usageClean, statusText: statusClean)
    }

    public static func fetchIdentity(
        timeout: TimeInterval = 12.0,
        environment: [String: String] = ProcessInfo.processInfo.environment) async throws -> ClaudeAccountIdentity
    {
        let resolved = self.resolvedBinaryPath(binaryName: "claude", environment: environment)
        guard let resolved, self.isBinaryAvailable(resolved) else {
            throw ClaudeStatusProbeError.claudeNotInstalled
        }
        let statusText = try await Self.capture(
            subcommand: "/status",
            binary: resolved,
            accountScope: ClaudeAccountProfile.sessionScope(environment: environment),
            timeout: timeout,
            environment: environment)
        return Self.parseIdentity(usageText: nil, statusText: statusText)
    }

    public static func touchOAuthAuthPath(
        timeout: TimeInterval = 8,
        environment: [String: String] = ProcessInfo.processInfo.environment) async throws
    {
        let resolved = self.resolvedBinaryPath(binaryName: "claude", environment: environment)
        guard let resolved, self.isBinaryAvailable(resolved) else {
            throw ClaudeStatusProbeError.claudeNotInstalled
        }
        do {
            // Use a more robust capture configuration than the standard `/status` scrape:
            // - Avoid the short idle-timeout which can terminate the session while CLI auth checks are still running.
            // - We intentionally do not parse output here; success is "the command ran without timing out".
            _ = try await ClaudeCLISession.current.capture(
                subcommand: "/status",
                binary: resolved,
                accountScope: ClaudeAccountProfile.sessionScope(environment: environment),
                timeout: timeout,
                environment: environment,
                idleTimeout: nil,
                stopOnSubstrings: [],
                settleAfterStop: 0.8,
                sendEnterEvery: 0.8)
            await ClaudeCLISession.current.reset()
        } catch {
            await ClaudeCLISession.current.reset()
            throw error
        }
    }

    public static func isClaudeBinaryAvailable(
        environment: [String: String] = ProcessInfo.processInfo.environment) -> Bool
    {
        let resolved = self.resolvedBinaryPath(binaryName: "claude", environment: environment)
        return self.isBinaryAvailable(resolved)
    }

    private static func usageWindows(in text: String) -> [UsageWindow] {
        let lines = text.components(separatedBy: .newlines)
        let normalized = lines.map(self.normalizedForLabelSearch)
        let labels = lines.indices.map { self.windowLabel(line: lines[$0], normalized: normalized[$0]) }
        return lines.indices.compactMap { index in
            guard let label = labels[index] else { return nil }
            var percentLeft: Int?
            var resetDescription: String?
            // Even a repeat of the same heading starts a new row. Stop before it so partial
            // redraws cannot supply a reset for a percentage captured in a different row.
            let percentLimit = if case .scopedWeekly = label.kind { 14 } else { 12 }
            for offset in lines[index...].prefix(14).indices {
                let heading = normalized[offset]
                if offset != index,
                   labels[offset] != nil || heading.hasPrefix("current") || heading.hasPrefix("extrausage")
                   || ClaudeCLISpendCapParser.isHeader(lines[offset])
                {
                    break
                }
                if percentLeft == nil, offset - index < percentLimit {
                    percentLeft = self.percentFromLine(lines[offset])
                }
                if resetDescription == nil {
                    resetDescription = self.resetFromLine(lines[offset])
                }
            }
            return UsageWindow(
                kind: label.kind,
                exactLabel: label.exact,
                percentLeft: percentLeft,
                resetDescription: resetDescription)
        }
    }

    private static func windowLabel(line: String, normalized: String) -> (kind: UsageWindow.Kind, exact: Bool)? {
        if self.isCurrentSessionLabel(normalizedLine: normalized, allowFuzzy: false) { return (.session, true) }
        if self.isCurrentSessionLabel(normalizedLine: normalized, allowFuzzy: true) { return (.session, false) }
        guard normalized.hasPrefix("currentweek"), let model = self.weeklyModelName(from: line) else { return nil }
        let normalizedModel = self.normalizedForLabelSearch(model)
        guard !normalizedModel.isEmpty else { return nil }
        if self.isAllModelsWeeklyModel(normalizedModel) { return (.allModels, normalizedModel == "allmodels") }
        return switch normalizedModel {
        case "opus": (.opus, true)
        case "sonnetonly": (.sonnetOnly, true)
        case "sonnet": (.sonnet, true)
        default: (.scopedWeekly(model), true)
        }
    }

    private static func preferredWindow(_ kinds: [UsageWindow.Kind], in windows: [UsageWindow]) -> UsageWindow? {
        var resetOnly: UsageWindow?
        for kind in kinds {
            let candidates = windows.filter { $0.kind == kind }
            let withQuota = candidates.filter { $0.percentLeft != nil }
            // Prefer clean labels over damaged copies and preserve the caller's legacy model priority.
            if let best = withQuota.first(where: \.exactLabel) ?? withQuota.first { return best }
            let withReset = candidates.filter { $0.resetDescription != nil }
            resetOnly = resetOnly ?? withReset.first(where: \.exactLabel) ?? withReset.first
        }
        return resetOnly
    }

    private static func usageOutputLooksRelevant(_ text: String) -> Bool {
        self.usageTextLooksRelevant(self.cleanCapture(text))
    }

    private static func usageTextLooksRelevant(_ clean: String) -> Bool {
        let normalized = clean.lowercased().filter { !$0.isWhitespace }
        return normalized.contains("currentsession")
            || normalized.contains("currentweek")
            || normalized.contains("loadingusage")
            || normalized.contains("failedtoloadusagedata")
            || self.usageCaptureHasSubscriptionNotice(normalized)
            || self.usageCaptureHasCreditsValue(normalized)
            || clean.components(separatedBy: .newlines).contains {
                self.isCurrentSessionLabel(normalizedLine: self.normalizedForLabelSearch($0), allowFuzzy: true)
            }
    }

    private static func validateUsageBeforeStatusProbe(_ text: String) throws {
        let clean = self.cleanCapture(text)
        if let usageError = self.extractUsageError(text: clean) {
            throw self.usageProbeError(message: usageError)
        }

        let panel = self.latestUsagePanel(in: clean)
        if self.hasLoadingMarker(panel), self.isUsageStillLoading(text: panel, windows: self.usageWindows(in: panel)) {
            throw ClaudeStatusProbeError.parseFailed("Claude CLI /usage is still loading usage data.")
        }
    }

    private static func extraRateWindows(from windows: [UsageWindow], fallbackResetDescription: String?)
        -> [NamedRateWindow]
    {
        var order: [String] = []
        var scopedByModel: [String: NamedRateWindow] = [:]
        for usage in windows {
            guard case let .scopedWeekly(model) = usage.kind, let percentLeft = usage.percentLeft else { continue }
            let normalizedModel = self.normalizedForLabelSearch(model)
            let usedPercent = max(0, min(100, 100 - Double(percentLeft)))
            let modelTitle = normalizedModel.hasSuffix("only")
                ? model
                : "\(model) only"
            let resetDescription = usage.resetDescription ?? fallbackResetDescription
            if scopedByModel[normalizedModel] == nil { order.append(normalizedModel) }
            scopedByModel[normalizedModel] = NamedRateWindow(
                id: "claude-weekly-scoped-\(self.slug(model))",
                title: modelTitle,
                window: RateWindow(
                    usedPercent: usedPercent,
                    windowMinutes: 7 * 24 * 60,
                    resetsAt: self.parseResetDate(
                        from: resetDescription,
                        expectedWindow: 7 * 24 * 60 * 60),
                    resetDescription: resetDescription))
        }
        return order.compactMap { scopedByModel[$0] }
    }

    private static func slug(_ value: String) -> String {
        var result = ""
        var lastWasDash = false
        for scalar in value.lowercased().unicodeScalars {
            if CharacterSet.alphanumerics.contains(scalar) {
                result.unicodeScalars.append(scalar)
                lastWasDash = false
            } else if !lastWasDash {
                result.append("-")
                lastWasDash = true
            }
        }
        return result.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
    }

    private static let posixLocale = Locale(identifier: "en_US_POSIX")
    private static func makeRegex(
        _ pattern: String,
        _ options: NSRegularExpression.Options = []) -> NSRegularExpression?
    {
        try? NSRegularExpression(pattern: pattern, options: options)
    }

    private static func ciRegex(_ pattern: String) -> NSRegularExpression? {
        self.makeRegex(pattern, [.caseInsensitive])
    }

    private static let percentRegex = Self.ciRegex(#"(?<![0-9.,])([0-9]{1,3}(?:\.[0-9]+)?)\p{Zs}*%"#)
    private static let emailRegexes = [
        #"(?i)Account:\s+([^\s@]+@[^\s@]+)"#,
        #"(?i)Email:\s+([^\s@]+@[^\s@]+)"#,
    ].compactMap(Self.ciRegex)
    private static let looseEmailRegexes = [
        #"(?i)Account:\s+(\S+)"#,
        #"(?i)Email:\s+(\S+)"#,
    ].compactMap(Self.ciRegex)
    private static let bareEmailRegex = Self.ciRegex(#"(?i)[A-Z0-9._%+-]+@[A-Z0-9.-]+\.[A-Z]{2,}"#)
    private static let orgRegexes = [
        #"(?i)Org:\s*(.+)"#,
        #"(?i)Organization:\s*(.+)"#,
    ].compactMap(Self.ciRegex)
    private static let trustFolderRegex = Self.ciRegex(
        #"Do you trust the files in this folder\?\s*(?:\r?\n)+\s*([^\r\n]+)"#)
    private static let usageFailureLineRegex = Self.ciRegex(#"failed\s*to\s*load\s*usage\s*data[^\r\n]*"#)
    private static let usageHeaderRegex = Self.ciRegex(
        #"settings[ \t]*:?[ \t]*status[ \t]*config[ \t]*usage|settings[ \t]*:[^\r\n]*\busage\b"#)
    private static let weeklyModelNameRegex = Self.ciRegex(#"current\s*week\s*\(([^)]+)\)"#)
    private static let resetFromLineRegex = Self.makeRegex(
        #"(?i)\bresets?(?=\b|\d|in\s*\d|"#
            + #"(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec|mon|tue|wed|thu|fri|sat|sun)\s*\d)"#)
    private static let allResetsRegex = Self.ciRegex(#"\bResets?\b[^\r\n]*"#)
    private static let cleanResetMissingAtRegex = Self.ciRegex(#"\b([A-Za-z]{3}\s+\d{1,2})\s+t\s+(\d)"#)
    private static let resetRelativeHoursRegex = Self.ciRegex(#"^in\s*(\d+)\s*h$"#)
    private static let resetPrefixRegex = Self.ciRegex(#"^resets?:?\s*"#)
    private static let resetMonthDigitGlueRegex = Self.ciRegex(#"\b([A-Za-z]{3})(\d)"#)
    private static let resetCommaDigitGlueRegex = Self.makeRegex(#",(\d)"#)
    private static let resetDigitAtDigitRegex = Self.ciRegex(#"(\d)at(?=\d)"#)
    private static let resetDotMinuteRegex = Self.makeRegex(#"(?<=\d)\.(\d{2})\b"#)
    private static let resetWhitespaceRegex = Self.makeRegex(#"\s+"#)
    private static let resetTimeZoneRegex = Self.makeRegex(#"\(([^)]+)\)"#)
    private static let explicitLoginMethodRegex = Self.ciRegex(#"(?i)login\s+method:\s*(.+)"#)
    private static let planNameRegex = Self.makeRegex(#"(?i)(claude[ \t]+[a-z0-9][a-z0-9 \t._-]{0,24})"#)
    private static let usageErrorJSONRegex = Self.makeRegex(
        #"Failed\s*to\s*load\s*usage\s*data:\s*(\{.*\})"#,
        [.dotMatchesLineSeparators])
    private static let usageCapturePercentRegex = Self.makeRegex(#"[0-9]{1,3}(?:\.[0-9]+)?%"#)
    private static let usageCaptureCreditsRegex = Self.makeRegex(#"\$[0-9][0-9,.]*/\$[0-9][0-9,.]*spent"#)

    private static func percentFromLine(_ line: String) -> Int? {
        if self.isLikelyStatusContextLine(line) {
            return nil
        }

        // Allow optional Unicode whitespace before % to handle CLI formatting changes. The lookbehind reads only a
        // complete number, never the `050` of `1050%` or the `5` of `1,5%`.
        guard line.contains("%"), let regex = percentRegex else { return nil }
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        guard let match = regex.firstMatch(in: line, options: [], range: range),
              match.numberOfRanges >= 2,
              let valRange = Range(match.range(at: 1), in: line)
        else { return nil }
        let rawVal = Double(line[valRange]) ?? 0
        let clamped = max(0, min(100, rawVal))
        let lower = line.lowercased()
        let usedKeywords = ["used", "spent", "consumed"]
        let remainingKeywords = ["left", "remaining", "available"]
        if usedKeywords.contains(where: lower.contains) {
            return Int(max(0, min(100, 100 - clamped)).rounded())
        }
        if remainingKeywords.contains(where: lower.contains) {
            return Int(clamped.rounded())
        }
        return nil
    }

    private static func isLikelyStatusContextLine(_ line: String) -> Bool {
        guard line.contains("|") else { return false }
        let lower = line.lowercased()
        let modelTokens = ["opus", "sonnet", "haiku", "default"]
        return modelTokens.contains(where: lower.contains)
    }

    private static func extractFirst(regex: NSRegularExpression?, text: String) -> String? {
        guard let regex, !text.isEmpty else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges >= 2,
              let r = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[r]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func replacingMatches(
        _ regex: NSRegularExpression?,
        in text: String,
        with template: String) -> String
    {
        guard let regex else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }

    private static func extractIdentity(usageText rawUsageText: String, statusText: String?) -> ClaudeAccountIdentity {
        let usageText = self.removingUsageInsights(from: rawUsageText)
        let email = Self.emailRegexes
            .compactMap { self.extractFirst(regex: $0, text: usageText) }
            .first
            ?? Self.emailRegexes
            .compactMap { self.extractFirst(regex: $0, text: statusText ?? "") }
            .first
            ?? Self.looseEmailRegexes
            .compactMap { self.extractFirst(regex: $0, text: usageText) }
            .first
            ?? Self.looseEmailRegexes
            .compactMap { self.extractFirst(regex: $0, text: statusText ?? "") }
            .first
            ?? self.extractFirst(regex: Self.bareEmailRegex, text: usageText)
            ?? self.extractFirst(regex: Self.bareEmailRegex, text: statusText ?? "")
        let orgRaw = Self.orgRegexes
            .compactMap { self.extractFirst(regex: $0, text: usageText) }
            .first
            ?? Self.orgRegexes
            .compactMap { self.extractFirst(regex: $0, text: statusText ?? "") }
            .first
        let org: String? = {
            guard let orgText = orgRaw?.trimmingCharacters(in: .whitespacesAndNewlines), !orgText.isEmpty else {
                return nil
            }
            // Suppress org if it’s just the email prefix (common in CLI panels).
            if let email, orgText.lowercased().hasPrefix(email.lowercased()) {
                return nil
            }
            return orgText
        }()
        // Prefer explicit login method from /status, then fall back to /usage header heuristics.
        let login = self.extractLoginMethod(text: statusText ?? "") ?? self.extractLoginMethod(text: usageText)
        return ClaudeAccountIdentity(accountEmail: email, accountOrganization: org, loginMethod: login)
    }

    /// Drops `/usage`'s "What's contributing to your usage?" insights lists. Their skill, subagent and MCP server rows
    /// (such as "Claude Browser 3%") are not account identity or plan names. A section ends at the next quota label,
    /// `Usage credits` block or Settings header.
    private static func removingUsageInsights(from text: String) -> String {
        var inInsights = false
        let kept = text.components(separatedBy: .newlines).filter { line in
            let normalized = self.normalizedForLabelSearch(line)
            if normalized.hasPrefix("whatscontributingtoyour") {
                inInsights = true
            } else if normalized.hasPrefix("current") || ClaudeCLISpendCapParser.isHeader(line)
                || self.isUsageNavigationHeader(line)
            {
                inInsights = false
            }
            return !inInsights
        }
        return kept.joined(separator: "\n")
    }

    private static func extractUsageError(text: String) -> String? {
        if let jsonHint = self.extractUsageErrorJSON(text: text) {
            return jsonHint
        }

        let lower = text.lowercased()
        let compact = lower.filter { !$0.isWhitespace }
        if lower.contains("do you trust the files in this folder?"), !lower.contains("current session") {
            let folder = self.extractFirst(regex: Self.trustFolderRegex, text: text)
            let folderHint = folder.flatMap { value in
                let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed.isEmpty ? nil : trimmed
            }
            if let folderHint {
                return """
                Claude CLI is waiting for a folder trust prompt (\(folderHint)). CodexBar tries to auto-accept this, \
                but if it keeps appearing run: `cd "\(folderHint)" && claude` and choose “Yes, proceed”, then retry.
                """
            }
            return """
            Claude CLI is waiting for a folder trust prompt. CodexBar tries to auto-accept this, but if it keeps \
            appearing open `claude` once, choose “Yes, proceed”, then retry.
            """
        }
        let failureLine = self.usageFailureLine(text: text)?.lowercased() ?? ""
        if failureLine.contains("token_expired") || failureLine.contains("token has expired") {
            return "Claude CLI token expired. Run `claude login` to refresh."
        }
        if failureLine.contains("authentication_error") {
            return "Claude CLI authentication error. Run `claude login`."
        }
        let compactFailureLine = failureLine.filter { !$0.isWhitespace }
        if failureLine.contains("rate_limit_error")
            || failureLine.contains("rate limited")
            || compactFailureLine.contains("ratelimited")
        {
            return "Claude CLI usage endpoint is rate limited right now. Please try again later."
        }
        if self.isSubscriptionNoticeOnly(text: text) {
            return self.subscriptionQuotaUnavailableDescription
        }
        if lower.contains("failed to load usage data") {
            return "Claude CLI could not load usage data. Open the CLI and retry `/usage`."
        }
        if compact.contains("failedtoloadusagedata") {
            return "Claude CLI could not load usage data. Open the CLI and retry `/usage`."
        }
        return nil
    }

    private static func usageFailureLine(text: String) -> String? {
        guard let regex = usageFailureLineRegex else { return nil }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.matches(in: text, range: range).last,
              let matchRange = Range(match.range, in: text)
        else { return nil }
        return String(text[matchRange])
    }

    private static func usageProbeError(message: String) -> ClaudeStatusProbeError {
        let lower = message.lowercased()
        let authenticationMarkers = [
            "authentication_error",
            "permission_error",
            "token_expired",
            "token expired",
            "token has expired",
            "oauth account information not found",
            "does not have access to claude code",
            "run /login",
            "run `claude login`",
            "run claude login",
            "api error: 401",
            "api error: 403",
            "forbidden",
            "invalid api key",
            "invalid_api_key",
            "invalid credential",
            "not authenticated",
            "not authorized",
            "token revoked",
            "unauthorized",
        ]
        if authenticationMarkers.contains(where: { lower.contains($0) }) {
            return .authenticationFailed(message)
        }
        return .parseFailed(message)
    }

    private static func hasLoadingMarker(_ text: String) -> Bool {
        text.lowercased().filter { !$0.isWhitespace }.contains("loadingusage")
    }

    private static func isUsageStillLoading(text: String, windows: [UsageWindow]) -> Bool {
        self.hasLoadingMarker(text) && !windows.contains { $0.percentLeft != nil }
    }

    /// Returns true when the text contains only a subscription notice with no session/weekly quota data.
    /// CLI 2.1+ can return "You are currently using your subscription to power your Claude Code usage"
    /// which lacks the "Current session" / "Current week" labels and percentage values needed for quota display.
    /// A PTY capture may contain both an intermediate "Loading usage data…" panel and the final subscription
    /// notice; `loadingusage` is not treated as quota data in this check so mixed captures surface correctly.
    private static func isSubscriptionNoticeOnly(text: String) -> Bool {
        let normalized = text.lowercased().filter { !$0.isWhitespace }
        guard normalized.contains("currentlyusingyoursubscription") else { return false }
        guard normalized.contains("claudecodeusage") else { return false }
        // Only real session/week labels and actual percentage values count as quota data.
        // `loadingusage` is not quota data — a mixed loading+subscription PTY capture should
        // surface the subscription error, not a still-loading stall.
        let hasQuotaData = normalized.contains("currentsession") || normalized.contains("currentweek")
            || normalized.contains("%used") || normalized.contains("%left") || normalized.contains("%remaining")
            || normalized.contains("%available")
        return !hasQuotaData
    }

    public static func isSubscriptionQuotaUnavailableDescription(_ text: String?) -> Bool {
        text?.localizedCaseInsensitiveContains("subscription notice without session quota data") == true
    }

    /// Isolates the newest rendered usage panel. `/status` draws the same Settings navigation header, so each header
    /// bounds one screen and the newest screen that is actually a usage panel wins: neither a trailing status screen
    /// nor an older quota frame can stand in for it. Headerless stdout keeps the whole capture.
    private static func latestUsagePanel(in text: String) -> String {
        let lines = text.components(separatedBy: .newlines)
        let headers = lines.indices.filter { self.isUsageNavigationHeader(lines[$0]) }
        for (offset, start) in headers.enumerated().reversed() {
            let end = offset + 1 < headers.count ? headers[offset + 1] : lines.endIndex
            let panel = lines[start..<end].joined(separator: "\n")
            if self.isUsagePanel(panel) { return panel }
        }
        return text
    }

    private static func isUsageNavigationHeader(_ line: String) -> Bool {
        let normalized = self.normalizedForLabelSearch(line)
        guard normalized.contains("settings"), normalized.contains("usage") else { return false }
        if normalized.hasPrefix("settings") { return true }
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        return self.usageHeaderRegex?.firstMatch(in: line, options: [], range: range) != nil
    }

    /// A usage screen renders quota rows, a usage credits block, or one of `/usage`'s own loading, empty, failure or
    /// subscription states. Bare percentages do not qualify: `/status` can show a context meter.
    private static func isUsagePanel(_ panel: String) -> Bool {
        if self.usageTextLooksRelevant(panel) { return true }
        return panel.components(separatedBy: .newlines).contains { line in
            let normalized = self.normalizedForLabelSearch(line)
            return normalized.hasPrefix("extrausage")
                || normalized.contains("nousagedata")
                || ClaudeCLISpendCapParser.isHeader(line)
        }
    }

    private static func isCurrentSessionLabel(normalizedLine: String, allowFuzzy: Bool) -> Bool {
        let label = "currentsession"
        guard allowFuzzy else { return normalizedLine.contains(label) }
        guard !normalizedLine.contains("week") else { return false }
        if normalizedLine == "session" { return true }

        // A percentage on the heading line starts with a digit after normalization.
        let alphaPrefix = String(normalizedLine.prefix { $0.isLetter })
        return [normalizedLine, alphaPrefix].contains {
            abs($0.count - label.count) <= 2 && self.editDistance($0, label) <= 2
        }
    }

    private static func weeklyModelName(from line: String) -> String? {
        guard line.contains("("), let regex = weeklyModelNameRegex else { return nil }
        let range = NSRange(line.startIndex..<line.endIndex, in: line)
        guard let match = regex.firstMatch(in: line, options: [], range: range),
              match.numberOfRanges >= 2,
              let modelRange = Range(match.range(at: 1), in: line)
        else { return nil }
        return String(line[modelRange]).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Recognizes the "all models" weekly bucket even when the TUI capture dropped or duplicated a
    /// character (e.g. "all modls"). Claude renders `/usage` as a redrawing TUI, so the same
    /// "Current week (all models)" line can be captured mid-repaint; without tolerant matching that
    /// garbled copy escapes the all-models filter and is surfaced as a bogus second weekly row
    /// ("all modls only") beside the real Weekly limit. Genuine model-scoped names (Opus, Sonnet,
    /// Fable, …) are far outside this edit-distance window.
    private static func isAllModelsWeeklyModel(_ normalizedModel: String) -> Bool {
        normalizedModel == "allmodels" || self.editDistance(normalizedModel, "allmodels") <= 2
    }

    /// Levenshtein distance. Inputs here are short normalized labels, so the naive
    /// single-row implementation is more than fast enough.
    private static func editDistance(_ lhs: String, _ rhs: String) -> Int {
        let a = Array(lhs.unicodeScalars)
        let b = Array(rhs.unicodeScalars)
        if a.isEmpty {
            return b.count
        }
        if b.isEmpty {
            return a.count
        }
        var row = Array(0...b.count)
        for i in 1...a.count {
            var previousDiagonal = row[0]
            row[0] = i
            for j in 1...b.count {
                let deletion = row[j] + 1
                let insertion = row[j - 1] + 1
                let substitution = previousDiagonal + (a[i - 1] == b[j - 1] ? 0 : 1)
                previousDiagonal = row[j]
                row[j] = Swift.min(deletion, insertion, substitution)
            }
        }
        return row[b.count]
    }

    private static func resetFromLine(_ line: String) -> String? {
        guard let regex = resetFromLineRegex else { return nil }
        let nsRange = NSRange(line.startIndex..<line.endIndex, in: line)
        guard let match = regex.firstMatch(in: line, options: [], range: nsRange),
              let range = Range(match.range, in: line)
        else { return nil }
        let raw = String(line[range.lowerBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        return self.cleanResetLine(raw)
    }

    private static func normalizedForLabelSearch(_ text: String) -> String {
        String(text.lowercased().unicodeScalars.filter(CharacterSet.alphanumerics.contains))
    }

    /// Capture all "Reset"/"Resets" strings to surface in the menu.
    private static func allResets(_ text: String) -> [String] {
        guard let regex = allResetsRegex else { return [] }
        let nsrange = NSRange(text.startIndex..<text.endIndex, in: text)
        var results: [String] = []
        regex.enumerateMatches(in: text, options: [], range: nsrange) { match, _, _ in
            guard let match,
                  let r = Range(match.range(at: 0), in: text) else { return }
            let raw = String(text[r]).trimmingCharacters(in: .whitespacesAndNewlines)
            results.append(self.cleanResetLine(raw))
        }
        return results
    }

    private static func cleanResetLine(_ raw: String) -> String {
        // TTY capture sometimes appends a stray ")" at line ends; trim it to keep snapshots stable.
        // A bordered panel row also ends in padding and the card's right border (`│`); drop both.
        var cleaned = TextParsing.textBeforeBoxBorder(raw)
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: " )"))
        cleaned = self.replacingMatches(Self.cleanResetMissingAtRegex, in: cleaned, with: "$1 at $2")
        let openCount = cleaned.count(where: { $0 == "(" })
        let closeCount = cleaned.count(where: { $0 == ")" })
        if openCount > closeCount {
            cleaned.append(")")
        }
        return cleaned
    }

    /// Parses explicit-year resets at their stated occurrence; recurring forms resolve forward in any explicit
    /// timezone.
    public static func parseResetDate(from text: String?, now: Date = .init()) -> Date? {
        self.parseResetDate(from: text, now: now, expectedWindow: nil)
    }

    /// Quota surfaces may accept a recently stale occurrence when the next occurrence cannot belong to that window.
    package static func parseResetDate(
        from text: String?,
        now: Date = .init(),
        expectedWindow: TimeInterval?) -> Date?
    {
        guard let normalized = self.normalizeResetInput(text) else { return nil }
        let (raw, timeZone) = normalized
        if raw.first == "i" || raw.first == "I",
           let value = self.extractFirst(regex: Self.resetRelativeHoursRegex, text: raw),
           let hours = Int(value)
        {
            return now.addingTimeInterval(Double(hours) * 3600)
        }

        guard let firstByte = raw.utf8.first else { return nil }
        let startsWithLetter = (0x41...0x5A).contains(firstByte) || (0x61...0x7A).contains(firstByte)
        let startsWithDigit = (0x30...0x39).contains(firstByte)
        guard startsWithLetter || startsWithDigit else { return nil }

        let targetTimeZone = timeZone ?? TimeZone.current
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = targetTimeZone
        // Parse yearless Feb 29 independently of the current year, then resolve validated calendar occurrences.
        let defaultDate = calendar.date(from: DateComponents(year: 2000, month: 1, day: 1))

        if startsWithLetter {
            return self.parseResetDateWithMonth(
                raw,
                now: now,
                expectedWindow: expectedWindow,
                calendar: calendar,
                defaultDate: defaultDate)
        }
        let hasMinutes = self.hasMinuteSeparator(raw)
        let formats = hasMinutes ? Self.resetTimeWithMinutes : Self.resetTimeHourOnly
        guard let time = self.parseDate(raw, formats: formats, timeZone: targetTimeZone, defaultDate: defaultDate)
        else { return nil }
        let comps = calendar.dateComponents(hasMinutes ? [.hour, .minute] : [.hour], from: time)
        return self.resolveOccurrence(
            self.dailyOccurrences(for: comps, now: now, calendar: calendar),
            now: now,
            expectedWindow: expectedWindow)
    }

    private static func parseResetDateWithMonth(
        _ raw: String,
        now: Date,
        expectedWindow: TimeInterval?,
        calendar: Calendar,
        defaultDate: Date?) -> Date?
    {
        let tz = calendar.timeZone
        let hasMinutes = self.hasMinuteSeparator(raw)
        if self.hasFourConsecutiveASCIIDigits(raw) {
            let formats = hasMinutes
                ? Self.resetDateTimeWithExplicitYearWithMinutes
                : Self.resetDateTimeWithExplicitYearHourOnly
            if let date = self.parseDate(raw, formats: formats, timeZone: tz, defaultDate: defaultDate) {
                return self.resolveOccurrence(
                    self.explicitOccurrences(for: date, calendar: calendar),
                    now: now,
                    expectedWindow: expectedWindow)
            }
        }
        let formats = hasMinutes ? Self.resetDateTimeWithMinutes : Self.resetDateTimeHourOnly
        guard let date = self.parseDate(raw, formats: formats, timeZone: tz, defaultDate: defaultDate) else {
            return nil
        }
        let comps = calendar.dateComponents(
            hasMinutes ? [.month, .day, .hour, .minute] : [.month, .day, .hour],
            from: date)
        return self.resolveOccurrence(
            self.yearlyOccurrences(for: comps, now: now, calendar: calendar),
            now: now,
            expectedWindow: expectedWindow)
    }

    private static func explicitOccurrences(for date: Date, calendar: Calendar) -> [Date] {
        let components = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        guard let year = components.year,
              let month = components.month,
              let day = components.day,
              let hour = components.hour,
              let minute = components.minute
        else { return [] }
        return self.exactLocalOccurrences(
            DateComponents(
                timeZone: calendar.timeZone,
                year: year,
                month: month,
                day: day,
                hour: hour,
                minute: minute,
                second: 0),
            calendar: calendar)
    }

    private static func resolveOccurrence(
        _ candidates: [Date],
        now: Date,
        expectedWindow: TimeInterval?) -> Date?
    {
        let sortedCandidates = candidates.sorted()
        guard let future = sortedCandidates.first(where: { $0 >= now }) else { return sortedCandidates.last }
        guard let expectedWindow else { return future }

        let horizon = max(0, expectedWindow)
        let past = sortedCandidates.last(where: { $0 < now })
        let pastIsPlausible = past.map { now.timeIntervalSince($0) <= horizon } ?? false
        let futureIsPlausible = future.timeIntervalSince(now) <= horizon
        return pastIsPlausible && !futureIsPlausible ? past : future
    }

    private static func yearlyOccurrences(
        for components: DateComponents,
        now: Date,
        calendar: Calendar) -> [Date]
    {
        guard let month = components.month,
              let day = components.day,
              let hour = components.hour
        else { return [] }
        let currentYear = calendar.component(.year, from: now)
        // Eight years covers the Gregorian century gap between leap days (for example, 2096 to 2104).
        return ((currentYear - 8)...(currentYear + 8)).flatMap { year in
            self.exactLocalOccurrences(
                DateComponents(
                    timeZone: calendar.timeZone,
                    year: year,
                    month: month,
                    day: day,
                    hour: hour,
                    minute: components.minute ?? 0,
                    second: 0),
                calendar: calendar)
        }
    }

    private static func dailyOccurrences(
        for components: DateComponents,
        now: Date,
        calendar: Calendar) -> [Date]
    {
        guard let hour = components.hour else { return [] }
        let startOfToday = calendar.startOfDay(for: now)
        return (-1...1).flatMap { offset -> [Date] in
            guard let day = calendar.date(byAdding: .day, value: offset, to: startOfToday) else { return [] }
            let dayComponents = calendar.dateComponents([.year, .month, .day], from: day)
            guard let year = dayComponents.year,
                  let month = dayComponents.month,
                  let dayOfMonth = dayComponents.day
            else { return [] }
            return self.exactLocalOccurrences(
                DateComponents(
                    timeZone: calendar.timeZone,
                    year: year,
                    month: month,
                    day: dayOfMonth,
                    hour: hour,
                    minute: components.minute ?? 0,
                    second: 0),
                calendar: calendar)
        }
    }

    /// Returns both instants when a local wall time repeats during a daylight-saving transition.
    private static func exactLocalOccurrences(
        _ target: DateComponents,
        calendar: Calendar) -> [Date]
    {
        guard let year = target.year,
              let month = target.month,
              let day = target.day,
              let hour = target.hour,
              let minute = target.minute
        else { return [] }
        guard let firstApproximation = calendar.date(from: target) else { return [] }
        let approximationComponents = calendar.dateComponents(
            [.year, .month, .day, .hour, .minute, .second],
            from: firstApproximation)
        guard approximationComponents.year == year,
              approximationComponents.month == month,
              approximationComponents.day == day,
              approximationComponents.hour == hour,
              approximationComponents.minute == minute,
              approximationComponents.second == 0
        else { return [] }
        let startOfDay = calendar.startOfDay(for: firstApproximation)
        guard let searchStart = calendar.date(byAdding: .second, value: -1, to: startOfDay) else { return [] }

        var results: [Date] = []
        for policy in [Calendar.RepeatedTimePolicy.first, .last] {
            guard let date = calendar.nextDate(
                after: searchStart,
                matching: target,
                matchingPolicy: .strict,
                repeatedTimePolicy: policy,
                direction: .forward)
            else { continue }
            let resolved = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            guard resolved.year == year,
                  resolved.month == month,
                  resolved.day == day,
                  resolved.hour == hour,
                  resolved.minute == minute,
                  resolved.second == 0,
                  !results.contains(date)
            else { continue }
            results.append(date)
        }
        return results
    }

    private static let resetTimeWithMinutes = ["h:mma", "h:mm a", "HH:mm", "H:mm"]
    private static let resetTimeHourOnly = ["ha", "h a"]

    private static let resetDateTimeWithExplicitYearWithMinutes = [
        "MMM d, yyyy, h:mma", "MMM d, yyyy, h:mm a", "MMM d, yyyy, HH:mm",
        "MMM d, yyyy h:mma", "MMM d, yyyy h:mm a", "MMM d, yyyy HH:mm",
        "MMM d yyyy h:mma", "MMM d yyyy h:mm a", "MMM d yyyy HH:mm",
    ]

    private static let resetDateTimeWithExplicitYearHourOnly = [
        "MMM d, yyyy, ha", "MMM d, yyyy, h a", "MMM d, yyyy, HH",
        "MMM d, yyyy ha", "MMM d, yyyy h a", "MMM d, yyyy HH",
        "MMM d yyyy ha", "MMM d yyyy h a", "MMM d yyyy HH",
    ]

    private static let resetDateTimeWithMinutes = [
        "MMM d, h:mma", "MMM d, h:mm a", "MMM d h:mma", "MMM d h:mm a", "MMM d, HH:mm", "MMM d HH:mm",
    ]

    private static let resetDateTimeHourOnly = ["MMM d, ha", "MMM d, h a", "MMM d ha", "MMM d h a"]

    private static func hasASCIIDigit(_ text: String) -> Bool {
        text.utf8.contains { (0x30...0x39).contains($0) }
    }

    private static func hasMinuteSeparator(_ text: String) -> Bool {
        let bytes = Array(text.utf8)
        return bytes.contains(0x3A) || bytes.indices.contains { idx in
            bytes[idx] == 0x2E && idx > 0 && idx + 1 < bytes.count
                && (0x30...0x39).contains(bytes[idx - 1]) && (0x30...0x39).contains(bytes[idx + 1])
        }
    }

    private static func hasFourConsecutiveASCIIDigits(_ text: String) -> Bool {
        var run = 0
        for byte in text.utf8 {
            run = (0x30...0x39).contains(byte) ? run + 1 : 0
            if run == 4 { return true }
        }
        return false
    }

    private static func normalizeResetInput(_ text: String?) -> (String, TimeZone?)? {
        guard var raw = text?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty,
              self.hasASCIIDigit(raw)
        else { return nil }
        raw = self.replacingMatches(Self.resetPrefixRegex, in: raw, with: "")
        // Newer CLIs append window progress after the reset ("· day 2 of 7", "· 1h 15m of 5h"); it is not a date.
        if let separator = raw.range(of: "·") {
            raw = String(raw[..<separator.lowerBound])
        }
        raw = raw.replacingOccurrences(of: " at ", with: " ", options: .caseInsensitive)
        raw = self.replacingMatches(Self.resetMonthDigitGlueRegex, in: raw, with: "$1 $2")
        if raw.contains(",") {
            raw = self.replacingMatches(Self.resetCommaDigitGlueRegex, in: raw, with: ", $1")
        }
        raw = self.replacingMatches(Self.resetDigitAtDigitRegex, in: raw, with: "$1 ")
        if raw.contains(".") {
            raw = self.replacingMatches(Self.resetDotMinuteRegex, in: raw, with: ":$1")
        }

        let timeZone = self.extractTimeZone(from: &raw)
        raw = self.replacingMatches(Self.resetWhitespaceRegex, in: raw, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !raw.isEmpty, self.hasASCIIDigit(raw) else { return nil }
        return (raw, timeZone)
    }

    private static func extractTimeZone(from text: inout String) -> TimeZone? {
        guard text.contains("("), let regex = resetTimeZoneRegex else { return nil }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: nsRange),
              let tzRange = Range(match.range, in: text)
        else { return nil }
        let tzID = String(text[tzRange]).trimmingCharacters(in: CharacterSet(charactersIn: "() "))
        text.removeSubrange(tzRange)
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return TimeZone(identifier: tzID)
    }

    private static func resetDateFormatter(
        format: String,
        timeZone: TimeZone,
        defaultDate: Date?) -> DateFormatter
    {
        let key = "ClaudeStatusProbe.resetDateFormatter.\(format)"
        let threadDict = Thread.current.threadDictionary
        let formatter = threadDict[key] as? DateFormatter ?? {
            let created = DateFormatter()
            created.locale = Self.posixLocale
            created.dateFormat = format
            threadDict[key] = created
            return created
        }()
        formatter.locale = Self.posixLocale
        formatter.timeZone = timeZone
        formatter.defaultDate = defaultDate
        return formatter
    }

    private static func parseDate(
        _ text: String,
        formats: [String],
        timeZone: TimeZone,
        defaultDate: Date?) -> Date?
    {
        for pattern in formats {
            let formatter = self.resetDateFormatter(format: pattern, timeZone: timeZone, defaultDate: defaultDate)
            if let date = formatter.date(from: text) {
                return date
            }
        }
        return nil
    }

    /// Extract login/plan string from CLI output.
    private static func extractLoginMethod(text: String) -> String? {
        guard !text.isEmpty else { return nil }
        if let explicit = self.extractFirst(regex: explicitLoginMethodRegex, text: text) {
            return ClaudePlan.cliCompatibilityLoginMethod(self.cleanPlan(explicit))
        }
        // Capture any "Claude <...>" phrase (e.g., Max/Pro/Ultra/Team) to avoid future plan-name churn.
        // Strip any leading ANSI that may have survived (rare) before matching.
        // Use horizontal whitespace ([ \t]) rather than \s so the match stays on a single rendered line:
        // \s spans newlines, which let "…use Claude" bridge into the /usage panel's "d → today" hint and
        // produced a bogus "Dtoday" plan label after ANSI stripping glued the lines together.
        var candidates: [String] = []
        if let regex = Self.planNameRegex {
            let nsrange = NSRange(text.startIndex..<text.endIndex, in: text)
            regex.enumerateMatches(in: text, options: [], range: nsrange) { match, _, _ in
                guard let match,
                      match.numberOfRanges >= 2,
                      let r = Range(match.range(at: 1), in: text) else { return }
                let raw = String(text[r])
                let val = ClaudePlan.cliCompatibilityLoginMethod(Self.cleanPlan(raw)) ?? Self.cleanPlan(raw)
                candidates.append(val)
            }
        }
        if let plan = candidates.first(where: { cand in
            let lower = cand.lowercased()
            return !lower.contains("code v") && !lower.contains("code version") && !lower.contains("code")
        }) {
            return plan
        }
        return nil
    }

    /// Strips ANSI and stray bracketed codes like "[22m" that can survive CLI output.
    private static func cleanPlan(_ text: String) -> String {
        UsageFormatter.cleanPlanName(text)
    }

    private static func dumpIfNeeded(enabled: Bool, reason: String, usage: String, status: String?) {
        guard enabled else { return }
        let stamp = ISO8601DateFormatter().string(from: Date())
        var parts = [
            "=== Claude parse dump @ \(stamp) ===",
            "Reason: \(reason)",
            "",
            "--- usage (clean) ---",
            usage,
            "",
        ]
        if let status {
            parts.append(contentsOf: [
                "--- status (raw/optional) ---",
                status,
                "",
            ])
        }
        let body = parts.joined(separator: "\n")
        Task { @MainActor in self.recordDump(body) }
    }

    // MARK: - Dump storage (in-memory ring buffer)

    @MainActor private static var recentDumps: [String] = []

    @MainActor private static func recordDump(_ text: String) {
        if self.recentDumps.count >= 5 {
            self.recentDumps.removeFirst()
        }
        self.recentDumps.append(text)
    }

    public static func latestDumps() async -> String {
        await MainActor.run {
            let result = Self.recentDumps.joined(separator: "\n\n---\n\n")
            return result.isEmpty ? "No Claude parse dumps captured yet." : result
        }
    }

    #if DEBUG
    public static func _replaceDumpsForTesting(_ dumps: [String]) async {
        await MainActor.run {
            self.recentDumps = dumps
        }
    }
    #endif

    private static func extractUsageErrorJSON(text: String) -> String? {
        guard let regex = usageErrorJSONRegex else {
            return nil
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        guard let match = regex.firstMatch(in: text, options: [], range: range),
              match.numberOfRanges >= 2,
              let jsonRange = Range(match.range(at: 1), in: text)
        else {
            return nil
        }

        let jsonString = String(text[jsonRange])
        let compactJSON = jsonString.replacingOccurrences(of: "\r", with: "").replacingOccurrences(of: "\n", with: "")
        let data = (compactJSON.isEmpty ? jsonString : compactJSON).data(using: .utf8)
        guard let data,
              let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let error = payload["error"] as? [String: Any]
        else {
            return nil
        }

        let message = (error["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let details = error["details"] as? [String: Any]
        let code = (details?["error_code"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        let type = (error["type"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        if type == "rate_limit_error" {
            return "Claude CLI usage endpoint is rate limited right now. Please try again later."
        }

        var parts: [String] = []
        if let message, !message.isEmpty {
            parts.append(message)
        }
        if let code, !code.isEmpty {
            parts.append("(\(code))")
        }

        guard !parts.isEmpty else { return nil }
        let hint = parts.joined(separator: " ")

        if let code, code.lowercased().contains("token") {
            return "\(hint). Run `claude login` to refresh."
        }
        if type == "authentication_error" || type == "permission_error" {
            return "Claude CLI authentication error: \(hint). Run `claude login`."
        }
        return "Claude CLI error: \(hint)"
    }

    // MARK: - Process helpers

    private static func resolvedBinaryPath(
        binaryName: String,
        environment: [String: String] = ProcessInfo.processInfo.environment) -> String?
    {
        if binaryName.contains("/") {
            return binaryName
        }
        return ClaudeCLIResolver.resolvedBinaryPath(environment: environment)
    }

    private static func isBinaryAvailable(_ binaryPathOrName: String?) -> Bool {
        guard let binaryPathOrName else { return false }
        return FileManager.default.isExecutableFile(atPath: binaryPathOrName)
            || TTYCommandRunner.which(binaryPathOrName) != nil
    }

    private static let isolatedProbeDirectory = TestFixtureScratch.root
        .appendingPathComponent("claude-probe-tests-\(UUID().uuidString)", isDirectory: true)

    private static var isIsolatedForTests: Bool {
        TestProcessSafety.isRunningUnderTests()
            || ProcessInfo.processInfo.environment["CODEXBAR_TEST_SESSION_FILE_ISOLATION"] == "1"
    }

    private static let fallbackDirectoryLock = NSLock()
    private nonisolated(unsafe) static var fallbackDirectory: URL?

    static func probeWorkingDirectoryURL() -> URL {
        let directory = self.dedicatedProbeWorkingDirectoryURL()
        if self.isDedicatedProbeWorkingDirectory(directory),
           (try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)) != nil
        {
            return directory
        }
        // Claude reads project settings from its working directory, so a shared folder is no substitute.
        let root = self.isIsolatedForTests ? TestFixtureScratch.root : FileManager.default.temporaryDirectory
        return self.fallbackDirectoryLock.withLock {
            self.privateProbeDirectory(in: root, cached: &self.fallbackDirectory)
        }
    }

    /// CodexBar's own probe directory. `probeWorkingDirectoryURL()` falls back to a new private directory when this
    /// one is unusable; only this directory may have Claude's workspace trust accepted on the user's behalf.
    static func dedicatedProbeWorkingDirectoryURL() -> URL {
        #if DEBUG
        if let override = self.dedicatedProbeDirectoryOverrideForTesting {
            return override
        }
        #endif
        if self.isIsolatedForTests {
            return self.isolatedProbeDirectory
        }
        let fm = FileManager.default
        let base = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        return base
            .appendingPathComponent(JonesStateRoot.path("CodexBar"), isDirectory: true) // JONES(trial-identity)
            .appendingPathComponent("ClaudeProbe", isDirectory: true)
    }

    /// Rejects any other directory, and the dedicated one when it or its parent is a link to somewhere else.
    static func isDedicatedProbeWorkingDirectory(_ directory: URL) -> Bool {
        let expected = self.dedicatedProbeWorkingDirectoryURL()
        guard directory.path == expected.path else { return false }
        return [expected.deletingLastPathComponent(), expected].allSatisfy { url in
            // This reads the link itself. A folder that does not exist yet is not redirected.
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.path)
            return attributes?[.type] as? FileAttributeType != .typeSymbolicLink
        }
    }

    /// The returned path may not exist when creation fails. Callers must not create it with ordinary permissions;
    /// launching there fails instead, and the next call tries again.
    static func privateProbeDirectory(in root: URL, cached: inout URL?) -> URL {
        if let cached, self.isPrivateDirectory(cached) { return cached }
        cached = nil
        let directory = root.appendingPathComponent("CodexBar-ClaudeProbe-\(UUID().uuidString)", isDirectory: true)
        do {
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o700])
            cached = directory
        } catch {
            Self.log.warning("Could not create private Claude probe directory")
        }
        return directory
    }

    private static func isPrivateDirectory(_ directory: URL) -> Bool {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: directory.path),
              attributes[.type] as? FileAttributeType == .typeDirectory,
              let permissions = (attributes[.posixPermissions] as? NSNumber)?.intValue,
              let owner = (attributes[.ownerAccountID] as? NSNumber)?.uint32Value
        else { return false }
        return permissions & 0o077 == 0 && owner == getuid()
    }

    static func preparedProbeWorkingDirectoryURL() -> URL {
        let directory = self.probeWorkingDirectoryURL()
        guard self.isDedicatedProbeWorkingDirectory(directory) else { return directory }
        do {
            try self.prepareProbeWorkingDirectory(at: directory)
        } catch {
            Self.log.warning(
                "Claude probe local settings unavailable",
                metadata: ["error": error.localizedDescription])
        }
        return directory
    }

    static func prepareProbeWorkingDirectory(at directory: URL, fileManager fm: FileManager = .default) throws {
        try fm.createDirectory(at: directory, withIntermediateDirectories: true)
        let claudeDirectory = directory.appendingPathComponent(".claude", isDirectory: true)
        try fm.createDirectory(at: claudeDirectory, withIntermediateDirectories: true)

        let settingsURL = claudeDirectory.appendingPathComponent("settings.local.json")
        var settings = (try? self.readSettingsObject(from: settingsURL, fileManager: fm)) ?? [:]
        settings["disableDeepLinkRegistration"] = "disable"
        let data = try JSONSerialization.data(
            withJSONObject: settings,
            options: [.prettyPrinted, .sortedKeys])
        try data.write(to: settingsURL, options: .atomic)
    }

    private static func readSettingsObject(from url: URL, fileManager fm: FileManager) throws -> [String: Any] {
        guard fm.fileExists(atPath: url.path) else {
            return [:]
        }
        let data = try Data(contentsOf: url)
        guard !data.isEmpty else {
            return [:]
        }
        let object = try JSONSerialization.jsonObject(with: data)
        return object as? [String: Any] ?? [:]
    }

    /// Run claude CLI inside a PTY so we can respond to interactive permission prompts.
    private static func capture(
        subcommand: String,
        binary: String,
        accountScope: String,
        timeout: TimeInterval,
        environment: [String: String]) async throws -> String
    {
        let stopOnSubstrings = subcommand == "/usage"
            ? [
                "Failed to load usage data",
                "failed to load usage data",
                "Failedto loadusagedata",
                "failedtoloadusagedata",
            ]
            : []
        #if DEBUG
        let timingOverrides = Self.captureTimingOverridesForTesting
        let statusIdleTimeout = timingOverrides?.statusIdleTimeout ?? 3.0
        let usageSettleAfterStop = timingOverrides?.usageSettleAfterStop ?? 2.0
        let statusSettleAfterStop = timingOverrides?.statusSettleAfterStop ?? 0.25
        #else
        let statusIdleTimeout: TimeInterval = 3.0
        let usageSettleAfterStop: TimeInterval = 2.0
        let statusSettleAfterStop: TimeInterval = 0.25
        #endif
        let idleTimeout: TimeInterval? = subcommand == "/usage" ? nil : statusIdleTimeout
        let sendEnterEvery: TimeInterval? = subcommand == "/usage" ? 0.8 : nil
        let stopWhenNormalized: (@Sendable (String) -> Bool)? = subcommand == "/usage"
            ? { @Sendable normalizedScan in
                Self.usageCaptureHasSessionValue(normalizedScan)
                    || Self.usageCaptureHasWeeklyValue(normalizedScan)
                    || Self.usageCaptureHasSubscriptionNotice(normalizedScan)
                    || Self.usageCaptureHasCreditsValue(normalizedScan)
            }
            : nil
        do {
            return try await ClaudeCLISession.current.capture(
                subcommand: subcommand,
                binary: binary,
                accountScope: accountScope,
                timeout: timeout,
                environment: environment,
                idleTimeout: idleTimeout,
                stopOnSubstrings: stopOnSubstrings,
                stopWhenNormalized: stopWhenNormalized,
                settleAfterStop: subcommand == "/usage" ? usageSettleAfterStop : statusSettleAfterStop,
                sendEnterEvery: sendEnterEvery)
        } catch ClaudeCLISession.SessionError.processExited {
            await ClaudeCLISession.current.reset()
            throw ClaudeStatusProbeError.timedOut
        } catch ClaudeCLISession.SessionError.timedOut {
            await ClaudeCLISession.current.reset()
            throw ClaudeStatusProbeError.timedOut
        } catch ClaudeCLISession.SessionError.launchFailed(_) {
            throw ClaudeStatusProbeError.claudeNotInstalled
        } catch {
            await ClaudeCLISession.current.reset()
            throw error
        }
    }

    private static func usageCaptureHasSessionValue(_ normalizedText: String) -> Bool {
        guard let labelRange = normalizedText.range(of: "currentsession"),
              let regex = usageCapturePercentRegex
        else { return false }
        let nsRange = NSRange(labelRange.upperBound..<normalizedText.endIndex, in: normalizedText)
        return regex.firstMatch(in: normalizedText, options: [], range: nsRange) != nil
    }

    private static func usageCaptureHasWeeklyValue(_ normalizedText: String) -> Bool {
        guard let labelRange = normalizedText.range(of: "currentweek"),
              let regex = usageCapturePercentRegex
        else { return false }
        let nsRange = NSRange(labelRange.upperBound..<normalizedText.endIndex, in: normalizedText)
        return regex.firstMatch(in: normalizedText, options: [], range: nsRange) != nil
    }

    /// A credits-only panel is complete once the newest `Usage credits` block shows its spent/limit amounts. The
    /// command palette's "usage credits" descriptions have no amounts after them.
    static func usageCaptureHasCreditsValue(_ normalizedText: String) -> Bool {
        guard let labelRange = normalizedText.range(of: "usagecredits", options: .backwards),
              let regex = usageCaptureCreditsRegex
        else { return false }
        let nsRange = NSRange(labelRange.upperBound..<normalizedText.endIndex, in: normalizedText)
        return regex.firstMatch(in: normalizedText, options: [], range: nsRange) != nil
    }

    private static func usageCaptureHasSubscriptionNotice(_ normalizedText: String) -> Bool {
        normalizedText.contains("currentlyusingyoursubscription")
            && normalizedText.contains("claudecodeusage")
    }
}
