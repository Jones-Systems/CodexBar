import CodexBarCore
import Foundation
import Testing

struct ZZScratchResetTests {
    @Test
    func `dump`() throws {
        guard let out = ProcessInfo.processInfo.environment["ZZ_OUT"] else { return }
        let months = ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"]
        var seed: UInt64 = 42
        func r(_ n: Int) -> Int { seed = seed &* 6364136223846793005 &+ 1442695040888963407; return Int((seed >> 33) % UInt64(n)) }
        let zones = ["", " (America/New_York)", " (Asia/Kolkata)", " (Europe/London)", " (Australia/Lord_Howe)",
                     " (America/Sao_Paulo)", " (UTC)", " (Pacific/Apia)", " (PST)", " (Nope/Zone)", " (America/St_Johns)"]
        var lines: [String] = []
        for i in 0..<6000 {
            let h = r(12) + 1, m = r(60), ap = ["am", "pm"][r(2)], mon = months[r(12)], d = r(31) + 1, y = 2024 + r(6)
            let hh = r(2) == 0 ? "\(h):\(String(format: "%02d", m))\(ap)" : "\(h)\(ap)"
            let body = switch r(7) {
            case 0: "Resets \(hh)"
            case 1: "Resets \(mon) \(d) at \(hh)"
            case 2: "Resets \(mon) \(d), \(hh)"
            case 3: "Resets \(mon) \(d), \(y) at \(hh)"
            case 4: "Resets \(mon) \(d), \(y), \(hh)"
            case 5: "Resets \(mon) \(d) at \(r(24)):\(String(format: "%02d", m))"
            default: "Resets \(mon) \(d)"
            }
            let text = body + zones[r(zones.count)]
            let now = Date(timeIntervalSince1970: 1_704_067_200 + Double(r(200_000_000)))
            let got = ClaudeStatusProbe.parseResetDate(from: text, now: now).map { "\(Int($0.timeIntervalSince1970))" } ?? "nil"
            lines.append("\(i)\t\(text)\t\(Int(now.timeIntervalSince1970))\t\(got)")
        }
        for t in ["Resets Apr 2, 2:30am (America/New_York)", "Resets Apr 2 at 2:30am (America/New_York)", "Resets Apr 2, 2am (America/New_York)",
                  "Resets Mar 26 at 1:30am (Europe/London)", "Resets Mar 26, 2:15am (Europe/Berlin)", "Resets Jan 1 at 12am (America/New_York)", "Resets Mar 8, 2026 at 2:30am (America/New_York)"] {
            let now = Date(timeIntervalSince1970: 1_774_900_000) // 2026-03-30
            let got = ClaudeStatusProbe.parseResetDate(from: t, now: now).map { "\($0)" } ?? "nil"
            lines.append("G\t\(t)\t\(got)")
        }
        try lines.joined(separator: "\n").write(toFile: out, atomically: true, encoding: .utf8)
    }
}
