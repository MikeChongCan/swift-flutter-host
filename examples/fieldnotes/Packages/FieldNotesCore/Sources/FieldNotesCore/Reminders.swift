import Foundation

public enum ReminderPermission: Sendable, Equatable {
    case notAsked, denied, granted
}

/// The notification service, seen from the store. The UI package connects it to UserNotifications.
@MainActor
public protocol ReminderScheduling: AnyObject {
    func permission() async -> ReminderPermission
    /// Shows the system's question if it was never answered.
    func requestPermission() async throws -> ReminderPermission
    /// Replaces the pending reminder. A schedule that is off removes it.
    func apply(_ schedule: ReminderSchedule) async throws
}

/// For demo mode and tests: nothing reaches the system.
@MainActor
public final class InMemoryReminders: ReminderScheduling {
    public private(set) var pending: ReminderSchedule?
    private var current: ReminderPermission
    private let answer: ReminderPermission

    public init(permission: ReminderPermission = .notAsked, answer: ReminderPermission = .granted) {
        current = permission
        self.answer = answer
    }

    public func permission() async -> ReminderPermission { current }

    public func requestPermission() async throws -> ReminderPermission {
        if current == .notAsked { current = answer }
        return current
    }

    public func apply(_ schedule: ReminderSchedule) async throws {
        pending = schedule.isEnabled ? schedule : nil
    }
}
