import Foundation
import Testing
@testable import CodexBarCore

/// Fixed-seed property and fuzz tests for the portable CLI-output parsers: `TextParsing`,
/// `CodexStatusProbe.parse(text:now:)` and `ClaudeStatusProbe.parse(text:)`.
///
/// Every case is drawn from a SplitMix64 stream keyed by `(property, case)`, so a failure message's property
/// number and case index reproduce the exact input on macOS and Linux. The generators cover box borders, ANSI
/// escapes, LF, CRLF and CR line endings, truncated lines, Unicode whitespace, malformed percentages and arbitrary
/// UTF-8. No property reads the wall clock, the network, the Keychain or the file system.
struct CLIOutputParserPropertyTests {
    private static let caseCount = 160

    private static func runCasesInParallel(_ body: @escaping @Sendable (Int) -> Void) async {
        let total = Self.caseCount
        let workerCount = max(1, min(8, ProcessInfo.processInfo.activeProcessorCount))
        await withTaskGroup(of: Void.self) { group in
            for worker in 0..<workerCount {
                let start = worker * total / workerCount
                let end = (worker + 1) * total / workerCount
                guard start < end else { continue }
                group.addTask {
                    for index in start..<end {
                        body(index)
                    }
                }
            }
        }
    }

    @Test
    func `parsers are total and never fabricate values from arbitrary text`() async {
        await Self.runCasesInParallel { index in
            var rng = PropertyRNG(property: 1, case: index)
            let text = CLIFuzz.garbage(&rng)
            let context = "property 1 case \(index): \(text.debugDescription)"
            CLIInvariants.checkTextParsing(text, context)
            _ = CLIInvariants.checkCodex(text, context)
            _ = CLIInvariants.checkClaude(text, context)
        }
    }

    @Test
    func `bordered and unbordered Codex status cards parse identically and exactly`() async {
        await Self.runCasesInParallel { index in
            var rng = PropertyRNG(property: 2, case: index)
            let card = CodexCard.random(&rng)
            let plain = CLIRender.render(card.rows, bordered: false, &rng)
            let boxed = CLIRender.render(card.rows, bordered: true, &rng)
            let expected = card.expectedFields
            let plainFields = CLIInvariants.checkCodex(plain, "property 2 case \(index) plain").map(CodexFields.init)
            let boxedFields = CLIInvariants.checkCodex(boxed, "property 2 case \(index) boxed").map(CodexFields.init)
            #expect(plainFields == expected, "property 2 case \(index) plain: \(plain.debugDescription)")
            #expect(boxedFields == expected, "property 2 case \(index) boxed: \(boxed.debugDescription)")
        }
    }

    @Test
    func `bordered and unbordered Claude usage panels parse identically and exactly`() async {
        await Self.runCasesInParallel { index in
            var rng = PropertyRNG(property: 3, case: index)
            let panel = ClaudePanel.random(&rng)
            let plain = CLIRender.render(panel.rows, bordered: false, &rng)
            let boxed = CLIRender.render(panel.rows, bordered: true, &rng)
            let expected = panel.expectedFields
            let plainFields = CLIInvariants.checkClaude(plain, "property 3 case \(index) plain").map(ClaudeFields.init)
            let boxedFields = CLIInvariants.checkClaude(boxed, "property 3 case \(index) boxed").map(ClaudeFields.init)
            #expect(plainFields == expected, "property 3 case \(index) plain: \(plain.debugDescription)")
            #expect(boxedFields == expected, "property 3 case \(index) boxed: \(boxed.debugDescription)")
        }
    }

    /// Each probe runs its own CLI in its own PTY, so a capture holds one provider's output, preceded at most by
    /// earlier screens. Quota fields must come only from the parser's own provider; identity scraping reads the
    /// provider's own capture and is outside this property.
    @Test
    func `each parser rejects the other provider's output and ignores it in a mixed capture`() async {
        await Self.runCasesInParallel { index in
            var rng = PropertyRNG(property: 4, case: index)
            let card = CodexCard.random(&rng, requireQuota: true)
            let panel = ClaudePanel.random(&rng, requireQuota: true)
            let codexText = CLIRender.render(card.rows, bordered: rng.chance(50), &rng)
            let claudeText = CLIRender.render(panel.rows, bordered: rng.chance(50), &rng)
            let context = "property 4 case \(index): \(codexText.debugDescription) / \(claudeText.debugDescription)"

            #expect(CLIInvariants.checkClaude(codexText, context) == nil, "Claude parsed a Codex card: \(context)")
            #expect(CLIInvariants.checkCodex(claudeText, context) == nil, "Codex parsed a Claude panel: \(context)")

            let codexAlone = CLIInvariants.checkCodex(codexText, context).map(CodexFields.init)
            #expect(codexAlone == card.expectedFields, "\(context)")
            for mixed in [claudeText + "\n" + codexText, codexText + "\n" + claudeText] {
                #expect(CLIInvariants.checkCodex(mixed, context).map(CodexFields.init) == codexAlone, "\(context)")
            }
            let claudeAlone = CLIInvariants.checkClaude(claudeText, context).map(ClaudeFields.init)
            #expect(claudeAlone == panel.expectedFields, "\(context)")
            let mixed = codexText + "\n" + claudeText
            #expect(CLIInvariants.checkClaude(mixed, context).map(ClaudeFields.init) == claudeAlone, "\(context)")
        }
    }

    /// A capture cut short keeps a prefix of the real output: every value it still yields must be the true
    /// value, and every reset text a prefix of the true text. Codex `Credits:` values are excluded: the row has
    /// no terminator the parser anchors on, so `1,234.50` cut to `1,23` reads as 1.23. Requiring the trailing
    /// `credits` word would fix that but needs a confirmed Codex output contract.
    @Test
    func `truncated captures never fabricate percentages or resets`() async {
        await Self.runCasesInParallel { index in
            var rng = PropertyRNG(property: 5, case: index)
            let card = CodexCard.random(&rng)
            let codexText = CLIFuzz.truncated(CLIRender.render(card.rows, bordered: rng.chance(50), &rng), &rng)
            let codexContext = "property 5 case \(index) codex: \(codexText.debugDescription)"
            if let fields = CLIInvariants.checkCodex(codexText, codexContext).map(CodexFields.init) {
                CLIInvariants.expectTruncation(fields, of: card.expectedFields, codexContext)
            }

            let panel = ClaudePanel.random(&rng)
            let claudeText = CLIFuzz.truncated(CLIRender.render(panel.rows, bordered: rng.chance(50), &rng), &rng)
            let claudeContext = "property 5 case \(index) claude: \(claudeText.debugDescription)"
            if let fields = CLIInvariants.checkClaude(claudeText, claudeContext).map(ClaudeFields.init) {
                CLIInvariants.expectTruncation(fields, of: panel.expectedFields, claudeContext)
            }
        }
    }

    @Test
    func `malformed percentages never become a different reported percentage`() async {
        await Self.runCasesInParallel { index in
            var rng = PropertyRNG(property: 6, case: index)
            let malformed = MalformedPercent.random(&rng)

            var card = CodexCard.random(&rng, requireQuota: true)
            card.fivePercentText = malformed.text
            let codexText = CLIRender.render(card.rows, bordered: rng.chance(50), &rng)
            let codexContext = "property 6 case \(index) \(malformed): \(codexText.debugDescription)"
            let codex = CLIInvariants.checkCodex(codexText, codexContext)
            #expect(codex?.fiveHourPercentLeft == malformed.codexPercentLeft, "\(codexContext)")
            #expect(codex?.weeklyPercentLeft == card.weekly?.percent, "\(codexContext)")

            var panel = ClaudePanel.random(&rng, requireQuota: true)
            panel.sessionPercentText = malformed.text
            let claudeText = CLIRender.render(panel.rows, bordered: rng.chance(50), &rng)
            let claudeContext = "property 6 case \(index) \(malformed): \(claudeText.debugDescription)"
            let claude = CLIInvariants.checkClaude(claudeText, claudeContext)
            let session = panel.session.flatMap { malformed.claudePercentLeft(keyword: $0.keyword) }
            #expect(claude?.sessionPercentLeft == session, "\(claudeContext)")
            if claude != nil || panel.weekly != nil {
                #expect(claude?.weeklyPercentLeft == panel.weekly?.percentLeft, "\(claudeContext)")
            }
        }
    }

    @Test
    func `box border trimming is a clean idempotent prefix`() async {
        await Self.runCasesInParallel { index in
            var rng = PropertyRNG(property: 7, case: index)
            let value = CLIFuzz.tokenSoup(&rng, maxTokens: 6, allowBoxDrawing: false)
            let bordered = value + CLIFuzz.padding(&rng) + rng.pick(CLIRender.borderStyles).vertical
                + CLIFuzz.tokenSoup(&rng, maxTokens: 3, allowBoxDrawing: true)
            let trimmed = TextParsing.textBeforeBoxBorder(bordered)
            let context = "property 7 case \(index): \(bordered.debugDescription)"
            #expect(trimmed == value.trimmingCharacters(in: .whitespacesAndNewlines), "\(context)")
            #expect(TextParsing.textBeforeBoxBorder(trimmed) == trimmed, "\(context)")

            let row = "5h limit: [██░░] 40% left (resets \(value))"
            let boxedRow = "│ " + row + CLIFuzz.padding(&rng) + "│"
            #expect(TextParsing.resetString(fromLine: boxedRow) == TextParsing.resetString(fromLine: row), "\(context)")
        }
    }
}

// MARK: - Named regressions

struct CLIOutputParserRegressionTests {
    /// PR #70 pinned this defect in `codex/cli-status-boxed-panel`: the reset tail kept the card's padding and
    /// right border, so neither reset instant resolved.
    @Test(arguments: [
        ("│  5h limit:         [███████████████░░░░░] 72% left (resets 14:05)            │", "14:05)"),
        ("│  Weekly limit:     [██████████████████░░] 91% left (resets 09:30 on 15 Dec)  │", "09:30 on 15 Dec)"),
        ("┃ 5h limit: [██░] 72% left (resets 14:05)\u{00A0}\u{3000} ┃\r", "14:05)"),
        ("║ Weekly limit: 91% left (resets 09:30 on Dec 15) ║ stale redraw", "09:30 on Dec 15)"),
        ("5h limit:         [███████████████░░░░░] 72% left (resets 14:05)", "14:05)"),
        ("Weekly limit: [██░] 91% left (resets 09:30 on 15 Dec)   ", "09:30 on 15 Dec)"),
    ])
    func `reset text drops a bordered card's padding and right border`(line: String, expected: String) {
        #expect(TextParsing.resetString(fromLine: line) == expected)
    }

    @Test(arguments: ["│ 5h limit: 72% left (resets │", "5h limit: 72% left (resets    ", "5h limit: 72% left"])
    func `an empty or absent reset tail yields no reset text`(line: String) {
        #expect(TextParsing.resetString(fromLine: line) == nil)
    }

    /// Found by the truncation property: a weekly "(resets 12:03 on Jun 19)" cut to "(resets 12:03" resolved as a
    /// bare time, a different instant. Unparenthesized reset text keeps its old reading.
    @Test(arguments: [
        ("Weekly limit: [█████░░░] 26% left (resets 12:03", nil),
        ("│  5h limit: [██░] 72% left (resets 14:0", nil),
        ("│  Weekly limit: [██░] 91% left (resets 09:30 on 15 │", nil),
        ("5h limit: [██░] 72% left, resets 14:05", "14:05"),
    ] as [(String, String?)])
    func `a parenthesized reset cut off before its closing parenthesis is not read`(line: String, expected: String?) {
        #expect(TextParsing.resetString(fromLine: line) == expected)
    }

    @Test
    func `a Codex weekly row cut inside its reset keeps the percentage and drops the instant`() throws {
        let snapshot = try CodexStatusProbe.parse(
            text: "5h limit: [██░] 72% left (resets 14:05)\nWeekly limit: [█████░░░] 26% left (resets 12:03",
            now: CLIDates.now)
        #expect(snapshot.weeklyPercentLeft == 26)
        #expect(snapshot.weeklyResetDescription == nil)
        #expect(snapshot.weeklyResetsAt == nil)
        #expect(snapshot.fiveHourResetsAt != nil)
    }

    /// Found by the truncation property: a capture cut inside an escape sequence left `ESC[38;5` in reset text.
    @Test(arguments: [
        ("Resets 5am\u{1B}", "Resets 5am"),
        ("Resets 5am\u{1B}[", "Resets 5am"),
        ("Resets 5am\u{1B}[38;5;2", "Resets 5am"),
        ("\u{1B}[1mResets\u{1B}[0m 5am\u{1B}[?25", "Resets 5am"),
        ("Resets \u{1B}[2m5am\u{1B}[0m\nnext", "Resets 5am\nnext"),
    ])
    func `ANSI stripping drops an escape sequence cut off at the end of a capture`(text: String, expected: String) {
        #expect(TextParsing.stripANSICodes(text) == expected)
    }

    @Test
    func `a Claude capture cut inside an escape sequence keeps clean reset text`() throws {
        let snapshot = try ClaudeStatusProbe.parse(text: """
        Current session
        ██  17% used
        Resets 5am (Europe/Vienna\u{1B}[38;5
        """)
        #expect(snapshot.sessionPercentLeft == 83)
        #expect(snapshot.primaryResetDescription == "Resets 5am (Europe/Vienna)")
    }

    @Test
    func `bordered Codex status card resolves both reset instants`() throws {
        let now = try #require(CLIDates.calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 12)))
        let snapshot = try CodexStatusProbe.parse(text: """
        ╭───────────────────────────────────────────────────────────────╮
        │  5h limit:     [███████████████░░░░░] 72% left (resets 14:05)  │
        │  Weekly limit: [██████████████████░░] 91% left (resets 09:30 on 15 Dec) │
        ╰───────────────────────────────────────────────────────────────╯
        """, now: now)
        #expect(snapshot.fiveHourResetDescription == "14:05)")
        #expect(snapshot.weeklyResetDescription == "09:30 on 15 Dec)")
        #expect(snapshot.fiveHourResetsAt == CLIDates.calendar.date(byAdding: .minute, value: 125, to: now))
        #expect(snapshot.weeklyResetsAt == CLIDates.calendar.date(from: DateComponents(
            year: 2026, month: 12, day: 15, hour: 9, minute: 30)))
    }

    /// Found by the bordered-panel property: Claude reset text kept the card's padding and right border.
    @Test
    func `bordered Claude usage panel reset text drops the card border`() throws {
        let snapshot = try ClaudeStatusProbe.parse(text: """
        ╭──────────────────────────────────────────────╮
        │ Settings:  Status   Config   Usage           │
        │ Current session                              │
        │ █████████                         17% used   │
        │ Resets 11:30pm (Asia/Calcutta)               │
        │ Current week (all models)                    │
        │ ██                                 4% used   │
        │ Resets Dec 24 at 3:59pm (Europe/Paris)       │
        ╰──────────────────────────────────────────────╯
        """)
        #expect(snapshot.sessionPercentLeft == 83)
        #expect(snapshot.weeklyPercentLeft == 96)
        #expect(snapshot.primaryResetDescription == "Resets 11:30pm (Asia/Calcutta)")
        #expect(snapshot.secondaryResetDescription == "Resets Dec 24 at 3:59pm (Europe/Paris)")
    }

    /// Found by the malformed-percentage property: `12.5% left` read as 5 and `1500% left` as 500.
    @Test(arguments: [
        ("12.5% left", nil),
        ("1500% left", nil),
        ("1,500% left", nil),
        ("72% left", 72),
        ("[████░] 0% left", 0),
        ("(100% left)", 100),
    ] as [(String, Int?)])
    func `Codex percent left reads only a complete number`(text: String, expected: Int?) {
        #expect(TextParsing.percentLeft(fromLine: "5h limit: \(text) (resets 14:05)") == expected)
    }

    /// Found by the malformed-percentage property: `1050% used` read the `050` and reported 50% left.
    @Test(arguments: [
        ("1050% used", nil),
        ("1,050% left", nil),
        ("12.5% used", 88),
        ("17% used", 83),
        ("17 % left", 17),
    ] as [(String, Int?)])
    func `Claude session percent reads only a complete number`(text: String, expected: Int?) {
        let snapshot = try? ClaudeStatusProbe.parse(text: """
        Current session
        █████████  \(text)
        Resets 11:30pm (Asia/Calcutta)
        Current week (all models)
        ██  4% used
        """)
        #expect(snapshot?.sessionPercentLeft == expected)
        #expect(snapshot?.weeklyPercentLeft == 96)
    }

    /// Found by Linux CI: `Range(_:in:)` returns nil there when a match ends inside a grapheme cluster, such as
    /// between the `\r` and `\n` of a CRLF line ending, so a CRLF Codex card lost its 5h and weekly rows on Linux
    /// while Darwin read them. Matches are now read by UTF-16 offset on both platforms.
    @Test
    func `TextParsing reads a match that ends inside a grapheme cluster`() {
        let crlf = "5h limit: [██░] 72% left (resets 14:05)\r\nWeekly limit: [██░] 91% left"
        let row = TextParsing.firstLine(matching: #"5h limit[^\n]*"#, text: crlf)
        #expect(row == "5h limit: [██░] 72% left (resets 14:05)\r")
        #expect(TextParsing.firstNumber(pattern: #"Credits:\s*([0-9]+)"#, text: "Credits: 75\u{20E3} credits") == 75)
    }

    /// Found by Linux CI with CRLF cards. A lone CR also ends a row now, as `ClaudeStatusProbe` splits rows;
    /// before, a CR-delimited 5h row ran on into the weekly row and reported the weekly reset as its own.
    @Test(arguments: ["\n", "\r\n", "\r"], [false, true])
    func `a Codex status card parses the same with LF, CRLF or CR line endings`(
        newline: String,
        bordered: Bool) throws
    {
        let now = try #require(CLIDates.calendar.date(from: DateComponents(year: 2026, month: 12, day: 11, hour: 12)))
        let rows = [
            ">_ OpenAI Codex (v0.63.0)",
            "5h limit:             [███████████████░░░░░] 72% left",
            "Weekly limit:         [██████████████████░░] 91% left (resets 09:30 on 15 Dec)",
            "Monthly credit limit: [████████████████░░░░] 80% left",
            "                      200 of 1,000 credits used",
            "Credits:              1,234.50 credits",
        ]
        let text = rows
            .map { bordered ? "│ " + $0.padding(toLength: 84, withPad: " ", startingAt: 0) + " │" : $0 }
            .joined(separator: newline)
        let expected = CodexFields(
            credits: 1234.5,
            fivePercent: 72,
            fiveReset: nil,
            fiveResetsAt: nil,
            weeklyPercent: 91,
            weeklyReset: "09:30 on 15 Dec)",
            weeklyResetsAt: CLIDates.calendar.date(from: DateComponents(
                year: 2026, month: 12, day: 15, hour: 9, minute: 30)),
            monthly: .init(limit: 1000, used: 200, remainingPercent: 80, resetsAt: nil))
        #expect(try CodexFields(CodexStatusProbe.parse(text: text, now: now)) == expected)
    }
}

// MARK: - Invariants

enum CLIInvariants {
    /// Box-drawing block (U+2500–U+257F): card borders, never part of a scraped value.
    static func containsBoxDrawing(_ text: String) -> Bool {
        text.unicodeScalars.contains { (0x2500...0x257F).contains($0.value) }
    }

    /// Scalar-level containment, so a value that starts with a combining mark still matches its source row.
    static func contains(_ text: String, _ part: String) -> Bool {
        let haystack = Array(text.unicodeScalars)
        let needle = Array(part.unicodeScalars)
        guard needle.count <= haystack.count else { return false }
        return (0...(haystack.count - needle.count)).contains { start in
            haystack[start..<(start + needle.count)].elementsEqual(needle)
        }
    }

    static func isCleanValue(_ text: String) -> Bool {
        !text.isEmpty && !self.containsBoxDrawing(text)
            && text == text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Complete, unsigned decimal numbers printed directly before a `%` (optionally across Unicode spaces).
    /// A digit run that continues a longer number, such as `500` in `1500%` or `5` in `12.5%`, is not one.
    static func printedPercents(in text: String) -> Set<Double> {
        let scalars = Array(text.unicodeScalars)
        var values: Set<Double> = []
        for (index, scalar) in scalars.enumerated() where scalar == "%" {
            var end = index
            while end > 0, scalars[end - 1].properties.generalCategory == .spaceSeparator {
                end -= 1
            }
            var start = end
            while start > 0, "0123456789.,".unicodeScalars.contains(scalars[start - 1]) {
                start -= 1
            }
            let slice = scalars[start..<end]
            if Self.isUnsignedDecimalToken(slice),
               let value = Double(String(String.UnicodeScalarView(slice)))
            {
                values.insert(value)
            }
        }
        return values
    }

    private static func isUnsignedDecimalToken(_ scalars: ArraySlice<UnicodeScalar>) -> Bool {
        guard let first = scalars.first,
              let last = scalars.last,
              isASCIIDigit(first),
              isASCIIDigit(last)
        else { return false }
        var seenDot = false
        for scalar in scalars {
            if Self.isASCIIDigit(scalar) {
                continue
            }
            if scalar == ".", !seenDot {
                seenDot = true
                continue
            }
            return false
        }
        return true
    }

    private static func isASCIIDigit(_ scalar: UnicodeScalar) -> Bool {
        scalar.value >= 0x30 && scalar.value <= 0x39
    }

    static func checkTextParsing(_ text: String, _ context: String) {
        let stripped = TextParsing.stripANSICodes(text)
        #expect(stripped.unicodeScalars.count <= text.unicodeScalars.count, "\(context)")
        if !text.unicodeScalars.contains("\u{1B}") {
            #expect(stripped == text, "\(context)")
        }
        let trimmed = TextParsing.textBeforeBoxBorder(text)
        #expect(!self.containsBoxDrawing(trimmed), "\(context)")
        #expect(TextParsing.textBeforeBoxBorder(trimmed) == trimmed, "\(context)")
        for line in stripped.components(separatedBy: "\n") {
            if let percent = TextParsing.percentLeft(fromLine: line) {
                #expect(self.printedPercents(in: line).contains(Double(percent)), "\(context) line \(line)")
            }
            if let reset = TextParsing.resetString(fromLine: line) {
                #expect(self.isCleanValue(reset) && self.contains(line, reset), "\(context) line \(line)")
            }
        }
        _ = ClaudeStatusProbe.parseResetDate(from: text, now: CLIDates.now)
    }

    /// Parses with the fixed `now`; returns nil after a typed rejection and records any other error. Checks
    /// that every value the parser reports is present in its own labeled row.
    @discardableResult
    static func checkCodex(_ text: String, _ context: String) -> CodexStatusSnapshot? {
        let snapshot: CodexStatusSnapshot
        do {
            snapshot = try CodexStatusProbe.parse(text: text, now: CLIDates.now)
        } catch is CodexStatusProbeError {
            return nil
        } catch {
            Issue.record("\(context): untyped Codex parser error \(error)")
            return nil
        }
        let clean = TextParsing.stripANSICodes(text)
        let rows: [(label: String, percent: Int?, reset: String?, resetsAt: Date?)] = [
            ("5h limit", snapshot.fiveHourPercentLeft, snapshot.fiveHourResetDescription, snapshot.fiveHourResetsAt),
            ("Weekly limit", snapshot.weeklyPercentLeft, snapshot.weeklyResetDescription, snapshot.weeklyResetsAt),
        ]
        for row in rows {
            let line = TextParsing.firstLine(matching: row.label + #"[^\n]*"#, text: clean)
            if let percent = row.percent {
                #expect(
                    line.map { self.printedPercents(in: $0).contains(Double(percent)) } == true,
                    "\(context): \(row.label) percent \(percent) is not printed in its row \(line ?? "nil")")
            }
            if let reset = row.reset {
                #expect(
                    self.isCleanValue(reset) && line.map { self.contains($0, reset) } == true,
                    "\(context): \(row.label) reset \(reset.debugDescription) is not clean text from its row")
            }
            if row.resetsAt != nil {
                #expect(row.reset != nil, "\(context): \(row.label) reset instant without reset text")
            }
        }
        if let credits = snapshot.credits {
            #expect(credits >= 0 && clean.range(of: "credits:", options: .caseInsensitive) != nil, "\(context)")
        }
        if let limit = snapshot.codexCreditLimit {
            #expect(limit.limit > 0 && limit.remainingPercent >= 0, "\(context)")
        }
        return snapshot
    }

    @discardableResult
    static func checkClaude(_ text: String, _ context: String) -> ClaudeStatusSnapshot? {
        let snapshot: ClaudeStatusSnapshot
        do {
            snapshot = try ClaudeStatusProbe.parse(text: text)
        } catch is ClaudeStatusProbeError {
            return nil
        } catch {
            Issue.record("\(context): untyped Claude parser error \(error)")
            return nil
        }
        let clean = TextParsing.stripANSICodes(text)
        // A Claude row reads `N% used` or `N% left`; either way the reported value derives from a printed N.
        let derivable = Set(self.printedPercents(in: clean).flatMap { value -> [Int] in
            let clamped = max(0, min(100, value))
            return [Int(clamped.rounded()), Int(max(0, min(100, 100 - clamped)).rounded())]
        })
        let percents = [snapshot.sessionPercentLeft, snapshot.weeklyPercentLeft, snapshot.opusPercentLeft]
            .compactMap(\.self) + snapshot.extraRateWindows.map { Int(100 - $0.window.usedPercent) }
        for percent in percents {
            #expect(derivable.contains(percent), "\(context): Claude percent \(percent) is not printed")
        }
        let resets = [
            snapshot.primaryResetDescription,
            snapshot.secondaryResetDescription,
            snapshot.opusResetDescription,
        ] + snapshot.extraRateWindows.map(\.window.resetDescription)
        for reset in resets.compactMap(\.self) {
            #expect(
                !reset.isEmpty && !self.containsBoxDrawing(reset) && reset.lowercased().hasPrefix("reset"),
                "\(context): Claude reset \(reset.debugDescription) is not clean reset text")
        }
        return snapshot
    }

    static func expectTruncation(_ actual: CodexFields, of truth: CodexFields?, _ context: String) {
        guard let truth else {
            Issue.record("\(context): a truncated capture parsed although the full card has no quota")
            return
        }
        #expect(actual.fivePercent == nil || actual.fivePercent == truth.fivePercent, "\(context)")
        #expect(actual.weeklyPercent == nil || actual.weeklyPercent == truth.weeklyPercent, "\(context)")
        #expect(self.isPrefix(actual.fiveReset, of: truth.fiveReset), "\(context)")
        #expect(self.isPrefix(actual.weeklyReset, of: truth.weeklyReset), "\(context)")
        #expect(actual.fiveResetsAt == nil || actual.fiveResetsAt == truth.fiveResetsAt, "\(context)")
        #expect(actual.weeklyResetsAt == nil || actual.weeklyResetsAt == truth.weeklyResetsAt, "\(context)")
        if let monthly = actual.monthly {
            #expect(monthly.limit == truth.monthly?.limit, "\(context)")
            #expect(monthly.resetsAt == nil || monthly.resetsAt == truth.monthly?.resetsAt, "\(context)")
        }
    }

    static func expectTruncation(_ actual: ClaudeFields, of truth: ClaudeFields?, _ context: String) {
        guard let truth else {
            Issue.record("\(context): a truncated capture parsed although the full panel has no quota")
            return
        }
        #expect(actual.session == nil || actual.session == truth.session, "\(context)")
        #expect(actual.weekly == nil || actual.weekly == truth.weekly, "\(context)")
        #expect(actual.opus == nil || actual.opus == truth.opus, "\(context)")
        // The parser closes an unbalanced parenthesis, so compare the texts without closing parentheses.
        let open = { (text: String?) in text?.replacingOccurrences(of: ")", with: "") }
        #expect(self.isPrefix(open(actual.sessionReset), of: open(truth.sessionReset)), "\(context)")
        #expect(self.isPrefix(open(actual.weeklyReset), of: open(truth.weeklyReset)), "\(context)")
        #expect(self.isPrefix(open(actual.opusReset), of: open(truth.opusReset)), "\(context)")
        for window in actual.extra {
            let original = truth.extra.first { $0.id == window.id }
            #expect(window.usedPercent == original?.usedPercent, "\(context)")
        }
    }

    private static func isPrefix(_ value: String?, of truth: String?) -> Bool {
        guard let value else { return true }
        return truth?.hasPrefix(value) == true
    }
}

// MARK: - Normalized fields

struct CodexFields: Equatable {
    struct Monthly: Equatable {
        var limit: Double
        var used: Double
        var remainingPercent: Double
        var resetsAt: Date?
    }

    var credits: Double?
    var fivePercent: Int?
    var fiveReset: String?
    var fiveResetsAt: Date?
    var weeklyPercent: Int?
    var weeklyReset: String?
    var weeklyResetsAt: Date?
    var monthly: Monthly?
}

extension CodexFields {
    init(_ snapshot: CodexStatusSnapshot) {
        self.init(
            credits: snapshot.credits,
            fivePercent: snapshot.fiveHourPercentLeft,
            fiveReset: snapshot.fiveHourResetDescription,
            fiveResetsAt: snapshot.fiveHourResetsAt,
            weeklyPercent: snapshot.weeklyPercentLeft,
            weeklyReset: snapshot.weeklyResetDescription,
            weeklyResetsAt: snapshot.weeklyResetsAt,
            monthly: snapshot.codexCreditLimit.map {
                Monthly(limit: $0.limit, used: $0.used, remainingPercent: $0.remainingPercent, resetsAt: $0.resetsAt)
            })
    }
}

struct ClaudeFields: Equatable {
    struct Extra: Equatable {
        var id: String
        var title: String
        var usedPercent: Double
        var resetDescription: String?
    }

    var session: Int?
    var weekly: Int?
    var opus: Int?
    var sessionReset: String?
    var weeklyReset: String?
    var opusReset: String?
    var extra: [Extra]
}

extension ClaudeFields {
    /// Quota fields only. Extra-window instants are resolved against the wall clock, so they are left out.
    init(_ snapshot: ClaudeStatusSnapshot) {
        self.init(
            session: snapshot.sessionPercentLeft,
            weekly: snapshot.weeklyPercentLeft,
            opus: snapshot.opusPercentLeft,
            sessionReset: snapshot.primaryResetDescription,
            weeklyReset: snapshot.secondaryResetDescription,
            opusReset: snapshot.opusResetDescription,
            extra: snapshot.extraRateWindows.map {
                Extra(
                    id: $0.id,
                    title: $0.title,
                    usedPercent: $0.window.usedPercent,
                    resetDescription: $0.window.resetDescription)
            })
    }
}

// MARK: - Generators

/// SplitMix64 with explicit range mapping, independent of the standard library's random algorithms.
struct PropertyRNG {
    static let seed: UInt64 = 0xC0DE_BA12_2026_1211
    private var state: UInt64

    init(property: UInt64, case index: Int) {
        self.state = Self.seed ^ (property << 40) ^ UInt64(index)
        _ = self.next()
    }

    mutating func next() -> UInt64 {
        self.state &+= 0x9E37_79B9_7F4A_7C15
        var mixed = self.state
        mixed = (mixed ^ (mixed >> 30)) &* 0xBF58_476D_1CE4_E5B9
        mixed = (mixed ^ (mixed >> 27)) &* 0x94D0_49BB_1331_11EB
        return mixed ^ (mixed >> 31)
    }

    mutating func int(_ range: ClosedRange<Int>) -> Int {
        range.lowerBound + Int(self.next() % UInt64(range.upperBound - range.lowerBound + 1))
    }

    mutating func chance(_ percent: Int) -> Bool {
        self.int(0...99) < percent
    }

    mutating func pick<T>(_ values: [T]) -> T {
        values[self.int(0...(values.count - 1))]
    }
}

enum CLIDates {
    static let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }()

    /// Mid-June keeps every generated reset clear of daylight-saving transitions in the host time zone.
    static let now = calendar.date(from: DateComponents(year: 2026, month: 6, day: 15, hour: 12))!

    static let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]

    static func pad(_ value: Int) -> String {
        value < 10 ? "0\(value)" : "\(value)"
    }

    /// A Codex bare reset time (`14:05` or `9:05`) and the instant `CodexStatusProbe` resolves it to.
    static func codexTime(_ rng: inout PropertyRNG) -> (text: String, date: Date) {
        let hour = rng.int(0...23)
        let minute = rng.int(0...59)
        let hourText = hour < 10 && rng.chance(50) ? "\(hour)" : self.pad(hour)
        let today = self.calendar.date(bySettingHour: hour, minute: minute, second: 0, of: self.now)!
        let date = today >= self.now ? today : self.calendar.date(byAdding: .day, value: 1, to: today)!
        return ("\(hourText):\(self.pad(minute))", date)
    }

    /// A Codex dated reset (`09:30 on 15 Dec` or `09:30 on Dec 15`) between one and `maxDays` days ahead.
    static func codexDate(_ rng: inout PropertyRNG, maxDays: Int) -> (text: String, date: Date) {
        let day = self.calendar.date(byAdding: .day, value: rng.int(1...maxDays), to: self.now)!
        let hour = rng.int(0...23)
        let minute = rng.int(0...59)
        let date = self.calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        let parts = self.calendar.dateComponents([.month, .day], from: date)
        let month = self.months[parts.month! - 1]
        let dayText = rng.chance(50) ? "\(parts.day!) \(month)" : "\(month) \(parts.day!)"
        return ("\(self.pad(hour)):\(self.pad(minute)) on \(dayText)", date)
    }
}

enum CLIFuzz {
    static let keywords = [
        "5h limit:", "Weekly limit:", "Credits:", "credits", "Monthly credit limit:", "of", "credits used",
        "resets", "Resets", "reset", "% left", "% used", "left", "used", "remaining", "Current session",
        "Current week (all models)", "Current week (Opus)", "Current week (Haiku)", "Curretsession", "Session",
        "Settings:", "Status", "Usage", "Loading usage data…", "Account:", "Org:", "Login method:",
        "fixture-user@example.com", "Claude Max", "data not available yet", "update available", "codex",
        "Failed to load usage data", "rate_limit_error", "{\"error\":", "on", "Dec", "Jun 18", "at", "pm",
        "(Europe/Paris)", "14:05", "9:5", "09:30 on 15 Dec", "[", "]", "(", ")", "|", "│", "%", "NaN", "-", ".",
        ",", "0", "7", "72", "100", "1500", "12.5", "1,234.50", "-5", "∞",
    ]

    static let escapes = [
        "\u{1B}[0m", "\u{1B}[1m", "\u{1B}[38;5;245m", "\u{1B}[2K", "\u{1B}[?25l", "\u{1B}[", "\u{1B}[38;5",
        "\u{1B}]0;title\u{07}", "\u{1B}(B", "\u{1B}", "\u{9B}31m",
    ]

    static let whitespace = [
        " ", "  ", "\t", "\n", "\r", "\r\n", "\u{00A0}", "\u{2007}", "\u{202F}", "\u{3000}", "\u{200B}",
        "\u{FEFF}", "\u{2028}", "\u{0085}",
    ]

    static let scalarRanges: [ClosedRange<UInt32>] = [
        0x00...0x1F, 0x20...0x7E, 0x80...0x2FF, 0x300...0x36F, 0x2500...0x257F, 0x2580...0x259F, 0x4E00...0x4FFF,
        0x1F300...0x1F6FF, 0xE000...0xE0FF, 0x0...0xD7FF, 0xE000...0x10FFFF,
    ]

    static func garbage(_ rng: inout PropertyRNG) -> String {
        switch rng.int(0...4) {
        case 0:
            let bytes = (0..<rng.int(0...400)).map { _ in UInt8(truncatingIfNeeded: rng.next()) }
            // Lossy on purpose: invalid UTF-8 becomes U+FFFD, as it does in a PTY capture.
            // swiftlint:disable:next optional_data_string_conversion
            return String(decoding: bytes, as: UTF8.self)
        case 1:
            return self.tokenSoup(&rng, maxTokens: 120, allowBoxDrawing: true)
        case 2:
            return self.mutated(
                CLIRender.render(CodexCard.random(&rng).rows, bordered: rng.chance(50), &rng), &rng)
        case 3:
            return self.mutated(
                CLIRender.render(ClaudePanel.random(&rng).rows, bordered: rng.chance(50), &rng), &rng)
        default:
            let codex = CLIRender.render(CodexCard.random(&rng).rows, bordered: rng.chance(50), &rng)
            let claude = CLIRender.render(ClaudePanel.random(&rng).rows, bordered: rng.chance(50), &rng)
            return self.mutated(rng.chance(50) ? codex + "\n" + claude : claude + "\n" + codex, &rng)
        }
    }

    static func tokenSoup(_ rng: inout PropertyRNG, maxTokens: Int, allowBoxDrawing: Bool) -> String {
        var result = ""
        for _ in 0..<rng.int(0...maxTokens) {
            result += self.token(&rng)
        }
        guard !allowBoxDrawing else { return result }
        return String(String.UnicodeScalarView(result.unicodeScalars.filter { !(0x2500...0x257F).contains($0.value) }))
    }

    static func token(_ rng: inout PropertyRNG) -> String {
        switch rng.int(0...9) {
        case 0...3: return rng.pick(self.keywords)
        case 4: return rng.pick(self.escapes)
        case 5, 6: return rng.pick(self.whitespace)
        case 7: return String(rng.int(0...9999))
        default:
            let range = rng.pick(self.scalarRanges)
            let value = range.lowerBound + UInt32(rng.int(0...Int(range.upperBound - range.lowerBound)))
            return Unicode.Scalar(value).map { String(Character($0)) } ?? "\u{FFFD}"
        }
    }

    static func padding(_ rng: inout PropertyRNG) -> String {
        (0..<rng.int(0...8)).map { _ in rng.chance(80) ? " " : rng.pick(["\u{00A0}", "\u{2007}", "\u{3000}"]) }
            .joined()
    }

    /// Cuts the text after a random number of Unicode scalars.
    static func truncated(_ text: String, _ rng: inout PropertyRNG) -> String {
        let scalars = Array(text.unicodeScalars)
        return String(String.UnicodeScalarView(scalars.prefix(rng.int(0...scalars.count))))
    }

    static func mutated(_ text: String, _ rng: inout PropertyRNG) -> String {
        var scalars = Array(text.unicodeScalars)
        for _ in 0..<rng.int(1...4) {
            let position = rng.int(0...scalars.count)
            switch rng.int(0...3) {
            case 0:
                let end = min(scalars.count, position + rng.int(1...12))
                scalars.removeSubrange(position..<end)
            case 1:
                scalars.insert(contentsOf: self.token(&rng).unicodeScalars, at: position)
            case 2:
                scalars = Array(scalars.prefix(position))
            default:
                let lines = String(String.UnicodeScalarView(scalars)).components(separatedBy: "\n")
                let duplicated = lines.isEmpty ? lines : lines + [rng.pick(lines)]
                scalars = Array(duplicated.joined(separator: "\n").unicodeScalars)
            }
        }
        return String(String.UnicodeScalarView(scalars))
    }
}

/// Lays out content rows as a plain capture or as a bordered TUI card, with random ANSI styling inserted at
/// arbitrary scalar positions, random padding (including Unicode spaces) and LF or CRLF line endings.
enum CLIRender {
    struct BorderStyle {
        let vertical: String
        let top: (String, String)
        let bottom: (String, String)
        let horizontal: String
    }

    static let borderStyles = [
        BorderStyle(vertical: "│", top: ("╭", "╮"), bottom: ("╰", "╯"), horizontal: "─"),
        BorderStyle(vertical: "┃", top: ("┏", "┓"), bottom: ("┗", "┛"), horizontal: "━"),
        BorderStyle(vertical: "║", top: ("╔", "╗"), bottom: ("╚", "╝"), horizontal: "═"),
    ]

    static let styles = [
        "\u{1B}[0m", "\u{1B}[1m", "\u{1B}[22m", "\u{1B}[2m", "\u{1B}[38;5;245m", "\u{1B}[39m", "\u{1B}[32m",
        "\u{1B}[1;36m", "\u{1B}[4m", "\u{1B}[K",
    ]

    /// Mostly LF, as terminals print, with CRLF (a PTY's ONLCR output) and lone CR rows mixed in.
    static let lineEndings = ["\n", "\n", "\n", "\n", "\n", "\n", "\n", "\r\n", "\r\n", "\r"]

    static func render(_ rows: [String], bordered: Bool, _ rng: inout PropertyRNG) -> String {
        let ansi = rng.chance(50)
        let newline = rng.pick(Self.lineEndings)
        let width = (rows.map(\.count).max() ?? 0) + rng.int(1...6)
        let style = rng.pick(self.borderStyles)
        let lead = String(repeating: " ", count: rng.int(1...2))
        let indent = String(repeating: " ", count: rng.int(0...3))
        var lines: [String] = []
        if bordered, rng.chance(60) {
            lines.append(style.top.0 + String(repeating: style.horizontal, count: width + lead.count) + style.top.1)
        }
        for row in rows {
            let styled = ansi ? self.styled(row, &rng) : row
            if bordered {
                let fill = (0..<(width - row.count)).map { _ in
                    rng.chance(90) ? " " : rng.pick(["\u{00A0}", "\u{2007}", "\u{3000}"])
                }.joined()
                let close = ansi && rng.chance(30) ? style.vertical + "\u{1B}[0m" : style.vertical
                lines.append(style.vertical + lead + styled + fill + close)
            } else {
                lines.append(indent + styled + String(repeating: " ", count: rng.int(0...2)))
            }
        }
        if bordered, rng.chance(60) {
            lines.append(style.bottom.0 + String(repeating: style.horizontal, count: width + lead.count)
                + style.bottom.1)
        }
        let prefix = ansi && rng.chance(50) ? "\u{1B}[?25l" : ""
        return prefix + lines.joined(separator: newline)
    }

    /// Inserts whole SGR sequences between the row's own scalars, never inside another escape sequence.
    private static func styled(_ row: String, _ rng: inout PropertyRNG) -> String {
        let scalars = Array(row.unicodeScalars)
        let cuts = (0..<rng.int(0...3)).map { _ in rng.int(0...scalars.count) }.sorted()
        var result = String.UnicodeScalarView()
        var start = 0
        for cut in cuts {
            result.append(contentsOf: scalars[start..<cut])
            result.append(contentsOf: rng.pick(self.styles).unicodeScalars)
            start = cut
        }
        result.append(contentsOf: scalars[start...])
        return String(result)
    }
}

/// A Codex `/status` card and the exact fields `CodexStatusProbe` must report for it.
struct CodexCard {
    struct Window {
        var percent: Int
        var reset: (text: String, date: Date)?
    }

    struct Monthly {
        var percent: Int
        var used: Int
        var limit: Int
        var grouped: Bool
        var reset: (text: String, date: Date)?
    }

    var header: [String]
    var five: Window?
    var weekly: Window?
    var monthly: Monthly?
    var credits: String?
    var gap: String
    var fivePercentText: String?

    static func random(_ rng: inout PropertyRNG, requireQuota: Bool = false) -> CodexCard {
        let headerRows = [
            ">_ OpenAI Codex (v0.63.0)", "", "Model:            gpt-5.1-codex (reasoning medium, summaries auto)",
            "Directory:        ~/fixture/project", "Account:          fixture-user@example.com (Plus)", "",
            "Context window:   100% left (0 used / 272K)",
        ]
        var card = CodexCard(
            header: headerRows.filter { _ in rng.chance(70) },
            gap: String(repeating: " ", count: rng.int(1...9)) + (rng.chance(15) ? "\u{00A0}" : ""))
        let window = { (rng: inout PropertyRNG, dated: Bool) -> Window in
            Window(
                percent: rng.int(0...100),
                reset: rng.chance(80) ? (dated ? CLIDates.codexDate(&rng, maxDays: 6) : CLIDates.codexTime(&rng)) : nil)
        }
        card.five = rng.chance(80) || requireQuota ? window(&rng, false) : nil
        card.weekly = rng.chance(80) ? window(&rng, true) : nil
        if rng.chance(25) {
            let limit = rng.pick([1000, 5000, 10000, 100_000, 250_000])
            card.monthly = Monthly(
                percent: rng.int(0...100),
                used: rng.int(0...limit),
                limit: limit,
                grouped: rng.chance(50),
                reset: rng.chance(80) ? CLIDates.codexDate(&rng, maxDays: 25) : nil)
        }
        if rng.chance(70) {
            let cents = rng.int(0...9_999_999)
            let grouped = rng.chance(50)
            card.credits = rng.chance(40)
                ? Self.number(cents / 100, grouped: grouped)
                : Self.number(cents / 100, grouped: grouped) + "." + CLIDates.pad(cents % 100)
        }
        return card
    }

    static func number(_ value: Int, grouped: Bool) -> String {
        guard grouped, value >= 1000 else { return String(value) }
        return self.number(value / 1000, grouped: true) + "," + String(String(value % 1000 + 1000).dropFirst())
    }

    var rows: [String] {
        var rows = self.header
        let bar = { (percent: Int) in
            "[" + String(repeating: "█", count: percent / 5) + String(repeating: "░", count: 20 - percent / 5) + "]"
        }
        let left = self.gap.hasSuffix("\u{00A0}") ? "\u{00A0}left" : " left"
        let reset = { (reset: (text: String, date: Date)?) in reset.map { " (resets \($0.text))" } ?? "" }
        if let five {
            let percent = self.fivePercentText ?? "\(five.percent)%"
            rows.append("5h limit:" + self.gap + bar(five.percent) + " " + percent + left + reset(five.reset))
        }
        if let weekly {
            rows.append("Weekly limit:" + self.gap + bar(weekly.percent) + " \(weekly.percent)%" + left
                + reset(weekly.reset))
        }
        if let monthly {
            rows.append("Monthly credit limit:" + self.gap + bar(monthly.percent) + " \(monthly.percent)%" + left
                + reset(monthly.reset))
            rows.append(String(repeating: " ", count: 18) + Self.number(monthly.used, grouped: monthly.grouped)
                + " of " + Self.number(monthly.limit, grouped: monthly.grouped) + " credits used")
        }
        if let credits {
            rows.append("Credits:" + self.gap + credits + " credits")
        }
        return rows
    }

    var creditsValue: Double? {
        self.credits.flatMap { Double($0.replacingOccurrences(of: ",", with: "")) }
    }

    /// nil when the card has no quota rows and no credits, which `CodexStatusProbe` rejects.
    var expectedFields: CodexFields? {
        guard self.five != nil || self.weekly != nil || self.monthly != nil || self.credits != nil else { return nil }
        return CodexFields(
            credits: self.creditsValue,
            fivePercent: self.five?.percent,
            fiveReset: self.five?.reset.map { $0.text + ")" },
            fiveResetsAt: self.five?.reset?.date,
            weeklyPercent: self.weekly?.percent,
            weeklyReset: self.weekly?.reset.map { $0.text + ")" },
            weeklyResetsAt: self.weekly?.reset?.date,
            monthly: self.monthly.map {
                CodexFields.Monthly(
                    limit: Double($0.limit),
                    used: Double($0.used),
                    remainingPercent: Double($0.percent),
                    resetsAt: $0.reset?.date)
            })
    }
}

/// A Claude `/usage` panel and the exact quota fields `ClaudeStatusProbe` must report for it.
struct ClaudePanel {
    struct Window {
        var label: String
        var percent: Int
        var keyword: String
        var reset: String?

        var percentLeft: Int {
            self.keyword == "used" ? 100 - self.percent : self.percent
        }
    }

    var header: Bool
    var session: Window?
    var weekly: Window?
    var opus: Window?
    var scoped: Window?
    var sessionPercentText: String?

    static func random(_ rng: inout PropertyRNG, requireQuota: Bool = false) -> ClaudePanel {
        let window = { (rng: inout PropertyRNG, label: String) in
            Window(
                label: label,
                percent: rng.int(0...100),
                keyword: rng.pick(["used", "used", "left", "remaining"]),
                reset: rng.chance(80) ? Self.reset(&rng) : nil)
        }
        return ClaudePanel(
            header: rng.chance(70),
            session: rng.chance(85) || requireQuota ? window(&rng, "Current session") : nil,
            weekly: rng.chance(80) ? window(&rng, "Current week (all models)") : nil,
            opus: rng.chance(35)
                ? window(&rng, rng.pick(["Current week (Opus)", "Current week (Sonnet only)", "Current week (Sonnet)"]))
                : nil,
            scoped: rng.chance(25) ? window(&rng, "Current week (Haiku)") : nil)
    }

    static func reset(_ rng: inout PropertyRNG) -> String {
        let zone = rng.chance(75)
            ? " (" + rng.pick(["Europe/Vienna", "Asia/Calcutta", "America/New_York", "Europe/Paris"]) + ")"
            : ""
        let hour = "\(rng.int(1...12))" + (rng.chance(50) ? ":" + CLIDates.pad(rng.int(0...59)) : "")
            + rng.pick(["am", "pm"])
        let day = rng.pick(CLIDates.months) + " \(rng.int(1...28))"
        switch rng.int(0...2) {
        case 0: return "Resets \(hour)\(zone)"
        case 1: return "Resets \(day) at \(hour)\(zone)"
        default: return "Resets \(day)\(zone)"
        }
    }

    var rows: [String] {
        var rows = self.header ? ["Settings:  Status   Config   Usage", ""] : []
        let blocks = [self.session, self.weekly, self.opus, self.scoped]
        for (index, block) in blocks.enumerated() {
            guard let block else { continue }
            let percent = index == 0 ? (self.sessionPercentText ?? "\(block.percent)%") : "\(block.percent)%"
            rows.append(block.label)
            rows.append(String(repeating: "█", count: block.percent / 4) + "  " + percent + " " + block.keyword)
            if let reset = block.reset {
                rows.append(reset)
            }
            rows.append("")
        }
        return rows + ["Esc to cancel"]
    }

    /// nil when the panel has no quota window, which `ClaudeStatusProbe` rejects.
    var expectedFields: ClaudeFields? {
        guard self.session != nil || self.weekly != nil || self.opus != nil || self.scoped != nil else { return nil }
        return ClaudeFields(
            session: self.session?.percentLeft,
            weekly: self.weekly?.percentLeft,
            opus: self.opus?.percentLeft,
            sessionReset: self.session?.reset,
            weeklyReset: self.weekly?.reset,
            opusReset: self.opus?.reset,
            extra: self.scoped.map { scoped in
                [ClaudeFields.Extra(
                    id: "claude-weekly-scoped-haiku",
                    title: "Haiku only",
                    usedPercent: Double(100 - scoped.percentLeft),
                    resetDescription: scoped.reset ?? self.weekly?.reset)]
            } ?? [])
    }
}

/// Malformed percentage text in place of a well-formed `N%`.
struct MalformedPercent: CustomStringConvertible {
    enum Kind: CaseIterable {
        case notANumber, missingPercentSign, negative, overHundred, fourDigits, grouped, decimal
    }

    let kind: Kind
    let value: Int

    static func random(_ rng: inout PropertyRNG) -> MalformedPercent {
        let kind = rng.pick(Kind.allCases)
        switch kind {
        case .overHundred: return MalformedPercent(kind: kind, value: rng.int(101...999))
        case .fourDigits, .grouped: return MalformedPercent(kind: kind, value: rng.int(1000...9999))
        default: return MalformedPercent(kind: kind, value: rng.int(0...99))
        }
    }

    var text: String {
        switch self.kind {
        case .notANumber: "NaN%"
        case .missingPercentSign: "\(self.value)"
        case .negative: "-\(self.value)%"
        case .overHundred, .fourDigits: "\(self.value)%"
        case .grouped: CodexCard.number(self.value, grouped: true) + "%"
        case .decimal: "\(self.value).5%"
        }
    }

    var description: String {
        "\(self.kind) \(self.text)"
    }

    /// Codex prints whole percentages. A dash before the digits is read as a separator, not a sign, and an
    /// out-of-range value passes through unclamped (`UsageFetcher.makeTTYWindow` clamps the used percent).
    var codexPercentLeft: Int? {
        switch self.kind {
        case .negative, .overHundred: self.value
        case .notANumber, .missingPercentSign, .fourDigits, .grouped, .decimal: nil
        }
    }

    /// Claude clamps to 0–100 and rounds decimals; a partial number such as `050` in `1050%` is never read.
    func claudePercentLeft(keyword: String) -> Int? {
        let printed: Double
        switch self.kind {
        case .notANumber, .missingPercentSign, .fourDigits, .grouped: return nil
        case .negative, .overHundred: printed = Double(self.value)
        case .decimal: printed = Double(self.value) + 0.5
        }
        let clamped = max(0, min(100, printed))
        return Int((keyword == "used" ? 100 - clamped : clamped).rounded())
    }
}
