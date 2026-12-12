import Foundation
import Testing

struct KeychainPromptSafetyAuditTests {
    @Test
    func `app startup resolves shared keychain preferences before constructing settings`() throws {
        let source = try Self.readRepoFile("Sources/CodexBar/CodexbarApp.swift")
        let policy = try #require(source.range(of:
            "KeychainAccessGate.isDisabled = SettingsStore.loadDebugDisableKeychainAccess(userDefaults: .standard)"))
        let settings = try #require(source.range(of: "let settings = SettingsStore()"))
        #expect(policy.upperBound < settings.lowerBound)
    }

    @Test
    func `agent instructions forbid keychain prompt validation`() throws {
        let agents = try Self.readRepoFile("AGENTS.md")

        #expect(agents.contains("Never run tests/checks or ad-hoc validation that can display macOS Keychain prompts"))
        #expect(agents.contains("use parser tests, stubs, test stores, or `KeychainNoUIQuery`"))
    }

    @Test
    func `default test runner explicitly suppresses real keychain access`() throws {
        let script = try Self.readRepoFile("Scripts/test.sh")

        #expect(script.contains("CODEXBAR_ALLOW_TEST_KEYCHAIN_ACCESS"))
        #expect(script.contains("export CODEXBAR_SUPPRESS_TEST_KEYCHAIN_ACCESS=1"))
    }

    @Test
    func `live TTY integration tests are opt in`() throws {
        let ttyTests = try Self.readRepoFile("Tests/CodexBarTests/TTYIntegrationTests.swift")

        #expect(ttyTests.contains("LIVE_CODEX_TTY"))
        #expect(ttyTests.contains("LIVE_CLAUDE_TTY"))
        #expect(ttyTests.contains("guard ProcessInfo.processInfo.environment[\"LIVE_CODEX_TTY\"] == \"1\""))
        #expect(ttyTests.contains("guard ProcessInfo.processInfo.environment[\"LIVE_CLAUDE_TTY\"] == \"1\""))
    }

    @Test
    func `interactive keychain prompt test paths use test doubles`() throws {
        let promptLiteral = "allowKeychainPrompt: true"
        let promptNeedle = Data(promptLiteral.utf8)
        let testFiles = try Self.swiftTestFiles(excludingSelf: true)
        var promptCallSites: [(callSite: PromptCallSite, lines: [Substring])] = []
        for file in testFiles where file.data.range(of: promptNeedle) != nil {
            let lines = try Self.decodeUTF8(file.data).split(separator: "\n", omittingEmptySubsequences: false)
            for (lineNumber, line) in lines.enumerated() where line.contains(promptLiteral) {
                promptCallSites.append((PromptCallSite(file: file.url, lineNumber: lineNumber + 1), lines))
            }
        }

        #expect(promptCallSites.isEmpty == false)
        for (callSite, lines) in promptCallSites {
            let usesScopedKeychainDouble = Self.hasOpenKeychainTestDouble(lines: lines, before: callSite.lineNumber)
            let failureMessage = "\(callSite.file.path):\(callSite.lineNumber) has \(promptLiteral) "
                + "without an enclosing keychain test double"
            #expect(usesScopedKeychainDouble, "\(failureMessage)")
        }
    }

    @Test
    func `claude availability tests with keychain enabled use test doubles`() throws {
        let file = Self.repoRoot().appendingPathComponent(
            "Tests/CodexBarTests/ClaudeOAuthFetchStrategyAvailabilityTests.swift")
        let lines = try Self.lines(in: file)
        let callSites = lines.enumerated().compactMap { lineNumber, line -> PromptCallSite? in
            guard line.contains("strategy.isAvailable(context)") else { return nil }
            let oneBasedLineNumber = lineNumber + 1
            guard Self.hasOpenScope(
                containing: "KeychainAccessGate.withTaskOverrideForTesting(false)",
                lines: lines,
                before: oneBasedLineNumber)
            else {
                return nil
            }
            return PromptCallSite(file: file, lineNumber: oneBasedLineNumber)
        }

        #expect(callSites.isEmpty == false)
        for callSite in callSites {
            let failureMessage = "\(callSite.file.path):\(callSite.lineNumber) calls strategy.isAvailable(context) "
                + "with test keychain access enabled and incomplete scoped keychain isolation"
            #expect(
                Self.hasOpenAvailabilityKeychainIsolation(lines: lines, before: callSite.lineNumber),
                "\(failureMessage)")
        }
    }

    @Test
    func `availability audit rejects a Claude-only keychain override`() {
        let lines: [Substring] = [
            "KeychainAccessGate.withTaskOverrideForTesting(false) {",
            "ClaudeOAuthCredentialsStore.withKeychainAccessOverrideForTesting(true) {",
            "strategy.isAvailable(context)",
            "}",
            "}",
        ]

        #expect(Self.hasOpenAvailabilityKeychainIsolation(lines: lines, before: 3) == false)
    }

    @Test
    func `availability audit accepts combined cache and Claude keychain doubles`() {
        let lines: [Substring] = [
            "KeychainAccessGate.withTaskOverrideForTesting(false) {",
            "self.withAvailabilityKeychainDoubles {",
            "strategy.isAvailable(context)",
            "}",
            "}",
        ]

        #expect(Self.hasOpenAvailabilityKeychainIsolation(lines: lines, before: 3))
    }

    @Test
    func `prompt audit accepts interactive Claude keychain read double`() {
        let lines: [Substring] = [
            "ClaudeOAuthCredentialsStore.withInteractiveClaudeKeychainReadOverridesForTesting(",
            "    operation: {",
            "        allowKeychainPrompt: true",
            "    })",
        ]

        #expect(Self.hasOpenKeychainTestDouble(lines: lines, before: 3))
    }

    @Test
    func `tests do not call Security item APIs outside this source audit`() throws {
        let sharedPrefix = Data("SecItem".utf8)
        let securityItemCalls = ["SecItemCopyMatching", "SecItemUpdate", "SecItemAdd", "SecItemDelete"]
        let offenders = try Self.swiftTestFiles(excludingSelf: true).filter { file in
            guard file.data.range(of: sharedPrefix) != nil else { return false }
            let text = try Self.decodeUTF8(file.data)
            return securityItemCalls.contains(where: text.contains)
        }

        #expect(offenders.isEmpty, "Unexpected direct Security item access in tests: \(offenders.map(\.url.path))")
    }

    @Test
    func `production source routes Security item APIs through the test safety gateway`() throws {
        let sharedPrefix = Data("SecItem".utf8)
        let securityItemCalls = ["SecItemCopyMatching", "SecItemUpdate", "SecItemAdd", "SecItemDelete"]
        let offenders = try Self.sourceSwiftFiles().filter { file in
            guard !file.url.path.hasSuffix("Sources/CodexBarCore/KeychainSecurity.swift") else { return false }
            guard file.data.range(of: sharedPrefix) != nil else { return false }
            let text = try Self.decodeUTF8(file.data)
            return securityItemCalls.contains(where: text.contains)
        }

        #expect(offenders.isEmpty, "Security item access bypasses KeychainSecurity: \(offenders.map(\.url.path))")
    }

    @Test
    func `production Security item gateway consumes the user access gate`() throws {
        let source = try Self.readRepoFile("Sources/CodexBarCore/KeychainSecurity.swift")
        #expect(source.contains("keychainAccessDisabled: KeychainAccessGate.isDisabled"))

        let operationCalls = [
            ("public static func copyMatching(", "SecItemCopyMatching"),
            ("public static func update(", "SecItemUpdate"),
            ("public static func add(", "SecItemAdd"),
            ("public static func delete(", "SecItemDelete"),
        ]
        for (declaration, securityCall) in operationCalls {
            let declarationRange = try #require(source.range(of: declaration))
            let operationSource = source[declarationRange.lowerBound...]
            let securityCallRange = try #require(operationSource.range(of: securityCall))
            let gatewayPath = operationSource[..<securityCallRange.lowerBound]
            #expect(gatewayPath.contains("guard self.currentItemOperationBlockReason() == nil else"))
        }
    }

    @Test
    func `production source resolves Security symbols via dlsym only in audited files`() throws {
        // dlsym-resolved Security APIs (deprecated ACL/interaction functions) bypass
        // a plain "SecItem*" grep; keep them enumerable so new runtime-resolved
        // Security calls cannot slip past this audit unseen.
        let allowedFiles = [
            "Sources/CodexBarCore/KeychainCacheStore.swift",
            // Audited 2026-08-02: resolves only read-only ACL inspection functions
            // (SecKeychainItemCopyAccess, SecAccessCopyMatchingACLList, SecACLCopyContents,
            // SecTrustedApplicationValidateWithPath); attributes-only, cannot prompt (#2528).
            "Sources/CodexBarCore/KeychainAccessPreflight.swift",
            "Sources/CodexBarCore/KeychainNoUIQuery.swift",
            "Sources/CodexBarCore/KeychainSecurity.swift",
        ]
        let dlsymNeedle = Data("dlsym".utf8)
        let secLiteralNeedle = Data("\"Sec".utf8)
        let securityFrameworkNeedle = Data("Security.framework".utf8)
        let offenders = try Self.sourceSwiftFiles().filter { file in
            guard !allowedFiles.contains(where: file.url.path.hasSuffix) else { return false }
            guard file.data.range(of: dlsymNeedle) != nil else { return false }
            guard file.data.range(of: secLiteralNeedle) != nil
                || file.data.range(of: securityFrameworkNeedle) != nil
            else {
                return false
            }
            let text = try Self.decodeUTF8(file.data)
            guard text.contains("dlsym") else { return false }
            return text.contains("\"Sec") || text.contains("Security.framework")
        }

        #expect(offenders.isEmpty, "Unaudited dlsym-resolved Security access: \(offenders.map(\.url.path))")
    }

    private static let cachedSourceSwiftFiles: Result<[CachedSwiftFile], any Error> = Result {
        try Self.loadSwiftFiles(under: Self.repoRoot().appendingPathComponent("Sources", isDirectory: true))
    }

    private static let cachedTestSwiftFiles: Result<[CachedSwiftFile], any Error> = Result {
        try Self.loadSwiftFiles(
            under: Self.repoRoot().appendingPathComponent("Tests/CodexBarTests", isDirectory: true))
    }

    private static func repoRoot() -> URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private static func readRepoFile(_ relativePath: String) throws -> String {
        try self.readFile(self.repoRoot().appendingPathComponent(relativePath))
    }

    private static func readFile(_ url: URL) throws -> String {
        try String(contentsOf: url, encoding: .utf8)
    }

    private static func decodeUTF8(_ data: Data) throws -> String {
        guard let text = String(data: data, encoding: .utf8) else {
            throw CocoaError(.fileReadInapplicableStringEncoding)
        }
        return text
    }

    private static func lines(in url: URL) throws -> [Substring] {
        try self.readFile(url).split(separator: "\n", omittingEmptySubsequences: false)
    }

    private static func sourceSwiftFiles() throws -> [CachedSwiftFile] {
        try self.cachedSourceSwiftFiles.get()
    }

    private static func swiftTestFiles(excludingSelf: Bool = false) throws -> [CachedSwiftFile] {
        try self.cachedTestSwiftFiles.get().filter { file in
            !(excludingSelf && file.url.path.hasSuffix("Tests/CodexBarTests/KeychainPromptSafetyAuditTests.swift"))
        }
    }

    private static func loadSwiftFiles(under root: URL) throws -> [CachedSwiftFile] {
        guard let enumerator = FileManager.default.enumerator(
            at: root,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles])
        else { return [] }

        var files: [CachedSwiftFile] = []
        for case let file as URL in enumerator where file.pathExtension == "swift" {
            let values = try file.resourceValues(forKeys: [.isRegularFileKey])
            if values.isRegularFile == true {
                files.append(CachedSwiftFile(url: file, data: try Data(contentsOf: file)))
            }
        }
        return files
    }

    private static func hasOpenKeychainTestDouble(lines: [Substring], before oneBasedLineNumber: Int) -> Bool {
        let helperNames = [
            "withClaudeKeychainOverridesForTesting",
            "withInteractiveClaudeKeychainReadOverridesForTesting",
            "withKeychainAccessOverrideForTesting(true)",
            "withSecurityCLIReadOverrideForTesting",
            "KeychainAccessPreflight.withCheckGenericPasswordOverrideForTesting",
        ]
        return helperNames.contains { helperName in
            self.hasOpenScope(containing: helperName, lines: lines, before: oneBasedLineNumber)
        }
    }

    private static func hasOpenAvailabilityKeychainIsolation(
        lines: [Substring],
        before oneBasedLineNumber: Int) -> Bool
    {
        if self.hasOpenScope(
            containing: "withAvailabilityKeychainDoubles",
            lines: lines,
            before: oneBasedLineNumber)
        {
            return true
        }

        let bypassesCacheKeychain = self.hasOpenScope(
            containing: "nonInteractiveCredentialRecordOverride",
            lines: lines,
            before: oneBasedLineNumber)
        return bypassesCacheKeychain
            && self.hasOpenKeychainTestDouble(lines: lines, before: oneBasedLineNumber)
    }

    private static func hasOpenScope(
        containing needle: String,
        lines: [Substring],
        before oneBasedLineNumber: Int) -> Bool
    {
        let targetIndex = oneBasedLineNumber - 1
        let lineRange = lines.indices.prefix(through: targetIndex)
        return lineRange.contains { index in
            lines[index].contains(needle)
                && self.hasOpenBraceScope(lines: lines, from: index, through: targetIndex)
        }
    }

    private static func hasOpenBraceScope(lines: [Substring], from startIndex: Int, through endIndex: Int) -> Bool {
        var balance = 0
        var sawOpeningBrace = false
        for index in startIndex...endIndex {
            let line = lines[index]
            for character in line {
                switch character {
                case "{":
                    balance += 1
                    sawOpeningBrace = true
                case "}":
                    balance -= 1
                default:
                    continue
                }
            }
            if index < endIndex, sawOpeningBrace, balance <= 0 {
                return false
            }
        }
        return sawOpeningBrace && balance > 0
    }

    private struct CachedSwiftFile: Sendable {
        let url: URL
        let data: Data
    }

    private struct PromptCallSite {
        let file: URL
        let lineNumber: Int
    }
}
