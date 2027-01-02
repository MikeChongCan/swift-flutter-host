import Foundation

@MainActor
public final class InMemoryTodoStorage {
    public private(set) var snapshot: TodoSnapshot?

    public init(snapshot: TodoSnapshot? = nil) {
        self.snapshot = snapshot
    }

    public func save(_ snapshot: TodoSnapshot) {
        self.snapshot = snapshot
    }
}

@MainActor
public protocol ReminderScheduling {
    func schedule(_ item: TodoItem)
    func cancel(id: UUID)
    func requestAuthorization() async -> Bool
    func isAuthorized() async -> Bool
}

@MainActor
public final class InMemoryReminderScheduler: ReminderScheduling {
    public private(set) var pending: [UUID: TodoItem] = [:]
    private var authorized: Bool

    public init(authorized: Bool = false) {
        self.authorized = authorized
    }

    public func schedule(_ item: TodoItem) {
        if authorized { pending[item.id] = item }
    }

    public func cancel(id: UUID) {
        pending[id] = nil
    }

    public func requestAuthorization() async -> Bool {
        authorized = true
        return true
    }

    public func isAuthorized() async -> Bool { authorized }
}
