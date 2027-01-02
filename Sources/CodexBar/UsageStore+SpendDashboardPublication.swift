import CodexBarCore
import Foundation
import Observation

@MainActor
extension UsageStore {
    func sharedSpendDashboardController() -> SpendDashboardController {
        if let controller = self.sharedSpendDashboardControllerStorage {
            return controller
        }
        let controller = SpendDashboardController(
            requestBuilder: { [weak self] mode in
                guard let self else {
                    return SpendDashboardLoadRequest(
                        configuration: SpendDashboardConfiguration(
                            costUsageEnabled: false,
                            providerIDs: [],
                            codexAccountIdentities: []),
                        capturedInputs: [],
                        unavailableSourceIDs: [],
                        codexRequests: [],
                        now: Date(),
                        force: false)
                }
                return await SpendDashboardSource.makeRequest(settings: self.settings, store: self, mode: mode)
            },
            cachedLoader: { await SpendDashboardSource.loadCached($0) },
            publicationHandler: { [weak self] publication in
                self?.spendDashboardPublication = publication
            })
        self.sharedSpendDashboardControllerStorage = controller
        return controller
    }

    func startSharedSpendDashboardPublication() {
        guard !self.sharedSpendDashboardObservationStarted else { return }
        self.sharedSpendDashboardObservationStarted = true
        self.observeSharedSpendDashboardConfiguration()
    }

    func stopSharedSpendDashboardPublication() {
        self.sharedSpendDashboardObservationStarted = false
        self.pauseSharedSpendDashboardObservation()
        self.sharedSpendDashboardTokenPublicationDebounceTask?.cancel()
        self.sharedSpendDashboardTokenPublicationDebounceTask = nil
        self.cancelSpendDashboardCodexCostCatchUp()
    }

    func pauseSharedSpendDashboardObservation() {
        self.sharedSpendDashboardObservationDebounceTask?.cancel()
        self.sharedSpendDashboardObservationDebounceTask = nil
        self.sharedSpendDashboardControllerStorage?.stop()
    }

    private func observeSharedSpendDashboardConfiguration() {
        guard self.canObserveSharedSpendDashboard else { return }
        let configuration = withObservationTracking {
            SpendDashboardSource.configuration(settings: self.settings, store: self)
        } onChange: { [weak self] in
            Task { @MainActor [weak self] in
                self?.scheduleDebouncedSharedSpendDashboardObservation()
            }
        }
        self.applySharedSpendDashboardConfiguration(configuration)
    }

    func scheduleDebouncedSharedSpendDashboardObservation() {
        guard self.canObserveSharedSpendDashboard else { return }
        self.sharedSpendDashboardObservationDebounceTask?.cancel()
        let delay: Duration = self.startupBehavior.automaticallyStartsBackgroundWork
            ? .milliseconds(250) : .milliseconds(0)
        self.sharedSpendDashboardObservationDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.sharedSpendDashboardObservationDebounceTask = nil
            self?.observeSharedSpendDashboardConfiguration()
        }
    }

    func synchronizeSharedSpendDashboardAfterTokenPublication(for provider: UsageProvider) {
        guard self.canObserveSharedSpendDashboard else { return }
        let isIndependent = Self.usesSpendDashboardIndependentTokenSnapshot(provider)
        // Provider-specific by design: shared dashboard handles multiple independent token sources.
        // Token publications both drive the shared dashboard.
        guard provider == .codex || isIndependent else { return }
        self.scheduleDebouncedTokenPublicationSync()
    }

    #if DEBUG
    var _test_hasPendingSpendDashboardTokenPublicationSync: Bool {
        self.sharedSpendDashboardTokenPublicationDebounceTask != nil
    }
    #endif

    private var canObserveSharedSpendDashboard: Bool {
        self.sharedSpendDashboardObservationStarted && self.costCache.clearTask == nil
    }

    private func scheduleDebouncedTokenPublicationSync() {
        self.sharedSpendDashboardTokenPublicationDebounceTask?.cancel()
        let delay: Duration = self.startupBehavior.automaticallyStartsBackgroundWork
            ? .milliseconds(250) : .milliseconds(0)
        self.sharedSpendDashboardTokenPublicationDebounceTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            self?.sharedSpendDashboardTokenPublicationDebounceTask = nil
            guard let self, self.canObserveSharedSpendDashboard else { return }
            self.applySharedSpendDashboardConfiguration(
                SpendDashboardSource.configuration(settings: self.settings, store: self))
        }
    }

    private func applySharedSpendDashboardConfiguration(_ configuration: SpendDashboardConfiguration) {
        // Provider-specific by design: Codex's multi-account 365-day scanner is the shared source producer.
        let codexRequests = configuration.providerIDs.contains(UsageProvider.codex.rawValue)
            ? SpendDashboardSource.codexRequests(settings: self.settings, store: self)
            : []
        self.synchronizeSpendDashboardCodexCostCatchUp(accounts: codexRequests)
        self.updateSharedSpendDashboard(configuration: configuration)
    }

    func updateSharedSpendDashboard(configuration: SpendDashboardConfiguration) {
        guard self.costCache.clearTask == nil else { return }
        self.sharedSpendDashboardController().update(configuration: configuration)
    }
}
