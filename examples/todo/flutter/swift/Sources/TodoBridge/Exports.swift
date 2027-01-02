import FlutterBackend
import SwiftUI
import TodoCore
import TodoUI

// A replacement Dart isolate can attach while the previous scene is still saving.
// Keep one writer and one observable snapshot for the process.
@MainActor private var persistentStore: TodoStore?

@_cdecl("todo_setup")
public func todo_setup(_ demo: Int32) {
    precondition(sf_check_threads() == 3, "Dart must run on the main thread")
    MainActor.assumeIsolated {
        Session.makeScene = { _, backend in
            // The host installs the notification service during attach, before creating the scene.
            #if os(Windows)
            let directory = URL.applicationSupportDirectory.appendingPathComponent("Todo")
            #else
            let directory = URL.applicationSupportDirectory
            #endif
            let store: TodoStore
            if demo != 0 {
                store = DemoSeed.makeStore()
            } else if let persistentStore {
                store = persistentStore
            } else {
                store = TodoRootView.makeStore(demo: false, directory: directory)
                persistentStore = store
            }
            return ViewGraph(rootView: TodoRootView(store: store), backend: backend)
        }
    }
}
