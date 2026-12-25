import Foundation
extension UsageStore {
    /// Refreshes that repeat the same usage only move the open hour's timestamps.
    static func differsOnlyInOpenHourTimestamps(
        _ original: [PlanUtilizationSeriesHistory],
        _ updated: [PlanUtilizationSeriesHistory]) -> Bool
    {
        original.count == updated.count && zip(original, updated).allSatisfy { old, new in
            guard old.name == new.name, old.windowMinutes == new.windowMinutes,
                  old.entries.count == new.entries.count,
                  let oldLast = old.entries.last, let newLast = new.entries.last
            else { return false }
            return self.planUtilizationHourBucket(for: oldLast.capturedAt)
                == self.planUtilizationHourBucket(for: newLast.capturedAt)
                && oldLast.usedPercent == newLast.usedPercent
                && (oldLast.resetsAt == nil) == (newLast.resetsAt == nil)
                && old.entries.dropLast() == new.entries.dropLast()
        }
    }
}
