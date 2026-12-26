import Foundation

public struct TodoList: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var name: String

    public init(id: UUID = UUID(), name: String) {
        self.id = id
        self.name = name
    }
}

public enum TodoPriority: String, Codable, CaseIterable, Sendable {
    case low, normal, high
}

public struct TodoItem: Codable, Hashable, Identifiable, Sendable {
    public let id: UUID
    public var listID: UUID
    public var title: String
    public var notes: String
    public var dueDate: Date?
    public var priority: TodoPriority
    public var isCompleted: Bool

    public init(
        id: UUID = UUID(), listID: UUID, title: String = "", notes: String = "",
        dueDate: Date? = nil, priority: TodoPriority = .normal, isCompleted: Bool = false
    ) {
        self.id = id
        self.listID = listID
        self.title = title
        self.notes = notes
        self.dueDate = dueDate
        self.priority = priority
        self.isCompleted = isCompleted
    }
}

public enum TodoSortOrder: String, Codable, CaseIterable, Sendable {
    case manual, dueDate, title
}

public struct TodoSettings: Codable, Hashable, Sendable {
    public var showCompleted: Bool
    public var sortOrder: TodoSortOrder

    public init(showCompleted: Bool = true, sortOrder: TodoSortOrder = .manual) {
        self.showCompleted = showCompleted
        self.sortOrder = sortOrder
    }
}

public struct TodoSnapshot: Codable, Hashable, Sendable {
    public var lists: [TodoList]
    public var items: [TodoItem]
    public var settings: TodoSettings

    public init(lists: [TodoList], items: [TodoItem] = [], settings: TodoSettings = TodoSettings()) {
        self.lists = lists
        self.items = items
        self.settings = settings
    }
}
