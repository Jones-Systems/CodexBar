import CodexBarCore
import Foundation

enum SpendDashboardSource { static let scanDays = 365 }

let calendar: Calendar = { var c = Calendar(identifier: .gregorian); c.timeZone = TimeZone(identifier: "America/New_York")!; return c }()
let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 25, hour: 12))!
let today = calendar.startOfDay(for: now)
let keys: [String] = (0..<365).map { off in
    let c = calendar.dateComponents([.year, .month, .day], from: calendar.date(byAdding: .day, value: -off, to: today)!)
    return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
}
func entry(_ key: String, _ models: Int, _ scale: Int) -> CostUsageDailyReport.Entry {
    let b = (0..<models).map { m in
        CostUsageDailyReport.ModelBreakdown(modelName: "model-\(m)", costUSD: 1.25, totalTokens: 1000 * scale,
            inputTokens: 600 * scale, outputTokens: 400 * scale)
    }
    return CostUsageDailyReport.Entry(date: key, inputTokens: 600 * scale * models, outputTokens: 400 * scale * models,
        totalTokens: 1000 * scale * models, costUSD: 1.25 * Double(models), modelsUsed: nil, modelBreakdowns: b)
}
func input(_ id: String, provider: UsageProvider, projects: Int, activeDays: Int) -> SpendDashboardModel.ProviderInput {
    let daily = keys.map { entry($0, 4, 10) }
    let projs = (0..<projects).map { p in
        CostUsageProjectBreakdown(name: "proj-\(p)", path: "/x/proj-\(p)", totalTokens: 1, totalCostUSD: 1,
            daily: (0..<activeDays).map { entry(keys[($0 * 7 + p) % 365], 2, 1) }, modelBreakdowns: nil)
    }
    let snap = CostUsageTokenSnapshot(sessionTokens: nil, sessionCostUSD: nil,
        last30DaysTokens: daily.reduce(0) { $0 + ($1.totalTokens ?? 0) },
        last30DaysCostUSD: daily.reduce(0) { $0 + ($1.costUSD ?? 0) },
        historyDays: 365, daily: daily, projects: projs, updatedAt: now)
    return .init(id: id, provider: provider, displayName: id, snapshot: snap)
}
func revision(_ label: String, _ inputs: [SpendDashboardModel.ProviderInput]) {
    let t = clock(); var n = 0
    for _ in 0..<10 { for i in inputs where i.provider == .claude { n += snapshotRevision(i.snapshot).count } }
    print(label, String(format: "claude snapshotRevision=%.1f ms", Double(clock() - t) / Double(CLOCKS_PER_SEC) * 100), n)
}
func run(_ label: String, _ inputs: [SpendDashboardModel.ProviderInput]) {
    var best = Double.infinity, sum = 0.0
    var last: SpendDashboardModel?
    for _ in 0..<10 {
        let t = clock()
        last = SpendDashboardModel.build(inputs: inputs, requestedDays: 30, now: now, calendar: calendar, preferredCurrencyCode: "USD")
        let d = Double(clock() - t) / Double(CLOCKS_PER_SEC); best = min(best, d); sum += d
    }
    let g = last!.groups.first
    print(label, String(format: "best=%.1f ms mean=%.1f ms", best * 1000, sum * 100),
          "cost=\(g?.totalCost ?? -1) tokens=\(g?.totalTokens ?? -1) projects=\(g?.projects.count ?? -1) activity=\(last!.tokenActivity.filter { $0.totalTokens != nil }.count) hash=\(String(describing: last!).utf8.reduce(UInt64(5381)) { ($0 &* 33) &+ UInt64($1) })")
}
run("1 codex + 1 claude, no projects     ", [input("codex:a", provider: .codex, projects: 0, activeDays: 0), input("claude", provider: .claude, projects: 0, activeDays: 0)])
run("1 codex + 1 claude, 20 proj x 40 day", [input("codex:a", provider: .codex, projects: 20, activeDays: 40), input("claude", provider: .claude, projects: 20, activeDays: 40)])
run("5 codex + 1 claude, 20 proj x 40 day", (0..<5).map { input("codex:\($0)", provider: .codex, projects: 20, activeDays: 40) } + [input("claude", provider: .claude, projects: 20, activeDays: 40)])
revision("claude, 20 proj x 40 day", [input("claude", provider: .claude, projects: 20, activeDays: 40)])
