import Foundation
import SwiftUI
import LocalDataUI
import TodoCore

public struct TodoRootView: View {
    private let store: TodoStore

    public init(store: TodoStore) {
        self.store = store
    }

    public static func makeStore(demo: Bool, directory: URL) -> TodoStore {
        if demo { return DemoSeed.makeStore() }
        return TodoStore(
            directory: directory,
            reminders: UserNotificationsReminderScheduler()
        )
    }

    public var body: some View {
        if store.isLoading {
            ProgressView()
        } else if store.database == nil, let error = store.storageError {
            Text(error).foregroundStyle(.red)
        } else {
            NavigationStack {
                ListsView(store: store)
            }
            .localDatabase(store.database)
        }
    }
}
