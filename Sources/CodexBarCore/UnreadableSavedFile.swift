import Foundation

/// Keeps a saved file that can no longer be read, so writing its replacement does not destroy the only copy.
public enum UnreadableSavedFile {
    /// Renames the file to a unique sibling that only its owner can read, and returns the new location.
    @discardableResult
    public static func moveAside(_ fileURL: URL, fileManager: FileManager = .default) throws -> URL {
        let suffix = UUID().uuidString.prefix(8).lowercased()
        let keptURL = fileURL.deletingLastPathComponent()
            .appendingPathComponent("\(fileURL.lastPathComponent).unreadable-\(suffix)", isDirectory: false)
        try fileManager.moveItem(at: fileURL, to: keptURL)
        // The kept copy may hold credentials. Losing the rename over a permissions failure would be worse.
        try? fileManager.setAttributes(
            [.posixPermissions: NSNumber(value: Int16(0o600))],
            ofItemAtPath: keptURL.path)
        return keptURL
    }
}
