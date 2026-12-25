import Foundation
struct ProviderInstanceID: Hashable, Sendable { let rawValue: String; init?(rawValue: String){self.rawValue=rawValue} }
enum UsageProvider: String, CaseIterable, Sendable { case claude, codex, antigravity
  var instanceID: ProviderInstanceID { ProviderInstanceID(rawValue: rawValue)! } }
enum UnreadableSavedFile { static func moveAside(_ u: URL) throws -> URL { u } }
