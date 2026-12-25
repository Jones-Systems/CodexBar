import Foundation
let fm = FileManager.default
let home = URL(fileURLWithPath: "/tmp/h/home")
try fm.createDirectory(at: home, withIntermediateDirectories: true)
JonesCodexFleetPromotionAdmission.home = home
let staged = home.appendingPathComponent("Library/Application Support/CodexBar Jones/managed-codex-homes/FRESH")
@MainActor func show(_ label: String) {
  let r = CodexFleetProfileDiscovery.discover(actualHome: home, load: CodexFleetProfileDiscovery.readBinding)
  let keep = JonesManagedCodexHomeRetention().retains(staged, remainingAccounts: [])
  print("\(label): discovery=\(r) retains=\(keep)")
}
show("no ~/.local at all")
try fm.createDirectory(at: home.appendingPathComponent(".local/share"), withIntermediateDirectories: true)
show("~/.local/share, no host-tooling")
try fm.removeItem(at: home.appendingPathComponent(".local"))
try fm.createDirectory(at: home.appendingPathComponent("dotfiles/local/share"), withIntermediateDirectories: true)
try fm.createSymbolicLink(at: home.appendingPathComponent(".local"), withDestinationURL: home.appendingPathComponent("dotfiles/local"))
show("~/.local is a symlink, no fleet installed")
