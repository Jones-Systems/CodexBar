import CodexBarCore
import Foundation
import Testing

/// Cross-platform tests for the OpenAI dashboard text parser.
///
/// The dashboard renders reset countdowns like "Resets Wednesday at 3pm". The parser
/// converts a textual weekday into the next occurrence of that weekday so it can be
/// formatted into a concrete `Date`. These tests pin down full-weekday-name coverage
/// because the underlying regex previously missed "Wednesday" and "Saturday" (their
/// abbreviations were not long enough to combine with the optional "day" suffix).
@Suite
struct OpenAIDashboardParserLinuxTests {
    private static func fixedNow() -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 0)!
        // 2026-05-21 is a Thursday in the Gregorian calendar; using a fixed anchor keeps
        // the test deterministic regardless of when it executes.
        return calendar.date(from: DateComponents(year: 2026, month: 5, day: 21))!
    }

    private static func body(forWeekday weekday: String) -> String {
        """
        5h limit
        50% remaining
        Resets \(weekday)
        """
    }

    @Test
    func parsesResetLineForEveryFullWeekdayName() {
        let now = Self.fixedNow()
        for weekday in ["Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday", "Sunday"] {
            let result = OpenAIDashboardParser.parseRateLimits(
                bodyText: Self.body(forWeekday: weekday),
                now: now)
            #expect(
                result.primary?.resetsAt != nil,
                "Expected a parsed resetsAt for weekday \(weekday)")
        }
    }

    @Test
    func parsesResetLineForLowercaseWednesday() {
        let now = Self.fixedNow()
        let result = OpenAIDashboardParser.parseRateLimits(
            bodyText: Self.body(forWeekday: "wednesday"),
            now: now)
        #expect(result.primary?.resetsAt != nil)
    }

    @Test
    func parsesResetLineForLowercaseSaturday() {
        let now = Self.fixedNow()
        let result = OpenAIDashboardParser.parseRateLimits(
            bodyText: Self.body(forWeekday: "saturday"),
            now: now)
        #expect(result.primary?.resetsAt != nil)
    }

    @Test
    func `reset labels preserve the year across New Year and recent times stay in the same year`() throws {
        let calendar = Calendar(identifier: .gregorian)
        func local(_ year: Int, _ month: Int, _ day: Int, _ hour: Int) throws -> Date {
            try #require(calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour)))
        }
        let now = try local(2026, 12, 31, 23)
        for (label, day) in [("Jan 2", 2), ("1/2", 2), ("tomorrow", 1), ("Fri", 1)] {
            let result = OpenAIDashboardParser.parseRateLimits(
                bodyText: Self.body(forWeekday: "\(label) 2:00 PM"), now: now)
            let reset = try #require(result.primary?.resetsAt)
            #expect(try reset == local(2027, 1, day, 14))
            #expect(reset > now)
        }
        // The page can render before midnight and be read after it.
        let newYear = try local(2027, 1, 1, 0)
        for (label, year, month, day) in [
            ("Dec 31", 2026, 12, 31), ("12/31", 2026, 12, 31), ("Jan 1", 2027, 1, 1), ("Jan 7", 2027, 1, 7),
            ("12/31/2027", 2027, 12, 31), ("tomorrow", 2027, 1, 2), ("Thu", 2027, 1, 7),
        ] {
            let result = OpenAIDashboardParser.parseRateLimits(
                bodyText: Self.body(forWeekday: "\(label) 2:00 PM"), now: newYear)
            #expect(try result.primary?.resetsAt == local(year, month, day, 14))
        }
        let summer = try local(2026, 7, 10, 15)
        for (label, year, day) in [
            ("Jul 9", 2026, 9), ("7/9", 2026, 9), ("Jul 10", 2026, 10),
            ("Jul 11", 2026, 11), ("7/1/2025", 2025, 1),
        ] {
            let result = OpenAIDashboardParser.parseRateLimits(
                bodyText: Self.body(forWeekday: "\(label) 2:00 PM"), now: summer)
            #expect(try result.primary?.resetsAt == local(year, 7, day, 14))
        }
    }
}
