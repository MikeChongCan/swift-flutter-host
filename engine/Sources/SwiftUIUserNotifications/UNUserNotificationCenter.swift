import Foundation
import _SwiftUICore

/// The system's notifications (`NotificationSystem`). Without one, each use is reported, and nothing is allowed.
public final class UNUserNotificationCenter: NSObject, @unchecked Sendable {
    private static let shared = UNUserNotificationCenter()
    public class func current() -> UNUserNotificationCenter { shared }

    /// Tests make their own.
    override init() {}

    private let lock = NSLock()
    private weak var _delegate: (any UNUserNotificationCenterDelegate)?
    private var isListening = false

    /// Set it before the app has finished launching. What the user has opened waits for it.
    public weak var delegate: (any UNUserNotificationCenterDelegate)? {
        get { lock.withLock { _delegate } }
        set {
            lock.withLock { _delegate = newValue }
            guard let system else { return }
            let isFirst = lock.withLock {
                defer { isListening = true }
                return !isListening
            }
            if isFirst { system.listen { [weak self] in self?.deliverSoon() } }
            deliverSoon()
        }
    }

    /// Nil is reported.
    private var system: (any NotificationSystem)? {
        if let system = NotificationSystems.current { return system }
        UnsupportedNotes.shared.add("UNUserNotificationCenter")
        return nil
    }

    // MARK: Permission

    public func notificationSettings() async -> UNNotificationSettings {
        switch system?.permission {
        case .authorized: UNNotificationSettings(.authorized)
        case .notDetermined: UNNotificationSettings(.notDetermined)
        case .denied, nil: UNNotificationSettings(.denied)
        }
    }

    /// Asks the user once; later calls return what is allowed now. `options`: the system has one question for all.
    public func requestAuthorization(options: UNAuthorizationOptions = []) async throws -> Bool {
        guard let system else { return false }
        return await withCheckedContinuation { waiting in system.askForPermission { waiting.resume(returning: $0) } }
    }

    // MARK: Requests

    public func setNotificationCategories(_ categories: Set<UNNotificationCategory>) {
        // iOS runs the app in the background for these. Here every button opens it.
        if categories.contains(where: { $0.actions.contains { !$0.options.contains(.foreground) } }) {
            UnsupportedNotes.shared.add("UNNotificationAction without .foreground")
        }
        system?.setCategories(Dictionary(categories.map { ($0.identifier, $0.actions.map { NotificationButton(id: $0.identifier, title: $0.title) }) }) { $1 })
    }

    /// Replaces a request with the same identifier.
    public func add(_ request: UNNotificationRequest) async throws {
        guard let system, system.permission == .authorized else { throw UNError(.notificationsNotAllowed) }
        guard system.add(try request.record()) else { throw CocoaError(.fileWriteUnknown) }
    }

    public func pendingNotificationRequests() async -> [UNNotificationRequest] {
        system?.pending().compactMap { UNNotificationRequest($0) } ?? []
    }

    public func removePendingNotificationRequests(withIdentifiers identifiers: [String]) {
        if !identifiers.isEmpty { system?.removePending(identifiers) }
    }

    public func removeAllPendingNotificationRequests() { system?.removePending(nil) }
    public func removeAllDeliveredNotifications() { system?.removeDelivered() }

    /// Reported unless 0: no system here has a number for the app's icon.
    public func setBadgeCount(_ newBadgeCount: Int) async throws {
        if newBadgeCount != 0 { UnsupportedNotes.shared.add("UNUserNotificationCenter.setBadgeCount") }
    }

    // MARK: To the delegate

    /// In a turn of its own on the main thread: on Flutter that is a call from Dart.
    private func deliverSoon() {
        DispatchQueue.main.async { self.deliver() }
    }

    private func deliver() {
        guard let system = NotificationSystems.current else { return }
        let delegate = delegate
        for record in system.takeArrivals() {
            guard let delegate, let notification = UNNotification(record) else {
                // As on iOS: without a delegate the system shows it.
                system.show(record)
                continue
            }
            delegate.userNotificationCenter(self, willPresent: notification) { options in
                var record = record
                record.hasSound = record.hasSound && options.contains(.sound)
                if !options.isDisjoint(with: [.banner, .list, .sound]) { system.show(record) }
            }
        }
        // The user's tap is not lost: it waits for a delegate.
        guard let delegate else { return }
        for answer in system.takeAnswers() {
            guard let notification = UNNotification(answer.notification) else { continue }
            let response = UNNotificationResponse(notification: notification, actionIdentifier: answer.button ?? UNNotificationDefaultActionIdentifier)
            delegate.userNotificationCenter(self, didReceive: response) {}
        }
    }
}

/// As on iOS, a delegate has each method in one of its two forms.
public protocol UNUserNotificationCenterDelegate: AnyObject {
    /// The notification is due while the app is in front. Without this method it is not shown.
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void)
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions
    /// The user has opened the notification or used one of its buttons. The app is in front then, or on its way there.
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping @Sendable () -> Void)
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async
}

/// The center calls the forms with a completion handler. Where the delegate has none, that calls the other form.
extension UNUserNotificationCenterDelegate {
    public func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void) {
        // The delegate's own isolation protects it: its method is called as the protocol says.
        nonisolated(unsafe) let delegate = self
        Task { completionHandler(await delegate.userNotificationCenter(center, willPresent: notification)) }
    }

    public func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [] }

    public func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping @Sendable () -> Void) {
        nonisolated(unsafe) let delegate = self
        Task {
            await delegate.userNotificationCenter(center, didReceive: response)
            completionHandler()
        }
    }

    public func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {}
}
