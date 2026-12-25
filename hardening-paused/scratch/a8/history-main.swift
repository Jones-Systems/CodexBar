import Foundation
typealias E = PlanUtilizationHistoryEntry
func series(_ name: PlanUtilizationSeriesName,_ minutes:Int, days:Int, end: Date)->PlanUtilizationSeriesHistory {
  let n = days*24
  var out:[E]=[]
  for i in 0..<n {
    let t = end.addingTimeInterval(-Double(n-i)*3600 + 0.123)
    let w = Double(minutes)*60
    let reset = Date(timeIntervalSince1970: (floor(t.timeIntervalSince1970/w)+1)*w)
    let used = min(100, floor((w - reset.timeIntervalSince(t))/w*100))
    out.append(E(capturedAt:t, usedPercent:used, resetsAt:reset))
  }
  return .init(name:name, windowMinutes:minutes, entries:out)
}
let dir = URL(fileURLWithPath: "/tmp/planhist"); try? FileManager.default.removeItem(at: dir)
let store = PlanUtilizationHistoryStore(directoryURL: dir)
let hourStart = Date(timeIntervalSince1970: floor(Date().timeIntervalSince1970/3600)*3600)
func cpu()->Double{ Double(clock())/Double(CLOCKS_PER_SEC) }
for gated in [false, true] {
print(gated ? "AFTER" : "BEFORE")
for (codexAccounts, claudeAccounts, days) in [(1,1,60),(1,1,365),(5,3,60),(5,3,365)] {
  var codex = PlanUtilizationHistoryBuckets(), claude = PlanUtilizationHistoryBuckets()
  for a in 0..<codexAccounts { codex.setHistories([series(.session,300,days:days,end:hourStart),series(.weekly,10080,days:days,end:hourStart)], for:"acct-\(a)-0123456789abcdef0123456789abcdef") }
  for a in 0..<claudeAccounts { claude.setHistories([series(.session,300,days:days,end:hourStart),series(.weekly,10080,days:days,end:hourStart),series(.opus,10080,days:days,end:hourStart)], for:"acct-\(a)-0123456789abcdef0123456789abcdef") }
  var all:[ProviderInstanceID:PlanUtilizationHistoryBuckets]=[UsageProvider.codex.instanceID:codex, UsageProvider.claude.instanceID:claude]
  // 12 idle refreshes within one hour: nothing changes at the provider
  let key="acct-0-0123456789abcdef0123456789abcdef"
  let sReset=hourStart.addingTimeInterval(7200), wReset=hourStart.addingTimeInterval(86400)
  var saves=0, bytes=0, main=0.0, wall=0.0, cpuT=0.0
  for tick in 0..<12 {
    let now=hourStart.addingTimeInterval(Double(tick)*300+1.5)
    for p in [UsageProvider.codex,.claude] {
      let t0=Date()
      var b=all[p.instanceID]!; let orig=b
      let h=b.histories(for:key)
      let samples=[UsageStore.PlanUtilizationSeriesSample(name:.session,windowMinutes:300,entry:E(capturedAt:now,usedPercent:0,resetsAt:sReset)),
                   .init(name:.weekly,windowMinutes:10080,entry:E(capturedAt:now,usedPercent:42,resetsAt:wReset))]
      let u=UsageStore.updatedPlanUtilizationHistories(existingHistories:h,samples:samples) ?? h
      if u != h { b.setHistories(u,for:key) }
      let changed0 = b != orig
      if changed0 { all[p.instanceID]=b }
      let changed = changed0 && !(gated && UsageStore.differsOnlyInOpenHourTimestamps(h, u))
      main+=Date().timeIntervalSince(t0)
      if changed {
        all[p.instanceID]=b
        let before = [UsageProvider.codex,.claude].map{ (try? FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent($0.rawValue+".json").path)[.systemFileNumber] as? Int) ?? -1 }
        let c0=cpu(), w0=Date(); store.save(all); wall+=Date().timeIntervalSince(w0); cpuT+=cpu()-c0; saves+=1
        for (i,q) in [UsageProvider.codex,.claude].enumerated() {
          let at=try! FileManager.default.attributesOfItem(atPath: dir.appendingPathComponent(q.rawValue+".json").path)
          if (at[.systemFileNumber] as! Int) != before[i] { bytes+=(at[.size] as! Int) }
        }
      }
    }
  }
  print("codex \(codexAccounts) acct, claude \(claudeAccounts) acct, \(days) days: saves=\(saves) rewritten=\(bytes/1_000_000) MB  cpu=\(String(format:"%.2f",cpuT)) s  main-actor=\(String(format:"%.3f",main)) s  -> per day \(bytes*24/1_000_000) MB, \(String(format:"%.0f",cpuT*24)) s cpu")
}

}
// Equivalence: the same random two-day run through both rules must leave the same files once a real change is saved.
struct LCG: RandomNumberGenerator { var s: UInt64; mutating func next() -> UInt64 { s = s &* 6364136223846793005 &+ 1442695040888963407; return s ^ (s >> 29) } }
var mismatches = 0, savesOld = 0, savesNew = 0
for seed in 0..<200 {
  var rng = LCG(s: UInt64(seed) &* 7919 &+ 1)
  let start = Date(timeIntervalSince1970: 1_790_000_000)
  var hist: [PlanUtilizationSeriesHistory] = []
  var diskOld: [PlanUtilizationSeriesHistory] = [], diskNew: [PlanUtilizationSeriesHistory] = []
  var used = 5.0, t = start
  var reset: Date? = start.addingTimeInterval(9000)
  for step in 0..<400 {
    t = t.addingTimeInterval(Double.random(in: 60...900, using: &rng))
    if step == 399 { used = min(100, used + 1); t = t.addingTimeInterval(3600) }
    else if Int.random(in: 0..<6, using: &rng) == 0 { used = min(100, used + Double(Int.random(in: 1...4, using: &rng))) }
    if let r = reset, t >= r { reset = r.addingTimeInterval(18000); used = 0 }
    let jitter = Double.random(in: -30...30, using: &rng)
    let shown: Date? = Int.random(in: 0..<20, using: &rng) == 0 ? nil : reset?.addingTimeInterval(jitter)
    let sample = UsageStore.PlanUtilizationSeriesSample(name: .session, windowMinutes: 300, entry: E(capturedAt: t, usedPercent: used, resetsAt: shown))
    let updated = UsageStore.updatedPlanUtilizationHistories(existingHistories: hist, samples: [sample]) ?? hist
    guard updated != hist else { continue }
    savesOld += 1; diskOld = updated
    if !UsageStore.differsOnlyInOpenHourTimestamps(hist, updated) { savesNew += 1; diskNew = updated }
    // At every point the skipped file may lag only in the newest entry's timestamps.
    let lagOK = diskNew.isEmpty || (diskNew[0].entries.count == updated[0].entries.count
      && diskNew[0].entries.dropLast() == updated[0].entries.dropLast()
      && diskNew[0].entries.last!.usedPercent == updated[0].entries.last!.usedPercent
      && abs(diskNew[0].entries.last!.capturedAt.timeIntervalSince(updated[0].entries.last!.capturedAt)) < 3600)
    if !lagOK { mismatches += 1 }
    hist = updated
  }
  if diskOld != diskNew { mismatches += 1 }
}
print("equivalence: 200 random runs x 400 refreshes, mismatches=\(mismatches), saves old=\(savesOld) new=\(savesNew)")
