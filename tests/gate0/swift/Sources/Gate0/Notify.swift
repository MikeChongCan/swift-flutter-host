// Local notifications on a real phone. A person taps; the log says what the app got.
import CHost
import Foundation
import Observation
import SwiftUIUIKit
import SwiftUIUserNotifications
import _SwiftUICore

@MainActor @Observable final class NotifyModel {
    static let shared = NotifyModel()
    var lines: [String] = []
    let delegate = NotifyDelegate()

    func say(_ line: String) {
        lines.append(line)
        if lines.count > 14 { lines.removeFirst() }
        sf_log("GATE notify \(line)")
    }

    /// Before the first view, as an app does it when it is launched: a tap may have started it.
    func start() {
        let center = UNUserNotificationCenter.current()
        guard center.delegate == nil else { return }
        center.setNotificationCategories([UNNotificationCategory(identifier: "task", actions: [
            UNNotificationAction(identifier: "done", title: "Done", options: .foreground),
            UNNotificationAction(identifier: "later", title: "Later", options: .foreground),
        ], intentIdentifiers: [])])
        center.delegate = delegate
    }
}

final class NotifyDelegate: UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void) {
        let id = notification.request.identifier
        Task { @MainActor in NotifyModel.shared.say("willPresent \(id)") }
        completionHandler([.banner, .sound])
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping @Sendable () -> Void) {
        let request = response.notification.request, number = (request.content.userInfo["number"] as? NSNumber)?.int64Value ?? -1
        let button = response.actionIdentifier == UNNotificationDefaultActionIdentifier ? "opened" : "button \(response.actionIdentifier)"
        Task { @MainActor in NotifyModel.shared.say("didReceive \(request.identifier): \(button), number \(number)") }
        completionHandler()
    }
}

struct Notify: View {
    private var model: NotifyModel { .shared }
    private var center: UNUserNotificationCenter { .current() }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 20) {
                Button("Status") { Task { await status() } }
                Button("Ask for permission") { Task { await ask() } }
            }
            HStack(spacing: 20) {
                Button("Now") { Task { await add("now", after: nil) } }
                Button("In 10 s") { Task { await add("ten", after: 10) } }
                Button("In 2 min") { Task { await add("two", after: 120) } }
            }
            Button("In 5 s, without sound") { Task { await add("silent", after: 5, hasSound: false) } }
            HStack(spacing: 20) {
                Button("Pending") { Task { await pending() } }
                Button("Cancel \"In 2 min\"") { center.removePendingNotificationRequests(withIdentifiers: ["two"]) }
            }
            HStack(spacing: 20) {
                Button("Cancel all") { center.removeAllPendingNotificationRequests() }
                Button("Clear the shown ones") { center.removeAllDeliveredNotifications() }
            }
            ForEach(model.lines.indices, id: \.self) { Text(model.lines[$0]).font(.system(size: 13)) }
        }
        .padding(24)
        .task { await status() }
    }

    private func status() async {
        let status = await center.notificationSettings().authorizationStatus
        model.say("status \(status)")
    }

    private func ask() async {
        do { model.say("allowed: \(try await center.requestAuthorization(options: [.alert, .sound, .badge]))") } catch { model.say("\(error)") }
    }

    private func add(_ id: String, after seconds: TimeInterval?, hasSound: Bool = true) async {
        let content = UNMutableNotificationContent(), date = seconds.map { Date(timeIntervalSinceNow: $0) }
        content.title = "Water the plants (\(id))"
        content.body = "Due \((date ?? Date()).formatted(date: .omitted, time: .standard)). The balcony first, then the two pots in the kitchen."
        content.sound = hasSound ? .default : nil
        content.categoryIdentifier = "task"
        content.userInfo = ["number": NSNumber(value: Int64(42))]
        let trigger = date.map { UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: $0), repeats: false) }
        do {
            try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            model.say("added \(id)")
        } catch { model.say("not added: \(error)") }
    }

    private func pending() async {
        let list = await center.pendingNotificationRequests()
        model.say("pending \(list.count): " + list.map { request in
            let date = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
            return "\(request.identifier) \(date?.formatted(date: .omitted, time: .standard) ?? "over")"
        }.joined(separator: ", "))
    }
}
