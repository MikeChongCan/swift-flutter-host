import Foundation
import _SwiftUICore

// The values around UNUserNotificationCenter: only those that apps use.

public enum UNAuthorizationStatus: Int, Sendable { case notDetermined, denied, authorized, provisional, ephemeral }

public final class UNNotificationSettings: NSObject, Sendable {
    public let authorizationStatus: UNAuthorizationStatus
    init(_ status: UNAuthorizationStatus) { authorizationStatus = status }
}

public struct UNAuthorizationOptions: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let badge = Self(rawValue: 1 << 0)
    public static let sound = Self(rawValue: 1 << 1)
    public static let alert = Self(rawValue: 1 << 2)
}

public struct UNNotificationPresentationOptions: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    public static let badge = Self(rawValue: 1 << 0)
    public static let sound = Self(rawValue: 1 << 1)
    public static let list = Self(rawValue: 1 << 3)
    public static let banner = Self(rawValue: 1 << 4)
}

public struct UNError: LocalizedError, Equatable {
    public enum Code: Int, Sendable { case notificationsNotAllowed = 1, notificationInvalidNoDate = 1400, notificationInvalidNoContent = 1401 }
    public let code: Code
    init(_ code: Code) { self.code = code }
    public var errorDescription: String? {
        switch code {
        case .notificationsNotAllowed: "Notifications are not allowed for this app."
        case .notificationInvalidNoDate: "The trigger has no date in the future."
        case .notificationInvalidNoContent: "The user info is not a property list."
        }
    }
}

// MARK: Buttons

public struct UNNotificationActionOptions: OptionSet, Sendable {
    public let rawValue: UInt
    public init(rawValue: UInt) { self.rawValue = rawValue }
    /// The button opens the app. Here each one does.
    public static let foreground = Self(rawValue: 1 << 2)
}

public final class UNNotificationAction: NSObject, Sendable {
    public let identifier: String, title: String, options: UNNotificationActionOptions
    public init(identifier: String, title: String, options: UNNotificationActionOptions = []) {
        (self.identifier, self.title, self.options) = (identifier, title, options)
    }
}

public final class UNNotificationCategory: NSObject, Sendable {
    public let identifier: String, actions: [UNNotificationAction], intentIdentifiers: [String]
    public init(identifier: String, actions: [UNNotificationAction], intentIdentifiers: [String]) {
        (self.identifier, self.actions, self.intentIdentifiers) = (identifier, actions, intentIdentifiers)
    }
}

// MARK: Content

public final class UNNotificationSound: NSObject, Sendable {
    public static let `default` = UNNotificationSound()
    private override init() {}
}

/// Immutable; an app makes a `UNMutableNotificationContent`.
public class UNNotificationContent: NSObject, @unchecked Sendable {
    fileprivate var _title = "", _body = "", _category = ""
    fileprivate var _sound: UNNotificationSound?
    fileprivate var _userInfo: [AnyHashable: Any] = [:]

    public var title: String { _title }
    public var body: String { _body }
    /// Nil: shown without a sound.
    public var sound: UNNotificationSound? { _sound }
    public var categoryIdentifier: String { _category }
    public var userInfo: [AnyHashable: Any] { _userInfo }

    fileprivate override init() {}

    /// A request keeps what the content was when it was made.
    fileprivate convenience init(copying other: UNNotificationContent) {
        self.init()
        (_title, _body, _category, _sound, _userInfo) = (other._title, other._body, other._category, other._sound, other._userInfo)
    }
}

public final class UNMutableNotificationContent: UNNotificationContent, @unchecked Sendable {
    public override init() {}
    public override var title: String { get { _title } set { _title = newValue } }
    public override var body: String { get { _body } set { _body = newValue } }
    public override var sound: UNNotificationSound? { get { _sound } set { _sound = newValue } }
    public override var categoryIdentifier: String { get { _category } set { _category = newValue } }
    /// A property list, with texts as keys.
    public override var userInfo: [AnyHashable: Any] { get { _userInfo } set { _userInfo = newValue } }
}

// MARK: Trigger

public class UNNotificationTrigger: NSObject, @unchecked Sendable {
    public let repeats: Bool
    fileprivate init(repeats: Bool) { self.repeats = repeats }
}

public final class UNCalendarNotificationTrigger: UNNotificationTrigger, @unchecked Sendable {
    public let dateComponents: DateComponents

    public init(dateMatching dateComponents: DateComponents, repeats: Bool) {
        self.dateComponents = dateComponents
        super.init(repeats: repeats)
    }

    private var calendar: Calendar {
        var calendar = dateComponents.calendar ?? .current
        if let zone = dateComponents.timeZone { calendar.timeZone = zone }
        return calendar
    }

    /// Nil if no date in the future matches.
    public func nextTriggerDate() -> Date? { nextDate(after: Date()) }

    func nextDate(after now: Date) -> Date? {
        var parts = dateComponents
        (parts.calendar, parts.timeZone) = (nil, nil)
        return calendar.nextDate(after: now, matching: parts, matchingPolicy: .nextTime)
    }

    /// Without a time zone of its own it moves with the user's.
    func localTime(_ date: Date) -> String? {
        guard dateComponents.timeZone == nil, dateComponents.calendar == nil || dateComponents.calendar?.timeZone == .current else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        let parts = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
        func two(_ number: Int?) -> String { String(format: "%02d", number ?? 0) }
        return String(format: "%04d", parts.year ?? 0) + "-\(two(parts.month))-\(two(parts.day))T\(two(parts.hour)):\(two(parts.minute)):\(two(parts.second))"
    }

    func repeatDate(for date: Date) throws -> NotificationCalendarRepeat {
        let parts = dateComponents
        let hasDayOfYear: Bool
        if #available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *) {
            hasDayOfYear = parts.dayOfYear != nil
        } else {
            hasDayOfYear = false
        }
        guard [Calendar.Identifier.gregorian, .iso8601].contains(calendar.identifier),
              parts.era == nil || parts.era == 1,
              parts.weekOfYear == nil, parts.weekOfMonth == nil, parts.yearForWeekOfYear == nil,
              !hasDayOfYear, parts.quarter == nil, parts.nanosecond == nil || parts.nanosecond == 0,
              parts.isLeapMonth != true,
              parts.weekdayOrdinal == nil || parts.weekday != nil else {
            UnsupportedNotes.shared.add("UNCalendarNotificationTrigger: calendar or components for a repeating trigger")
            throw UNError(.notificationInvalidNoDate)
        }
        let fields = [
            "year": parts.year, "month": parts.month, "day": parts.day,
            "weekday": parts.weekday, "weekdayOrdinal": parts.weekdayOrdinal,
            "hour": parts.hour, "minute": parts.minute, "second": parts.second,
        ].compactMapValues { $0 }
        return NotificationCalendarRepeat(fields: fields, zone: localTime(date) == nil ? calendar.timeZone.identifier : nil)
    }
}

public final class UNTimeIntervalNotificationTrigger: UNNotificationTrigger, @unchecked Sendable {
    public let timeInterval: TimeInterval
    private let scheduledAt: Date?

    public convenience init(timeInterval: TimeInterval, repeats: Bool) {
        self.init(timeInterval: timeInterval, repeats: repeats, scheduledAt: nil)
    }

    fileprivate init(timeInterval: TimeInterval, repeats: Bool, scheduledAt: Date?) {
        self.timeInterval = timeInterval
        self.scheduledAt = scheduledAt
        super.init(repeats: repeats)
    }

    public func nextTriggerDate() -> Date? { scheduledAt ?? nextDate(after: Date()) }

    func nextDate(after now: Date) -> Date? {
        guard timeInterval.isFinite, timeInterval > 0, !repeats || timeInterval >= 60 else { return nil }
        return now.addingTimeInterval(timeInterval)
    }
}

// MARK: Request, notification, response

public final class UNNotificationRequest: NSObject, Sendable {
    public let identifier: String, content: UNNotificationContent
    /// Nil: at once.
    public let trigger: UNNotificationTrigger?

    public init(identifier: String, content: UNNotificationContent, trigger: UNNotificationTrigger?) {
        (self.identifier, self.content, self.trigger) = (identifier, UNNotificationContent(copying: content), trigger)
    }

    /// What the system does not show, but the app gets back.
    private struct Extra: Codable {
        var userInfo: PropertyValue
        var date: DateComponents?
        var repeats: Bool
        var interval: TimeInterval?
    }

    func record(now: Date = Date()) throws -> NotificationRecord {
        guard let userInfo = PropertyValue(content.userInfo) else { throw UNError(.notificationInvalidNoContent) }
        let calendar = trigger as? UNCalendarNotificationTrigger
        let interval = trigger as? UNTimeIntervalNotificationTrigger
        let date = calendar?.nextDate(after: now) ?? interval?.nextDate(after: now)
        if trigger != nil, date == nil { throw UNError(.notificationInvalidNoDate) }
        let at = date.flatMap { Int64(exactly: ($0.timeIntervalSince1970 * 1000).rounded(.up)) }
        if date != nil, at == nil { throw UNError(.notificationInvalidNoDate) }
        let repeatDate = try calendar.flatMap { calendar in
            try date.flatMap { calendar.repeats ? try calendar.repeatDate(for: $0) : nil }
        }
        let repeatInterval = interval.flatMap { $0.repeats ? Int64(exactly: ($0.timeInterval * 1000).rounded(.up)) : nil }
        let extra = Extra(userInfo: userInfo, date: calendar?.dateComponents, repeats: trigger?.repeats ?? false, interval: interval?.timeInterval)
        return NotificationRecord(
            id: identifier, title: content.title, body: content.body, hasSound: content.sound != nil, category: content.categoryIdentifier,
            at: at, local: date.flatMap { calendar?.localTime($0) },
            extra: String(decoding: try JSONEncoder().encode(extra), as: UTF8.self), repeatInterval: repeatInterval, repeatDate: repeatDate)
    }

    /// Nil for one that an other version of the app has written in a way that this one cannot read.
    convenience init?(_ record: NotificationRecord) {
        guard let extra = try? JSONDecoder().decode(Extra.self, from: Data(record.extra.utf8)) else { return nil }
        let content = UNMutableNotificationContent()
        (content.title, content.body, content.categoryIdentifier) = (record.title, record.body, record.category)
        content.sound = record.hasSound ? .default : nil
        content.userInfo = extra.userInfo.value as? [AnyHashable: Any] ?? [:]
        let trigger: UNNotificationTrigger? = extra.date.map { UNCalendarNotificationTrigger(dateMatching: $0, repeats: extra.repeats) }
            ?? extra.interval.map {
                UNTimeIntervalNotificationTrigger(timeInterval: $0, repeats: extra.repeats,
                    scheduledAt: record.at.map { Date(timeIntervalSince1970: Double($0) / 1000) })
            }
        self.init(identifier: record.id, content: content, trigger: trigger)
    }
}

public final class UNNotification: NSObject, Sendable {
    public let request: UNNotificationRequest
    init?(_ record: NotificationRecord) {
        guard let request = UNNotificationRequest(record) else { return nil }
        self.request = request
    }
}

/// `UNNotificationResponse.actionIdentifier` when the user has opened the notification itself.
public let UNNotificationDefaultActionIdentifier = "com.apple.UNNotificationDefaultActionIdentifier"

public final class UNNotificationResponse: NSObject, Sendable {
    public let notification: UNNotification, actionIdentifier: String
    init(notification: UNNotification, actionIdentifier: String) { (self.notification, self.actionIdentifier) = (notification, actionIdentifier) }
}
