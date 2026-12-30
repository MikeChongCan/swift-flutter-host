// Local notifications on a real phone. A person taps; the log says what the app got.
import CHost
import Foundation
import Observation
import SwiftUIUIKit
import SwiftUIUserNotifications
import _SwiftUICore
@preconcurrency import Combine
#if os(Android)
import Android
#elseif canImport(Darwin)
import Darwin
#elseif canImport(Glibc)
import Glibc
#endif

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

private struct ZoneClock: View {
    @Environment(\.timeZone) private var zone
    @Environment(\.calendar) private var calendar
    @State private var now = Date()
    @State private var changes = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(zone.identifier)  \(style)")
            Text("DateFormatter \(formatted)  C \(local)  calendar \(calendar.timeZone.identifier)").font(.system(size: 13))
        }
        .onAppear { logZone() }
        .onReceive(NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange)) { _ in
            now = Date()
            changes += 1
        }
        // Wait for the graph to give this view the new environment.
        .onChange(of: changes) { _, _ in logZone() }
        .task {
            while !Task.isCancelled {
                do { try await Task.sleep(for: .seconds(1)) } catch { break }
                now = Date()
            }
        }
    }

    private var style: String { now.formatted(date: .omitted, time: .standard) }

    private var formatted: String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "HH:mm:ss"
        return formatter.string(from: now)
    }

    private var local: String {
        #if os(Android) || canImport(Darwin) || canImport(Glibc)
        var timestamp = time_t(now.timeIntervalSince1970)
        var value = tm()
        guard localtime_r(&timestamp, &value) != nil else { return "unavailable" }
        return String(format: "%02d:%02d:%02d", value.tm_hour, value.tm_min, value.tm_sec)
        #else
        return "unavailable"
        #endif
    }

    private func logZone() {
        sf_log("GATE notify zone \(TimeZone.current.identifier) environment \(zone.identifier) calendar \(calendar.timeZone.identifier) style \(style) DateFormatter \(formatted) C \(local)")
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
            Button("Repeat each minute") { Task { await add("repeat", after: 60, hasSound: false, repeats: true) } }
            Button("Repeat at second 10") { Task { await addCalendarRepeat() } }
            HStack(spacing: 20) {
                Button("Pending") { Task { await pending() } }
                Button("Cancel \"In 2 min\"") { center.removePendingNotificationRequests(withIdentifiers: ["two"]) }
            }
            HStack(spacing: 20) {
                Button("Cancel all") { center.removeAllPendingNotificationRequests() }
                Button("Clear the shown ones") { center.removeAllDeliveredNotifications() }
            }
            ZoneClock()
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

    private func add(_ id: String, after seconds: TimeInterval?, hasSound: Bool = true, repeats: Bool = false) async {
        let content = UNMutableNotificationContent(), date = seconds.map { Date(timeIntervalSinceNow: $0) }
        content.title = "Water the plants (\(id))"
        content.body = "Due \((date ?? Date()).formatted(date: .omitted, time: .standard)). The balcony first, then the two pots in the kitchen."
        content.sound = hasSound ? .default : nil
        content.categoryIdentifier = "task"
        content.userInfo = ["number": NSNumber(value: Int64(42))]
        let trigger: UNNotificationTrigger? = if repeats, let seconds {
            UNTimeIntervalNotificationTrigger(timeInterval: seconds, repeats: true)
        } else {
            date.map { UNCalendarNotificationTrigger(dateMatching: Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: $0), repeats: false) }
        }
        do {
            try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
            model.say("added \(id)")
        } catch { model.say("not added: \(error)") }
    }

    private func pending() async {
        let list = await center.pendingNotificationRequests()
        model.say("pending \(list.count): " + list.map { request in
            let date = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
                ?? (request.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate()
            return "\(request.identifier) \(date?.formatted(date: .omitted, time: .standard) ?? "over")"
        }.joined(separator: ", "))
    }

    private func addCalendarRepeat() async {
        let content = UNMutableNotificationContent()
        content.title = "Calendar repeat"
        content.body = "Repeats at the tenth second on the local clock."
        content.categoryIdentifier = "task"
        let trigger = UNCalendarNotificationTrigger(dateMatching: DateComponents(second: 10), repeats: true)
        do {
            try await center.add(UNNotificationRequest(identifier: "calendar-repeat", content: content, trigger: trigger))
            model.say("added calendar-repeat")
        } catch { model.say("not added: \(error)") }
    }
}
