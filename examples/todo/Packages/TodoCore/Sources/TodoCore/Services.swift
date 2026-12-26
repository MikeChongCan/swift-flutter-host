import Foundation

@MainActor
public protocol TodoStorage {
    var warning: String? { get }
    func load() throws -> TodoSnapshot?
    func save(_ snapshot: TodoSnapshot) throws
}

@MainActor
public final class JSONFileTodoStorage: TodoStorage {
    private let fileURL: URL
    public private(set) var warning: String?

    public init(fileURL: URL) {
        self.fileURL = fileURL
    }

    public func load() throws -> TodoSnapshot? {
        do {
            let data = try Data(contentsOf: fileURL)
            return try JSONDecoder().decode(TodoSnapshot.self, from: data)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        } catch {
            // Move the original before the store can write a fresh file.
            let backup = fileURL.appendingPathExtension("backup-\(UUID().uuidString)")
            try FileManager.default.moveItem(at: fileURL, to: backup)
            warning = "Could not read your tasks. The original file was kept as \(backup.lastPathComponent)."
            return nil
        }
    }

    public func save(_ snapshot: TodoSnapshot) throws {
        let folder = fileURL.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(snapshot).write(to: fileURL, options: .atomic)
    }
}

@MainActor
public final class InMemoryTodoStorage: TodoStorage {
    public let warning: String? = nil
    public private(set) var snapshot: TodoSnapshot?

    public init(snapshot: TodoSnapshot? = nil) {
        self.snapshot = snapshot
    }

    public func load() -> TodoSnapshot? { snapshot }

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
