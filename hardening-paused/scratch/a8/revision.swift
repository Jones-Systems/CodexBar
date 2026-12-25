import CodexBarCore
import Crypto
import Foundation

    func snapshotRevision(_ snapshot: CostUsageTokenSnapshot) -> String {
        var encoder = SpendDashboardSnapshotRevisionEncoder()
        encoder.append(snapshot.currencyCode)
        encoder.append(snapshot.historyDays)
        encoder.append(snapshot.historyCoverageIsEstablished)
        encoder.append(snapshot.updatedAt.timeIntervalSinceReferenceDate)
        encoder.append(snapshot.last30DaysTokens)
        encoder.append(snapshot.last30DaysCostUSD)
        encoder.append(snapshot.daily.count)
        for entry in snapshot.daily {
            encoder.append(entry.date)
            encoder.append(entry.inputTokens)
            encoder.append(entry.cacheReadTokens)
            encoder.append(entry.cacheCreationTokens)
            encoder.append(entry.outputTokens)
            encoder.append(entry.totalTokens)
            encoder.append(entry.requestCount)
            encoder.append(entry.costUSD)
            encoder.append(entry.modelBreakdowns?.count)
            for breakdown in entry.modelBreakdowns ?? [] {
                encoder.append(breakdown.modelName)
                encoder.append(breakdown.totalTokens)
                encoder.append(breakdown.requestCount)
                encoder.append(breakdown.costUSD)
                encoder.append(breakdown.standardCostUSD)
                encoder.append(breakdown.priorityCostUSD)
                encoder.append(breakdown.standardTokens)
                encoder.append(breakdown.priorityTokens)
            }
        }
        encoder.append(snapshot.hourly.count)
        for entry in snapshot.hourly {
            encoder.append(entry.hour.timeIntervalSinceReferenceDate)
            encoder.append(entry.totalTokens)
            encoder.append(entry.costUSD)
        }
        encoder.append(snapshot.projects.count)
        encoder.append(snapshot.sessions.count)
        for project in snapshot.projects {
            encoder.append(project.name)
            encoder.append(project.path ?? "")
            encoder.append(project.totalTokens)
            encoder.append(project.totalCostUSD)
            encoder.append(project.daily.count)
            for entry in project.daily {
                encoder.append(entry.date)
                encoder.append(entry.costUSD)
                encoder.append(entry.totalTokens)
                encoder.append(entry.inputTokens)
                encoder.append(entry.outputTokens)
            }
            if let breakdowns = project.modelBreakdowns {
                encoder.append(breakdowns.count)
                for breakdown in breakdowns {
                    encoder.append(breakdown.modelName)
                    encoder.append(breakdown.costUSD)
                    encoder.append(breakdown.totalTokens)
                }
            } else {
                encoder.append(0)
            }
        }
        for session in snapshot.sessions {
            encoder.append(session.sessionID)
            encoder.append(session.lastActivity.timeIntervalSinceReferenceDate)
            encoder.append(session.totalTokens)
            encoder.append(session.costUSD)
            encoder.append(session.requestCount)
            encoder.append(session.modelBreakdowns.count)
            for breakdown in session.modelBreakdowns {
                encoder.append(breakdown.modelName)
                encoder.append(breakdown.costUSD)
                encoder.append(breakdown.totalTokens)
            }
        }
        return encoder.finalize()
    }

struct SpendDashboardSnapshotRevisionEncoder {
    private var hasher = SHA256()

    mutating func append(_ value: String) {
        let data = Data(value.utf8)
        self.append(UInt64(data.count))
        self.hasher.update(data: data)
    }

    mutating func append(_ value: Int) {
        self.append(UInt64(bitPattern: Int64(value)))
    }

    mutating func append(_ value: Int?) {
        guard let value else {
            self.appendPresence(false)
            return
        }
        self.appendPresence(true)
        self.append(value)
    }

    mutating func append(_ value: Bool) {
        self.appendPresence(value)
    }

    mutating func append(_ value: Double) {
        self.append(value.bitPattern)
    }

    mutating func append(_ value: Double?) {
        guard let value else {
            self.appendPresence(false)
            return
        }
        self.appendPresence(true)
        self.append(value)
    }

    mutating func finalize() -> String {
        self.hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    private mutating func appendPresence(_ isPresent: Bool) {
        var byte: UInt8 = isPresent ? 1 : 0
        withUnsafeBytes(of: &byte) { bytes in
            self.hasher.update(data: Data(bytes))
        }
    }

    private mutating func append(_ value: UInt64) {
        var value = value.bigEndian
        withUnsafeBytes(of: &value) { bytes in
            self.hasher.update(data: Data(bytes))
        }
    }
}

