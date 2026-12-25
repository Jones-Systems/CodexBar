import Testing
import UserNotifications
@testable import CodexBar

@MainActor
struct AppNotificationsTests {
    @Test
    func `alerts resume after permission is granted later in System Settings`() async {
        var status = UNAuthorizationStatus.denied
        var requests = 0
        let notifications = AppNotifications(
            authorizationStatus: { status },
            requestAuthorization: {
                requests += 1
                return false
            })

        #expect(await notifications.ensureAuthorized() == false)
        status = .authorized
        #expect(await notifications.ensureAuthorized())
        #expect(requests == 0)
    }

    @Test
    func `a declined request is not shown again for every alert`() async {
        var requests = 0
        let notifications = AppNotifications(
            authorizationStatus: { .notDetermined },
            requestAuthorization: {
                requests += 1
                return false
            })

        #expect(await notifications.ensureAuthorized() == false)
        #expect(await notifications.ensureAuthorized() == false)
        #expect(requests == 1)
    }

    @Test
    func `granted permission is remembered`() async {
        var statusReads = 0
        let notifications = AppNotifications(
            authorizationStatus: {
                statusReads += 1
                return .notDetermined
            },
            requestAuthorization: { true })

        #expect(await notifications.ensureAuthorized())
        #expect(await notifications.ensureAuthorized())
        #expect(statusReads == 1)
    }
}
