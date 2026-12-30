import Foundation
import Testing
@testable import SwiftUIUIKit

@MainActor
struct RemoteNotificationTests {
    private final class Delegate: NSObject, UIApplicationDelegate {
        var tokens: [Data] = []
        var failures: [String] = []
        var messages: [String] = []

        @MainActor func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
            tokens.append(token)
        }

        @MainActor func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: any Error) {
            failures.append(error.localizedDescription)
        }

        @MainActor func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                                    fetchCompletionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
            messages.append(userInfo["title"] as? String ?? "")
            fetchCompletionHandler(.newData)
            fetchCompletionHandler(.failed)
        }
    }

    private func turn() async {
        await withCheckedContinuation { reply in DispatchQueue.main.async { reply.resume() } }
    }

    @Test func coalescesRequestsAndForwardsTheOpaqueTokenOnce() async {
        let app = UIApplication()
        let delegate = Delegate()
        app.own(delegate)
        var callbacks: [@Sendable (Result<Data, any Error>) -> Void] = []
        app.remoteNotificationRegistration = .init(register: { callbacks.append($0) }, unregister: {})
        app.registerForRemoteNotifications()
        app.registerForRemoteNotifications()
        #expect(callbacks.count == 1)
        let token = Data([0, 17, 255])
        callbacks.first?(.success(token))
        callbacks.first?(.success(Data([88])))
        await turn()
        #expect(app.isRegisteredForRemoteNotifications)
        #expect(delegate.tokens == [token])
        #expect(delegate.failures.isEmpty)
    }

    @Test func lateRegistrationAfterCancellationCannotRestoreAnOldToken() async throws {
        let app = UIApplication()
        let delegate = Delegate()
        app.own(delegate)
        var callbacks: [@Sendable (Result<Data, any Error>) -> Void] = []
        var unregistered = 0
        app.remoteNotificationRegistration = .init(register: { callbacks.append($0) }, unregister: { unregistered += 1 })
        app.registerForRemoteNotifications()
        app.unregisterForRemoteNotifications()
        app.registerForRemoteNotifications()
        try #require(callbacks.count == 2)
        callbacks[0](.success(Data([1])))
        callbacks[1](.success(Data()))
        await turn()
        #expect(!app.isRegisteredForRemoteNotifications)
        #expect(unregistered == 1)
        #expect(delegate.tokens.isEmpty)
        #expect(delegate.failures == ["The notification provider returned an empty device token."])
    }

    @Test func forwardsThePayloadAndAcceptsOneFetchResponse() async {
        let app = UIApplication()
        let delegate = Delegate()
        app.own(delegate)
        var results: [UIBackgroundFetchResult] = []
        app.receiveRemoteNotification(["title": "Sample"]) { results.append($0) }
        await turn()
        #expect(delegate.messages == ["Sample"])
        #expect(results == [.newData])
    }
}
