import Foundation
func runWhich(_ tool: String) -> String? {
    let proc = Process()
    proc.executableURL = URL(fileURLWithPath: "/usr/bin/which-missing")
    proc.arguments = [tool]
    let pipe = Pipe()
    proc.standardOutput = pipe
    try? proc.run()
    proc.waitUntilExit()
    guard proc.terminationStatus == 0 else { return nil }
    return "x"
}
print("result:", runWhich("codex") as Any)
