import Foundation
import LocalData

public enum Appearance: String, Codable, CaseIterable, Identifiable, Sendable {
    case system, light, dark
    public var id: String { rawValue }
}

/// When the app asks for the next entry.
public struct ReminderSchedule: Codable, Equatable, Sendable {
    public enum Frequency: String, Codable, CaseIterable, Identifiable, Sendable {
        case daily, weekly
        public var id: String { rawValue }
    }

    public var isEnabled: Bool
    public var frequency: Frequency
    /// 1 is Sunday, as in `Calendar`.
    public var weekday: Int
    public var hour: Int
    public var minute: Int

    public init(isEnabled: Bool = false, frequency: Frequency = .weekly, weekday: Int = 1, hour: Int = 19, minute: Int = 0) {
        self.isEnabled = isEnabled
        self.frequency = frequency
        self.weekday = weekday
        self.hour = hour
        self.minute = minute
    }

    /// What a repeating calendar trigger matches.
    public var dateComponents: DateComponents {
        var parts = DateComponents(hour: hour, minute: minute)
        if frequency == .weekly { parts.weekday = weekday }
        return parts
    }

    public func nextDate(after date: Date, calendar: Calendar) -> Date? {
        calendar.nextDate(after: date, matching: dateComponents, matchingPolicy: .nextTime)
    }

    /// The time of day as a date, for a picker that shows hours and minutes.
    public func timeOfDay(on day: Date, calendar: Calendar) -> Date {
        calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day) ?? day
    }

    public mutating func setTimeOfDay(_ date: Date, calendar: Calendar) {
        hour = calendar.component(.hour, from: date)
        minute = calendar.component(.minute, from: date)
    }
}

/// The settings live in the same database, in one row, so that a copy of the file is a full copy.
public struct Preferences: LocalRecord, Equatable {
    public static let table = "preferences"

    public private(set) var id = "app"
    public var appearance: Appearance
    public var units: UnitSystem
    public var reminder: ReminderSchedule

    public init(appearance: Appearance = .system, units: UnitSystem = .metric, reminder: ReminderSchedule = ReminderSchedule()) {
        self.appearance = appearance
        self.units = units
        self.reminder = reminder
    }

    /// Miles where road signs show miles.
    public static func initial(for locale: Locale) -> Preferences {
        Preferences(units: locale.measurementSystem == .metric ? .metric : .imperial)
    }
}
