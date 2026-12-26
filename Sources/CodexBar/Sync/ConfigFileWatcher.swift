import CodexBarCore
import Foundation

final class ConfigFileWatcher: @unchecked Sendable {
    typealias ChangeHandler = @Sendable () -> Void

    private let fileURL: URL
    private let queue: DispatchQueue
    private let changeHandler: ChangeHandler
    private let lock = NSLock()
    private var source: DispatchSourceFileSystemObject?
    private var lastAppliedHash: String?
    private var lastKnownHash: String?
    private var started = false
    private var stopped = false

    init(fileURL: URL, queue: DispatchQueue, changeHandler: @escaping ChangeHandler) {
        self.fileURL = fileURL
        self.queue = queue
        self.changeHandler = changeHandler
    }

    func start() {
        // Capture the baseline before returning so a change before registration is observable.
        let initialHash = self.readHash()
        self.queue.async { [weak self] in
            guard let self, !self.started else { return }
            self.started = true
            self.recordAppliedHash(initialHash)
            self.arm()
        }
    }

    func stop() {
        self.lock.withLock {
            self.stopped = true
        }
        self.queue.async {
            self.source?.cancel()
            self.source = nil
        }
    }

    /// Called on the watcher queue after the app publishes the bytes.
    func noteAppWrite(data: Data) {
        self.recordAppliedHash(CanonicalSyncJSON.hash(data: data))
    }

    func noteAppliedFile(data: Data) {
        self.recordAppliedHash(CanonicalSyncJSON.hash(data: data))
        // The file can revert to the last observed bytes before this reload finishes reading.
        self.reconcileCurrentFile()
    }

    func noteReloadFailed() {
        dispatchPrecondition(condition: .onQueue(self.queue))
        // Leave the next retry to a filesystem event so a corrupt file cannot cause a reload loop.
        self.lastKnownHash = self.lastAppliedHash
    }

    private func recordAppliedHash(_ hash: String?) {
        dispatchPrecondition(condition: .onQueue(self.queue))
        self.lastAppliedHash = hash
        self.lastKnownHash = hash
    }

    private func arm() {
        guard !self.lock.withLock({ self.stopped }) else { return }
        self.source?.cancel()
        self.source = nil

        let watchedURL = FileManager.default.fileExists(atPath: self.fileURL.path)
            ? self.fileURL
            : self.fileURL.deletingLastPathComponent()
        let descriptor = open(watchedURL.path, O_EVTONLY)
        guard descriptor >= 0 else {
            self.queue.asyncAfter(deadline: .now() + 0.25) { [weak self] in self?.arm() }
            return
        }

        let source = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor,
            eventMask: [.write, .extend, .attrib, .rename, .delete],
            queue: self.queue)
        source.setEventHandler { [weak self, weak source] in
            guard let self, let source, !source.isCancelled else { return }
            let flags = source.data
            self.reconcileCurrentFile()
            if flags.contains(.rename) || flags.contains(.delete) || watchedURL != self.fileURL {
                self.rearmAfterReplacement()
            }
        }
        source.setRegistrationHandler { [weak self, weak source] in
            guard let self, let source, !source.isCancelled else { return }
            // Reconcile once events are armed, including edits during the gap after an atomic save.
            self.reconcileCurrentFile()
            if !Self.descriptor(descriptor, stillWatches: watchedURL) ||
                (watchedURL != self.fileURL && FileManager.default.fileExists(atPath: self.fileURL.path))
            {
                self.rearmAfterReplacement()
            }
        }
        source.setCancelHandler {
            close(descriptor)
        }
        self.source = source
        source.resume()
    }

    private func rearmAfterReplacement() {
        self.source?.cancel()
        self.source = nil
        self.queue.asyncAfter(deadline: .now() + 0.05) { [weak self] in self?.arm() }
    }

    private static func descriptor(_ descriptor: Int32, stillWatches url: URL) -> Bool {
        // The path can already refer to a new inode by the time the source starts observing.
        var opened = stat()
        var current = stat()
        return fstat(descriptor, &opened) == 0 && stat(url.path, &current) == 0 &&
            opened.st_dev == current.st_dev && opened.st_ino == current.st_ino
    }

    private func readHash() -> String? {
        guard let data = try? Data(contentsOf: self.fileURL) else { return nil }
        return CanonicalSyncJSON.hash(data: data)
    }

    func reconcileCurrentFile() {
        dispatchPrecondition(condition: .onQueue(self.queue))
        guard let hash = self.readHash(), hash != self.lastKnownHash,
              !self.lock.withLock({ self.stopped })
        else { return }
        self.lastKnownHash = hash
        self.changeHandler()
    }
}
