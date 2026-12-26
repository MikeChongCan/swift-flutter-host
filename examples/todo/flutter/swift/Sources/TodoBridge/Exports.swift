import FlutterBackend
import SwiftUI
import TodoCore
import TodoUI

@_cdecl("todo_setup")
public func todo_setup(_ demo: Int32) {
    precondition(sf_check_threads() == 3, "Dart must run on the main thread")
    MainActor.assumeIsolated {
        let environment = ProcessInfo.processInfo.environment
        let directory: URL
        if let files = environment["TODO_FILES_DIR"] {
            directory = URL(fileURLWithPath: files, isDirectory: true)
        } else if let local = environment["LOCALAPPDATA"] {
            directory = URL(fileURLWithPath: local, isDirectory: true).appendingPathComponent("Todo")
        } else {
            fatalError("Missing application data directory")
        }
        Session.makeScene = { _, backend in
            // The host installs the notification service during attach, before creating the scene.
            let store: TodoStore = TodoRootView.makeStore(demo: demo != 0, directory: directory)
            return ViewGraph(rootView: TodoRootView(store: store), backend: backend)
        }
    }
}
