import CodexBarCore
import Foundation
import Testing

@Suite(.serialized)
struct UsageFormatterLinuxTests {
    @Test
    func `rate-window formatting uses the standalone English fallback`() {
        UsageFormatter.clearLocalizationProvider()
        UsageFormatter.clearLocaleProvider()

        #expect(UsageFormatter.usageLine(remaining: 25, used: 75, showUsed: false) == "25% left")
        #expect(UsageFormatter.usageLine(remaining: 25, used: 75, showUsed: true) == "75% used")
        #expect(UsageFormatter.usageLine(remaining: 0.75, used: 99.25, showUsed: false) == "<1% left")
    }

    @Test
    func `figures from different days do not read as the same update time`() {
        UsageFormatter.clearLocalizationProvider()
        UsageFormatter.clearLocaleProvider()
        // Noon UTC in January, so no time zone changes its clock between these days.
        let now = Date(timeIntervalSince1970: 1_768_478_400)
        let twoDaysOld = UsageFormatter.updatedString(from: now.addingTimeInterval(-2 * 86400), now: now)
        let threeDaysOld = UsageFormatter.updatedString(from: now.addingTimeInterval(-3 * 86400), now: now)

        #expect(twoDaysOld.contains("Jan"))
        #expect(twoDaysOld != threeDaysOld)
    }
}
