#if canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#elseif canImport(Musl)
import Musl
#endif
import Foundation

/// Fork-owned exports retained with application logs, not task scratch. No age-based cleanup is scheduled.
/// Callers keep their existing overwrite/reset behavior; timestamped exports remain until explicitly removed.
public struct JonesDiagnosticDestination: Sendable {
    public let url: URL
    public let isRetained: Bool

    private init(url: URL, isRetained: Bool) {
        self.url = url
        self.isRetained = isRetained
    }

    /// Without packaged identity, preserve the exact legacy URL without consulting the user's log roots.
    public static func resolve(
        legacyURL: URL,
        identity: JonesStateRoot.Identity? = JonesStateRoot.identity,
        libraryDirectory: () -> URL? = {
            FileManager.default.urls(for: .libraryDirectory, in: .userDomainMask).first
        },
        homeDirectory: () -> URL = { FileManager.default.homeDirectoryForCurrentUser }) -> Self
    {
        guard identity != nil else { return Self(url: legacyURL, isRetained: false) }
        let library = libraryDirectory() ?? homeDirectory().appendingPathComponent("Library", isDirectory: true)
        let directory = library.appendingPathComponent("Logs", isDirectory: true)
            .appendingPathComponent(JonesStateRoot.path("CodexBar", identity: identity), isDirectory: true)
            .appendingPathComponent("Diagnostics", isDirectory: true)
        return Self(url: directory.appendingPathComponent(legacyURL.lastPathComponent), isRetained: true)
    }

    /// A failed log-directory creation must never redirect an export to shared temporary storage.
    public func prepareDirectory(createDirectory: ((URL) throws -> Void)? = nil) throws {
        guard self.isRetained else { return }
        let directory = self.url.deletingLastPathComponent()
        if let createDirectory { return try createDirectory(directory) }
        try CredentialFileWriter.createPrivateDirectory(at: directory)
        // Only the app-owned Diagnostics directory can be tightened. Legacy parents may be shared.
        let descriptor = open(directory.path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        guard fchmod(descriptor, 0o700) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }

    public func write(
        _ text: String,
        createDirectory: ((URL) throws -> Void)? = nil,
        writeText: ((String, URL) throws -> Void)? = nil) throws
    {
        try self.prepareDirectory(createDirectory: createDirectory)
        let safe = LogRedactor.redactDiagnostic(text)
        if let writeText { return try writeText(safe, self.url) }
        try CredentialFileWriter.writePrivate(Data(safe.utf8), to: self.url)
    }

    package func append(_ text: String) throws {
        try self.prepareDirectory()
        let descriptor = open(self.url.path, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW | O_CLOEXEC | O_NONBLOCK, 0o600)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(descriptor, &info) == 0,
              info.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), info.st_nlink == 1, info.st_uid == getuid(),
              fchmod(descriptor, 0o600) == 0 else { throw CocoaError(.fileWriteNoPermission) }
        try handle.write(contentsOf: Data(LogRedactor.redactDiagnostic(text).utf8))
    }
}
