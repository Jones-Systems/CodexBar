import CodexBarCore
import Foundation
@preconcurrency import UserNotifications

@MainActor
final class AppNotifications {
    static let shared = AppNotifications()

    typealias AuthorizationStatusReader = @MainActor () async -> UNAuthorizationStatus
    typealias AuthorizationRequester = @MainActor () async -> Bool

    private let centerProvider: @Sendable () -> UNUserNotificationCenter
    private let authorizationStatus: AuthorizationStatusReader
    private let requestAuthorization: AuthorizationRequester
    private let logger = CodexBarLog.logger(LogCategories.notifications)
    private var authorizationTask: Task<Bool, Never>?

    init(
        centerProvider: @escaping @Sendable () -> UNUserNotificationCenter = { UNUserNotificationCenter.current() },
        authorizationStatus: AuthorizationStatusReader? = nil,
        requestAuthorization: AuthorizationRequester? = nil)
    {
        self.centerProvider = centerProvider
        self.authorizationStatus = authorizationStatus ?? {
            await Self.authorizationStatus(center: centerProvider())
        }
        self.requestAuthorization = requestAuthorization ?? {
            await Self.requestAuthorization(center: centerProvider())
        }
    }

    func requestAuthorizationOnStartup() {
        guard !Self.isRunningUnderTests else { return }
        _ = self.ensureAuthorizationTask()
    }

    func post(
        idPrefix: String,
        title: String,
        body: String,
        badge: NSNumber? = nil,
        soundEnabled: Bool = true)
    {
        guard !Self.isRunningUnderTests else { return }
        let center = self.centerProvider()
        let logger = self.logger

        Task { @MainActor in
            let granted = await self.ensureAuthorized()
            guard granted else {
                logger.debug("not authorized; skipping post", metadata: ["prefix": idPrefix])
                return
            }

            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = soundEnabled ? .default : nil
            content.badge = badge

            let request = UNNotificationRequest(
                identifier: "codexbar-\(idPrefix)-\(UUID().uuidString)",
                content: content,
                trigger: nil)

            logger.info("posting", metadata: ["prefix": idPrefix])
            do {
                try await center.add(request)
            } catch {
                let errorText = String(describing: error)
                logger.error("failed to post", metadata: ["prefix": idPrefix, "error": errorText])
            }
        }
    }

    // MARK: - Private

    private func ensureAuthorizationTask() -> Task<Bool, Never> {
        if let authorizationTask { return authorizationTask }
        let task = Task { @MainActor in
            await self.resolveAuthorization()
        }
        self.authorizationTask = task
        return task
    }

    func ensureAuthorized() async -> Bool {
        if await self.ensureAuthorizationTask().value { return true }
        // Permission can be granted later in System Settings, so a refusal is checked again for each alert.
        // Only the setting is read here; the permission request is not shown a second time.
        let status = await self.authorizationStatus()
        return status == .authorized || status == .provisional
    }

    private func resolveAuthorization() async -> Bool {
        switch await self.authorizationStatus() {
        case .authorized, .provisional: true
        case .denied: false
        default: await self.requestAuthorization()
        }
    }

    private static func requestAuthorization(center: UNUserNotificationCenter) async -> Bool {
        await withCheckedContinuation { continuation in
            center.requestAuthorization(options: [.alert, .sound, .badge]) { granted, _ in
                continuation.resume(returning: granted)
            }
        }
    }

    private static func authorizationStatus(center: UNUserNotificationCenter) async -> UNAuthorizationStatus {
        await withCheckedContinuation { continuation in
            center.getNotificationSettings { settings in
                continuation.resume(returning: settings.authorizationStatus)
            }
        }
    }

    private static var isRunningUnderTests: Bool {
        // Swift Testing doesn't always set XCTest env vars, and removing XCTest imports from
        // the test target can make NSClassFromString("XCTestCase") return nil. If we're not
        // running inside an app bundle, treat it as "tests/headless" to avoid crashes when
        // accessing UNUserNotificationCenter.
        if Bundle.main.bundleURL.pathExtension != "app" { return true }
        let env = ProcessInfo.processInfo.environment
        if env["XCTestConfigurationFilePath"] != nil { return true }
        if env["TESTING_LIBRARY_VERSION"] != nil { return true }
        if env["SWIFT_TESTING"] != nil { return true }
        return NSClassFromString("XCTestCase") != nil
    }
}
