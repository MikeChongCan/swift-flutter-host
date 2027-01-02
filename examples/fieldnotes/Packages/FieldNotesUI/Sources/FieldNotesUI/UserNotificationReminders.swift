import FieldNotesCore
import Foundation
import UserNotifications

/// The weekly or daily "write it down" notification. The system repeats it, so the app need not run.
@MainActor
final class UserNotificationReminders: ReminderScheduling {
    private static let identifier = "journal-reminder"
    nonisolated private static let linkKey = "link"

    /// Gets the link of a notification that the user tapped.
    var onOpen: ((URL) -> Void)? {
        get { delegate.onOpen }
        set { delegate.onOpen = newValue }
    }

    private let center = UNUserNotificationCenter.current()
    private let delegate = Delegate()

    init() {
        center.delegate = delegate
    }

    func permission() async -> ReminderPermission {
        switch await center.notificationSettings().authorizationStatus {
        case .notDetermined: .notAsked
        case .denied: .denied
        case .authorized, .provisional: .granted
        #if !os(macOS)
        case .ephemeral: .granted
        #endif
        @unknown default: .denied
        }
    }

    func requestPermission() async throws -> ReminderPermission {
        try await center.requestAuthorization(options: [.alert, .sound]) ? .granted : .denied
    }

    func apply(_ schedule: ReminderSchedule) async throws {
        try await Self.apply(schedule, add: { try await center.add($0) }, remove: {
            center.removePendingNotificationRequests(withIdentifiers: $0)
        })
    }

    static func apply(
        _ schedule: ReminderSchedule, add: (UNNotificationRequest) async throws -> Void, remove: ([String]) -> Void
    ) async throws {
        guard schedule.isEnabled else {
            remove([identifier])
            return
        }
        let content = UNMutableNotificationContent()
        content.title = localized("Where did you go?")
        content.body = localized("Write it down while you still smell the forest.")
        content.sound = .default
        content.userInfo = [Self.linkKey: DeepLink.new(title: "", activity: nil).url.absoluteString]
        let trigger = UNCalendarNotificationTrigger(dateMatching: schedule.dateComponents, repeats: true)
        // Adding with the same identifier replaces the old request only when the add succeeds.
        try await add(UNNotificationRequest(identifier: identifier, content: content, trigger: trigger))
    }

    private final class Delegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
        /// Read and written on the main actor only.
        @MainActor var onOpen: ((URL) -> Void)?

        func userNotificationCenter(
            _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
            withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
        ) {
            completionHandler([.banner, .sound])
        }

        func userNotificationCenter(
            _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
            withCompletionHandler completionHandler: @escaping @Sendable () -> Void
        ) {
            let link = (response.notification.request.content.userInfo[UserNotificationReminders.linkKey] as? String).flatMap(URL.init)
            Task { @MainActor in
                if let link { self.onOpen?(link) }
                completionHandler()
            }
        }
    }
}
