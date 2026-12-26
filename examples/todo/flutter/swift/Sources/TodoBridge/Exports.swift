import FlutterBackend
import SwiftUI
import TodoCore
import TodoUI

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
            let store: TodoStore = TodoRootView.makeStore(demo: demo != 0, directory: directory)
            return ViewGraph(rootView: TodoRootView(store: store), backend: backend)
        }
    }
}
