import Foundation
// copied verbatim: SpendDashboardModel.swift:996-1000 and 1014-1017, ShareStatsPayload.swift:322 and 372-379
func bounds(days: Int, now: Date, calendar: Calendar) -> ClosedRange<Date> {
    let end = calendar.startOfDay(for: now)
    let start = calendar.date(byAdding: .day, value: -(days - 1), to: end) ?? end
    return start...end
}
func chartDomain(bounds: ClosedRange<Date>, calendar: Calendar) -> ClosedRange<Date> {
    let end = calendar.date(byAdding: .day, value: 1, to: bounds.upperBound) ?? bounds.upperBound
    return bounds.lowerBound...end
}
func dataThrough(_ date: Date, calendar: Calendar = .current) -> String {
    let formatter = DateFormatter()
    formatter.calendar = calendar
    formatter.timeZone = calendar.timeZone
    formatter.locale = Locale(identifier: "en_US")
    formatter.setLocalizedDateFormatFromTemplate("MMM d, yyyy")
    return formatter.string(from: date)
}
var cal = Calendar(identifier: .gregorian); cal.timeZone = TimeZone(identifier: "America/New_York")!
for s in ["2026-12-25T15:00:00Z", "2026-12-26T04:59:00Z", "2026-03-08T17:00:00Z", "2026-11-01T17:00:00Z"] {
    let now = ISO8601DateFormatter().date(from: s)!
    let periodEnd = chartDomain(bounds: bounds(days: 30, now: now, calendar: cal), calendar: cal).upperBound
    print("now:", dataThrough(now, calendar: cal), "| card says DATA THROUGH", dataThrough(periodEnd, calendar: cal),
          "| with -1s:", dataThrough(periodEnd.addingTimeInterval(-1), calendar: cal))
}
