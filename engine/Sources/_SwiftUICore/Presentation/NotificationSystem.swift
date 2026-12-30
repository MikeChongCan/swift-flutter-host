import Foundation

/// A notification as the system keeps it. JSON with these names goes to the host.
public struct NotificationRecord: Codable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var body: String
    public var hasSound: Bool
    /// Names the buttons (`NotificationSystem.setCategories`).
    public var category: String
    /// Milliseconds since 1970. Nil: at once.
    public var at: Int64?
    /// The same as "2027-01-05T09:00:00" on the clock of the user, if it moves with the time zone.
    public var local: String?
    /// Interval in milliseconds, measured from the first scheduled time.
    public var repeatInterval: Int64?
    public var repeatDate: NotificationCalendarRepeat?
    /// The system only keeps it: what else the app must get back.
    public var extra: String

    public init(id: String, title: String, body: String, hasSound: Bool, category: String, at: Int64?, local: String?, extra: String,
                repeatInterval: Int64? = nil, repeatDate: NotificationCalendarRepeat? = nil) {
        (self.id, self.title, self.body, self.hasSound) = (id, title, body, hasSound)
        (self.category, self.at, self.local, self.extra) = (category, at, local, extra)
        (self.repeatInterval, self.repeatDate) = (repeatInterval, repeatDate)
    }
}

public struct NotificationCalendarRepeat: Codable, Equatable, Sendable {
    public var fields: [String: Int]
    /// Nil uses the phone's current time zone.
    public var zone: String?

    public init(fields: [String: Int], zone: String?) {
        self.fields = fields
        self.zone = zone
    }
}

public struct NotificationButton: Codable, Equatable, Sendable {
    public var id: String, title: String
    public init(id: String, title: String) { (self.id, self.title) = (id, title) }
}

/// The user has opened a notification, or used one of its buttons.
public struct NotificationAnswer: Codable, Equatable, Sendable {
    public var notification: NotificationRecord
    /// Nil: the notification itself.
    public var button: String?
    public init(notification: NotificationRecord, button: String?) { (self.notification, self.button) = (notification, button) }
}

public enum NotificationPermission: Sendable { case notDetermined, denied, authorized }

/// The notifications of the system, for `UNUserNotificationCenter`. They belong to no view, and the app asks for them before its first window:
/// the host sets `current` before it starts the app. Any thread may call.
public protocol NotificationSystem: Sendable {
    var permission: NotificationPermission { get }
    /// Asks the user, once in the life of the app. `completion` on any thread: whether notifications are allowed.
    func askForPermission(_ completion: @escaping @Sendable (Bool) -> Void)
    /// They stay for notifications that are shown later, also without the app.
    func setCategories(_ categories: [String: [NotificationButton]])
    /// Replaces the one with the same `id`. Returns whether the system has taken it.
    func add(_ notification: NotificationRecord) -> Bool
    func pending() -> [NotificationRecord]
    /// Nil: all.
    func removePending(_ ids: [String]?)
    func removeDelivered()

    /// From now on the app decides about what is due while it is in front. `changed` comes on any thread when there is something to take.
    func listen(_ changed: @escaping @Sendable () -> Void)
    /// What is due while the app is in front, each once. It is shown only if the app says so.
    func takeArrivals() -> [NotificationRecord]
    func show(_ arrival: NotificationRecord)
    /// What the user has opened, each once, also before the app was started.
    func takeAnswers() -> [NotificationAnswer]
}

public enum NotificationSystems {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var system: (any NotificationSystem)?
    /// Nil: this host has none.
    public static var current: (any NotificationSystem)? {
        get { lock.withLock { system } }
        set { lock.withLock { system = newValue } }
    }
}
