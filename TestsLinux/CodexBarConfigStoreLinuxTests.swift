import Foundation
import Testing
@testable import CodexBarCore

/// Settings values here are made up.
struct CodexBarConfigStoreLinuxTests {
    @Test(arguments: [
        #"{"version": 1, "providers": [{"id": "claude", "apiKey": "fixture-key",}"#,
        #"{"version": 1, "providers": [{"id": "claude", "apiKey": "fixture-key", "source": "from-a-newer-version"}]}"#,
    ])
    func `saving over an unreadable config keeps the original beside it`(contents: String) throws {
        let directory = try Self.makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let original = Data(contents.utf8)
        let fileURL = directory.appendingPathComponent("config.json")
        try original.write(to: fileURL)
        let store = CodexBarConfigStore(fileURL: fileURL)
        #expect(throws: CodexBarConfigStoreError.self) { try store.load() }

        try store.save(CodexBarConfig.makeDefault())
        try store.save(CodexBarConfig.makeDefault())

        let kept = try Self.keptFiles(in: directory)
        #expect(kept.count == 1)
        let keptURL = try #require(kept.first)
        #expect(try Data(contentsOf: keptURL) == original)
        let attributes = try FileManager.default.attributesOfItem(atPath: keptURL.path)
        #expect((attributes[.posixPermissions] as? NSNumber)?.intValue == 0o600)
        let reloaded = try store.load()
        #expect(reloaded != nil)
    }

    @Test
    func `saving over a readable config leaves no extra file`() throws {
        let directory = try Self.makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = CodexBarConfigStore(fileURL: directory.appendingPathComponent("config.json"))

        try store.save(CodexBarConfig.makeDefault())
        try store.save(CodexBarConfig.makeDefault())

        let names = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        #expect(names == ["config.json"])
    }

    private static func makeDirectory() throws -> URL {
        let directory = TestFixtureScratch.root
            .appendingPathComponent("config-store-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private static func keptFiles(in directory: URL) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("config.json.") }
    }
}
