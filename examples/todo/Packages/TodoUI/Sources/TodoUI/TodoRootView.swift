import Foundation
import SwiftUI
import TodoCore

public struct TodoRootView: View {
    private let store: TodoStore

    public init(store: TodoStore) {
        self.store = store
    }

    public static func makeStore(demo: Bool, directory: URL) -> TodoStore {
        if demo { return DemoSeed.makeStore() }
        return TodoStore(
            storage: JSONFileTodoStorage(fileURL: directory.appendingPathComponent("todo.json")),
            reminders: UserNotificationsReminderScheduler()
        )
    }

    public var body: some View {
        NavigationStack {
            ListsView(store: store)
        }
    }
}
