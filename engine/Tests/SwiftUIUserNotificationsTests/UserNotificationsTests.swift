import Foundation
@testable import SwiftUIUserNotifications
import Testing
@testable import _SwiftUICore

/// A system that only remembers.
private final class FakeSystem: NotificationSystem, @unchecked Sendable {
    private let lock = NSLock()
    private var state = State()
    struct State {
        var permission = NotificationPermission.authorized
        var asked = 0, takes = true
        var categories: [String: [NotificationButton]] = [:]
        var pending: [NotificationRecord] = [], shown: [NotificationRecord] = []
        var arrivals: [NotificationRecord] = [], answers: [NotificationAnswer] = []
        var changed: (@Sendable () -> Void)?
    }

    subscript<Value>(_ path: WritableKeyPath<State, Value>) -> Value {
        get { lock.withLock { state[keyPath: path] } }
        set { lock.withLock { state[keyPath: path] = newValue } }
    }

    private func take<Item>(_ path: WritableKeyPath<State, [Item]>) -> [Item] {
        lock.withLock {
            defer { state[keyPath: path] = [] }
            return state[keyPath: path]
        }
    }

    var permission: NotificationPermission { self[\.permission] }
    func askForPermission(_ completion: @escaping @Sendable (Bool) -> Void) {
        self[\.asked] += 1
        self[\.permission] = .authorized
        completion(true)
    }
    func setCategories(_ categories: [String: [NotificationButton]]) { self[\.categories] = categories }
    func add(_ notification: NotificationRecord) -> Bool {
        guard self[\.takes] else { return false }
        self[\.pending].removeAll { $0.id == notification.id }
        self[\.pending].append(notification)
        return true
    }
    func pending() -> [NotificationRecord] { self[\.pending] }
    func removePending(_ ids: [String]?) { self[\.pending].removeAll { ids?.contains($0.id) ?? true } }
    func removeDelivered() { self[\.shown] = [] }
    func listen(_ changed: @escaping @Sendable () -> Void) { self[\.changed] = changed }
    func takeArrivals() -> [NotificationRecord] { take(\.arrivals) }
    func show(_ arrival: NotificationRecord) { self[\.shown].append(arrival) }
    func takeAnswers() -> [NotificationAnswer] { take(\.answers) }
}

private final class Log: @unchecked Sendable {
    private let lock = NSLock()
    private var _lines: [String] = []
    var lines: [String] { lock.withLock { _lines } }
    func add(_ line: String) { lock.withLock { _lines.append(line) } }
}

private final class Delegate: UNUserNotificationCenterDelegate, Sendable {
    let log = Log(), options: UNNotificationPresentationOptions
    init(_ options: UNNotificationPresentationOptions = []) { self.options = options }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification, withCompletionHandler completionHandler: @escaping @Sendable (UNNotificationPresentationOptions) -> Void) {
        log.add("present \(notification.request.identifier)")
        completionHandler(options)
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse, withCompletionHandler completionHandler: @escaping @Sendable () -> Void) {
        log.add("\(response.actionIdentifier) \(response.notification.request.identifier)")
        completionHandler()
    }
}

/// With the forms that are `async`.
private final class AsyncDelegate: UNUserNotificationCenterDelegate, Sendable {
    let log = Log()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions { [.banner] }
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async { log.add(response.notification.request.identifier) }
}

private final class EmptyDelegate: UNUserNotificationCenterDelegate {}

/// One after the other: the system and the reports are the process's.
@Suite(.serialized) struct UserNotificationsTests {
    private let system = FakeSystem(), center = UNUserNotificationCenter()

    init() {
        NotificationSystems.current = system
        _ = UnsupportedNotes.shared.take()
    }

    private func content(_ info: [AnyHashable: Any] = [:]) -> UNMutableNotificationContent {
        let content = UNMutableNotificationContent()
        (content.title, content.body, content.sound, content.categoryIdentifier, content.userInfo) = ("Title", "Body", .default, "task", info)
        return content
    }

    private func request(_ id: String, _ trigger: UNNotificationTrigger? = nil) -> UNNotificationRequest {
        UNNotificationRequest(identifier: id, content: content(), trigger: trigger)
    }

    private func parts(_ date: Date) -> DateComponents { Calendar.current.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date) }

    /// The delegate is called in a later turn.
    private func wait(_ isDone: @Sendable () -> Bool) async throws {
        for _ in 0..<500 where !isDone() { try await Task.sleep(for: .milliseconds(10)) }
        #expect(isDone())
    }

    @Test func permission() async throws {
        system[\.permission] = .notDetermined
        #expect(await center.notificationSettings().authorizationStatus == .notDetermined)
        #expect(system[\.asked] == 0, "only the app asks")
        #expect(try await center.requestAuthorization(options: [.alert, .sound, .badge]))
        #expect(await center.notificationSettings().authorizationStatus == .authorized && system[\.asked] == 1)
        system[\.permission] = .denied
        #expect(await center.notificationSettings().authorizationStatus == .denied)
        await #expect(throws: UNError(.notificationsNotAllowed)) { try await center.add(request("a")) }
    }

    @Test func aHostWithoutNotifications() async throws {
        NotificationSystems.current = nil
        center.delegate = EmptyDelegate()
        #expect(try await center.requestAuthorization(options: []) == false)
        #expect(await center.notificationSettings().authorizationStatus == .denied)
        await #expect(throws: UNError(.notificationsNotAllowed)) { try await center.add(request("a")) }
        #expect(await center.pendingNotificationRequests().isEmpty)
        #expect(UnsupportedNotes.shared.take() == ["UNUserNotificationCenter"])
    }

    @Test func aRequestComesBackAsItWas() async throws {
        let day = parts(Date(timeIntervalSinceNow: 86400)), info: [AnyHashable: Any] = [
            "text": "\u{E9}", "flag": true, "int": 7, "id": NSNumber(value: Int64.max), "half": NSNumber(value: 0.5), "date": Date(timeIntervalSince1970: 5),
            "list": ["a", "b"], "table": ["x": 1],
        ]
        let trigger = UNCalendarNotificationTrigger(dateMatching: day, repeats: false), made = content(info)
        let request = UNNotificationRequest(identifier: "a", content: made, trigger: trigger)
        made.title = "changed later"
        try await center.add(request)
        try await center.add(request)
        let back = try #require(await center.pendingNotificationRequests().first), content = back.content
        #expect(system[\.pending].count == 1, "the same identifier replaces")
        #expect(back.identifier == "a" && content.title == "Title" && content.body == "Body" && content.sound != nil && content.categoryIdentifier == "task")
        #expect(content.userInfo["text"] as? String == "\u{E9}" && content.userInfo["flag"] as? Bool == true && content.userInfo["int"] as? Int == 7)
        #expect((content.userInfo["id"] as? NSNumber)?.int64Value == .max && (content.userInfo["half"] as? NSNumber)?.doubleValue == 0.5)
        #expect(content.userInfo["date"] as? Date == Date(timeIntervalSince1970: 5) && content.userInfo["list"] as? [String] == ["a", "b"])
        #expect((content.userInfo["table"] as? [AnyHashable: Any])?["x"] as? Int == 1)
        let again = try #require(back.trigger as? UNCalendarNotificationTrigger)
        #expect(again.dateComponents == day && again.nextTriggerDate() == trigger.nextTriggerDate() && !again.repeats)
    }

    @Test func whatNoPropertyListHasIsRefused() async {
        let request = UNNotificationRequest(identifier: "a", content: content(["a": URL(fileURLWithPath: "/a")]), trigger: nil)
        await #expect(throws: UNError(.notificationInvalidNoContent)) { try await center.add(request) }
    }

    @Test func theTimeOfATrigger() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func record(_ parts: DateComponents) throws -> NotificationRecord { try request("a", UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)).record(now: now) }
        let local = try record(parts(now.addingTimeInterval(90)))
        #expect(local.at == 1_800_000_090_000)
        let clock = parts(now.addingTimeInterval(90))
        #expect(local.local == String(format: "%04d-%02d-%02dT%02d:%02d:%02d", clock.year!, clock.month!, clock.day!, clock.hour!, clock.minute!, clock.second!), "it moves with the user's time zone")
        // 1_800_000_000 is 2027-01-15 08:00:00 in UTC.
        let nine = try record(DateComponents(timeZone: TimeZone(identifier: "UTC"), hour: 9))
        #expect(nine.at == 1_800_003_600_000 && nine.local == nil)
        let seven = try record(DateComponents(timeZone: TimeZone(identifier: "UTC"), hour: 7))
        let tomorrow: Int64 = 1_800_000_000_000 + 23 * 3_600_000
        #expect(seven.at == tomorrow, "today it is over")
        #expect(throws: UNError(.notificationInvalidNoDate)) { try record(DateComponents(year: 2020, month: 1, day: 1)) }
        #expect(try request("a").record(now: now).at == nil)
    }

    @Test func cancelAndClear() async throws {
        for id in ["a", "b", "c"] { try await center.add(request(id)) }
        center.removePendingNotificationRequests(withIdentifiers: [])
        #expect(system[\.pending].count == 3)
        center.removePendingNotificationRequests(withIdentifiers: ["a", "x"])
        #expect(await center.pendingNotificationRequests().map(\.identifier) == ["b", "c"])
        center.removeAllPendingNotificationRequests()
        #expect(system[\.pending].isEmpty)
        system.show(try request("d").record())
        center.removeAllDeliveredNotifications()
        #expect(system[\.shown].isEmpty)
    }

    @Test func aSystemThatFailsIsAnError() async {
        system[\.takes] = false
        await #expect(throws: CocoaError.self) { try await center.add(request("a")) }
    }

    @Test func categoriesAndReports() async throws {
        let open = UNNotificationAction(identifier: "open", title: "Open", options: .foreground), snooze = UNNotificationAction(identifier: "snooze", title: "Snooze")
        center.setNotificationCategories([UNNotificationCategory(identifier: "task", actions: [open], intentIdentifiers: [])])
        try await center.setBadgeCount(0)
        #expect(UnsupportedNotes.shared.take().isEmpty)
        center.setNotificationCategories([UNNotificationCategory(identifier: "task", actions: [open, snooze], intentIdentifiers: [])])
        #expect(system[\.categories] == ["task": [NotificationButton(id: "open", title: "Open"), NotificationButton(id: "snooze", title: "Snooze")]])
        try await center.setBadgeCount(3)
        try await center.add(request("a", UNCalendarNotificationTrigger(dateMatching: DateComponents(hour: 9), repeats: true)))
        #expect(UnsupportedNotes.shared.take() == ["UNNotificationAction without .foreground", "UNUserNotificationCenter.setBadgeCount"])
    }

    @Test func repeatingCalendarAndIntervalSurviveTheNotificationRecord() throws {
        let now = Date(timeIntervalSince1970: 1_767_225_600)
        let zone = try #require(TimeZone(identifier: "America/New_York"))
        let date = DateComponents(timeZone: zone, hour: 9, minute: 30, weekday: 3)
        let calendar = try request("calendar", UNCalendarNotificationTrigger(dateMatching: date, repeats: true)).record(now: now)
        #expect(calendar.repeatDate == NotificationCalendarRepeat(fields: ["hour": 9, "minute": 30, "weekday": 3], zone: zone.identifier))
        #expect(calendar.local == nil && calendar.repeatInterval == nil)
        let again = try #require(UNNotificationRequest(calendar)?.trigger as? UNCalendarNotificationTrigger)
        #expect(again.dateComponents == date && again.repeats)

        let interval = try request("interval", UNTimeIntervalNotificationTrigger(timeInterval: 60, repeats: true)).record(now: now)
        #expect(interval.at == 1_767_225_660_000 && interval.repeatInterval == 60_000)
        let later = try #require(UNNotificationRequest(interval)?.trigger as? UNTimeIntervalNotificationTrigger)
        #expect(later.timeInterval == 60 && later.repeats && later.nextTriggerDate() == now.addingTimeInterval(60))
        #expect(throws: UNError(.notificationInvalidNoDate)) {
            _ = try request("short", UNTimeIntervalNotificationTrigger(timeInterval: 59, repeats: true)).record(now: now)
        }
    }

    @Test func theDelegateDecidesInFront() async throws {
        let record = try request("a").record()
        for (options, isShown, hasSound) in [([], false, false), ([.banner, .sound], true, true), (.banner, true, false), (.badge, false, false)] as [(UNNotificationPresentationOptions, Bool, Bool)] {
            let delegate = Delegate(options)
            center.delegate = delegate
            system[\.shown] = []
            system[\.arrivals] = [record]
            system[\.changed]?()
            try await wait { delegate.log.lines == ["present a"] && system[\.shown].isEmpty != isShown }
            #expect(system[\.shown].first?.hasSound ?? false == hasSound)
        }
    }

    @Test func withoutTheMethodItIsNotShownAndWithoutADelegateItIs() async throws {
        let record = try request("a").record(), empty = EmptyDelegate()
        center.delegate = empty
        system[\.arrivals] = [record]
        system[\.changed]?()
        try await wait { system[\.arrivals].isEmpty }
        try await Task.sleep(for: .milliseconds(100))
        #expect(system[\.shown].isEmpty)
        center.delegate = nil
        system[\.arrivals] = [record]
        system[\.changed]?()
        try await wait { system[\.shown] == [record] }
    }

    @Test func anAnswerWaitsForTheDelegate() async throws {
        let record = try request("a").record()
        system[\.answers] = [NotificationAnswer(notification: record, button: nil), NotificationAnswer(notification: record, button: "snooze")]
        center.delegate = nil
        try await Task.sleep(for: .milliseconds(100))
        #expect(system[\.answers].count == 2)
        let delegate = Delegate()
        center.delegate = delegate
        try await wait { delegate.log.lines == ["\(UNNotificationDefaultActionIdentifier) a", "snooze a"] }
    }

    @Test func actionWithoutForegroundKeepsItsIdentifierWhenTheAppOpens() async throws {
        let action = UNNotificationAction(identifier: "snooze", title: "Later")
        center.setNotificationCategories([UNNotificationCategory(identifier: "task", actions: [action], intentIdentifiers: [])])
        #expect(UnsupportedNotes.shared.take() == ["UNNotificationAction without .foreground"])
        let button = try #require(system[\.categories]["task"]?.first)
        let delegate = Delegate()
        center.delegate = delegate
        // The Android window is ready and has signalled a stored answer.
        system[\.answers] = [NotificationAnswer(notification: try request("reminder").record(), button: button.id)]
        system[\.changed]?()
        try await wait { delegate.log.lines == ["snooze reminder"] }
        #expect(system[\.answers].isEmpty)
    }

    @Test func aDelegateWithAsyncMethods() async throws {
        let record = try request("a").record(), delegate = AsyncDelegate()
        center.delegate = delegate
        system[\.arrivals] = [record]
        system[\.answers] = [NotificationAnswer(notification: record, button: nil)]
        system[\.changed]?()
        try await wait { delegate.log.lines == ["a"] && system[\.shown].count == 1 }
    }
}
