import CodexBarCore
import Foundation
import os.lock

final class SettingsConfigWriter: Sendable {
    // The watcher reads on this queue so it sees the write and its recorded hash together.
    let queue = DispatchQueue(label: "com.steipete.codexbar.config-persistence", qos: .utility)
    private let store: CodexBarConfigStore
    private let latestRevision = OSAllocatedUnfairLock(initialState: UInt64(0))

    init(store: CodexBarConfigStore) {
        self.store = store
    }

    func reserveRevision() -> UInt64 {
        self.latestRevision.withLock { revision in
            revision &+= 1
            return revision
        }
    }

    func writeNow(_ config: CodexBarConfig, revision: UInt64, watcher: ConfigFileWatcher?) throws {
        try self.queue.sync {
            try self.write(config, revision: revision, watcher: watcher)
        }
    }

    func writeInBackground(_ config: CodexBarConfig, revision: UInt64, watcher: ConfigFileWatcher?) async throws {
        try await withCheckedThrowingContinuation { continuation in
            self.queue.async {
                continuation.resume(with: Result { try self.write(config, revision: revision, watcher: watcher) })
            }
        }
    }

    private func write(_ config: CodexBarConfig, revision: UInt64, watcher: ConfigFileWatcher?) throws {
        guard self.latestRevision.withLock({ $0 == revision }) else { return }
        let data = try self.store.encodedData(for: config)
        do {
            try self.store.saveEncodedData(data)
        } catch {
            // Applying file permissions can fail after the atomic replacement has landed.
            if let watcher, (try? Data(contentsOf: self.store.fileURL)) == data {
                watcher.noteAppWrite(data: data)
            }
            throw error
        }
        watcher?.noteAppWrite(data: data)
    }
}

enum ConfigChangeOrigin: Equatable {
    case localUser
    case localFile
    case external
}

private struct ConfigChangeContext {
    let origin: ConfigChangeOrigin
    let reason: String
    let affectsBackgroundWork: Bool

    static func local(reason: String, affectsBackgroundWork: Bool) -> Self {
        Self(origin: .localUser, reason: reason, affectsBackgroundWork: affectsBackgroundWork)
    }

    static func external(
        origin: ConfigChangeOrigin = .external,
        reason: String,
        affectsBackgroundWork: Bool) -> Self
    {
        Self(origin: origin, reason: reason, affectsBackgroundWork: affectsBackgroundWork)
    }

    var shouldBroadcast: Bool {
        self.origin == .localUser
    }
}

extension SettingsStore {
    func startConfigFileWatcher() {
        let watcher = ConfigFileWatcher(fileURL: self.configStore.fileURL, queue: self.configWriter.queue)
            { [weak self] in
                Task { @MainActor [weak self] in
                    self?.reloadConfig(reason: "file-watch", origin: .localFile)
                }
            }
        self.configFileWatcher = watcher
        watcher.start()
    }

    func updateConfig(
        reason: String,
        affectsBackgroundWork: Bool,
        mutate: (inout CodexBarConfig) -> Void)
    {
        guard !self.configLoading else { return }
        var config = self.config
        mutate(&config)
        self.config = config.normalized()
        self.updateProviderState(config: self.config)
        self.schedulePersistConfig()
        self.bumpConfigRevision(.local(reason: reason, affectsBackgroundWork: affectsBackgroundWork))
    }

    /// Pass `affectsBackgroundWork: false` for a purely cosmetic change, so open menus and status items
    /// rebuild without triggering a provider refresh.
    func updateProviderConfig(
        provider: UsageProvider,
        affectsBackgroundWork: Bool = true,
        mutate: (inout ProviderConfig) -> Void)
    {
        self.updateConfig(
            reason: "provider-\(provider.rawValue)",
            affectsBackgroundWork: affectsBackgroundWork)
        { config in
            if let index = config.providers.firstIndex(where: { $0.id == provider.instanceID }) {
                var entry = config.providers[index]
                mutate(&entry)
                config.providers[index] = entry
            } else {
                var entry = ProviderConfig(id: provider.instanceID)
                mutate(&entry)
                config.providers.append(entry)
            }
        }
    }

    /// Persists provider settings that only affect an already-visible provider detail.
    /// This avoids rebuilding status items and open menus for a local selection change.
    func updateProviderDetailConfig(
        provider: UsageProvider,
        mutate: (inout ProviderConfig) -> Void)
    {
        guard !self.configLoading else { return }
        var config = self.config
        if let index = config.providers.firstIndex(where: { $0.id == provider.instanceID }) {
            var entry = config.providers[index]
            mutate(&entry)
            config.providers[index] = entry
        } else {
            var entry = ProviderConfig(id: provider.instanceID)
            mutate(&entry)
            config.providers.append(entry)
        }
        self.config = config.normalized()
        self.updateProviderState(config: self.config)
        self.schedulePersistConfig()
        self.providerDetailSettingsRevision &+= 1
    }

    func updateProviderTokenAccounts(_ accounts: [UsageProvider: ProviderTokenAccountData]) {
        let summary = accounts
            .sorted { $0.key.rawValue < $1.key.rawValue }
            .map { "\($0.key.rawValue)=\($0.value.accounts.count)" }
            .joined(separator: ",")
        CodexBarLog.logger(LogCategories.tokenAccounts).info(
            "Token accounts updated",
            metadata: [
                "providers": "\(accounts.count)",
                "summary": summary,
            ])
        self.updateConfig(reason: "token-accounts", affectsBackgroundWork: true) { config in
            var seen: Set<ProviderInstanceID> = []
            for index in config.providers.indices {
                let instanceID = config.providers[index].id
                let provider = instanceID.firstPartyProvider
                config.providers[index].tokenAccounts = provider.flatMap { accounts[$0] }
                seen.insert(instanceID)
            }
            for (provider, data) in accounts where !seen.contains(provider.instanceID) {
                config.providers.append(ProviderConfig(id: provider.instanceID, tokenAccounts: data))
            }
        }
    }

    func reloadConfig(
        reason: String,
        affectsBackgroundWork: Bool? = nil,
        origin: ConfigChangeOrigin = .external)
    {
        guard !self.configLoading else { return }
        do {
            let loaded: CodexBarConfig? = if let watcher = self.configFileWatcher {
                // Acknowledge the decoded bytes in order with app writes and watcher callbacks.
                try self.configWriter.queue.sync {
                    do {
                        guard let file = try self.configStore.loadWithData() else {
                            watcher.noteReloadFailed()
                            return nil
                        }
                        watcher.noteAppliedFile(data: file.data)
                        return file.config
                    } catch {
                        watcher.noteReloadFailed()
                        throw error
                    }
                }
            } else {
                try self.configStore.load()
            }
            guard let loaded else { return }
            self.applyExternalConfig(
                loaded,
                reason: "reload-\(reason)",
                affectsBackgroundWork: affectsBackgroundWork,
                origin: origin)
        } catch {
            CodexBarLog.logger(LogCategories.configStore).error("Failed to reload config: \(error)")
        }
    }

    func applyExternalConfig(
        _ config: CodexBarConfig,
        reason: String,
        affectsBackgroundWork: Bool? = nil,
        origin: ConfigChangeOrigin = .external)
    {
        guard !self.configLoading else { return }
        let normalized = config.normalized()
        let inferredBackgroundWorkChange = Self.configChangeAffectsBackgroundWork(
            from: self.config,
            to: normalized)
        let resolvedBackgroundWorkChange = (affectsBackgroundWork ?? false) || inferredBackgroundWorkChange
        self.configLoading = true
        self.config = normalized
        self.updateProviderState(config: normalized)
        self.configLoading = false
        self.bumpConfigRevision(.external(
            origin: origin,
            reason: "sync-\(reason)",
            affectsBackgroundWork: resolvedBackgroundWorkChange))
    }

    private static func configChangeAffectsBackgroundWork(
        from previous: CodexBarConfig,
        to current: CodexBarConfig) -> Bool
    {
        guard let previousData = orderIndependentConfigData(previous),
              let currentData = orderIndependentConfigData(current)
        else {
            return true
        }
        return previousData != currentData
    }

    private static func orderIndependentConfigData(_ config: CodexBarConfig) -> Data? {
        var canonical = config.normalized()
        canonical.providers.sort { $0.id.rawValue < $1.id.rawValue }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(canonical)
    }

    private func bumpConfigRevision(_ context: ConfigChangeContext) {
        // Account routing derives from config paths and source selection. Never let an old
        // reconciliation snapshot survive a config reload, even when another provider changed.
        self.invalidateCodexAccountReconciliationSnapshotCache()
        self.cachedCodexAccountMenuProjection = nil
        self.configRevision &+= 1
        if context.affectsBackgroundWork {
            self.noteBackgroundWorkSettingsChanged()
        }
        CodexBarLog.logger(LogCategories.settings)
            .debug(
                "Config revision bumped (\(context.reason)) -> \(self.configRevision)",
                metadata: ["backgroundWork": context.affectsBackgroundWork ? "1" : "0"])

        guard context.shouldBroadcast else { return }
        NotificationCenter.default.post(
            name: .codexbarProviderConfigDidChange,
            object: self,
            userInfo: [
                "config": self.config,
                "reason": context.reason,
                "revision": self.configRevision,
                "affectsBackgroundWork": context.affectsBackgroundWork,
            ])
    }

    func normalizedConfigValue(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    func schedulePersistConfig() {
        guard !self.configLoading else { return }
        guard Self.isRunningTests else {
            self.persistConfigAfterDelay()
            return
        }
        self.flushConfigLoggingErrors()
    }

    /// Quitting inside the save delay would otherwise drop the last change.
    func persistPendingConfigNow() {
        guard self.configPersistTask != nil else { return }
        self.flushConfigLoggingErrors()
    }

    func persistConfigNow() throws {
        self.configPersistTask?.cancel()
        let revision = self.configWriter.reserveRevision()
        try self.configWriter.writeNow(self.config, revision: revision, watcher: self.configFileWatcher)
        self.configPersistTask = nil
    }

    private func flushConfigLoggingErrors() {
        do {
            try self.persistConfigNow()
        } catch {
            CodexBarLog.logger(LogCategories.configStore).error("Failed to persist config: \(error)")
        }
    }

    func persistConfigAfterDelay(delay: Duration = .milliseconds(350)) {
        self.configPersistTask?.cancel()
        let revision = self.configWriter.reserveRevision()
        self.configPersistTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(for: delay)
            } catch {
                return
            }
            guard !Task.isCancelled, let self else { return }
            do {
                try await self.configWriter.writeInBackground(
                    self.config, revision: revision, watcher: self.configFileWatcher)
            } catch {
                CodexBarLog.logger(LogCategories.configStore).error("Failed to persist config: \(error)")
                return
            }
            // A later change cancels this task and owns the handle.
            guard !Task.isCancelled else { return }
            self.configPersistTask = nil
        }
    }
}
