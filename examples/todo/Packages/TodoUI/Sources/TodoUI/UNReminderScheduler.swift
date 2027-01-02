import Foundation
import TodoCore
import UserNotifications

@MainActor
final class UserNotificationsReminderScheduler: ReminderScheduling {
    private let center = UNUserNotificationCenter.current()
    private let delegate = ForegroundNotifications()
    private var previous: Task<Void, Never>?

    init() {
        center.delegate = delegate
    }

    func isAuthorized() async -> Bool {
        let status = await center.notificationSettings().authorizationStatus
        #if !os(macOS)
        if status == .ephemeral { return true }
        #endif
        return status == .authorized || status == .provisional
    }

    func requestAuthorization() async -> Bool {
        do {
            return try await center.requestAuthorization(options: [.alert, .sound])
        } catch {
            print("Could not request notification permission: \(error.localizedDescription)")
            return false
        }
    }

    func schedule(_ item: TodoItem) {
        guard let due = item.dueDate else { return }
        let content = UNMutableNotificationContent()
        content.title = item.title
        content.body = item.notes
        content.sound = .default
        let parts = Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: due)
        let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
        let request = UNNotificationRequest(identifier: item.id.uuidString, content: content, trigger: trigger)

        // A quick edit or completion must take effect after the pending add.
        previous = Task { [previous] in
            await previous?.value
            guard await isAuthorized() else { return }
            do {
                try await center.add(request)
            } catch {
                print("Could not schedule the reminder: \(error.localizedDescription)")
            }
        }
    }

    func cancel(id: UUID) {
        previous = Task { [previous] in
            await previous?.value
            center.removePendingNotificationRequests(withIdentifiers: [id.uuidString])
        }
    }
}

private final class ForegroundNotifications: NSObject, UNUserNotificationCenterDelegate {
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
