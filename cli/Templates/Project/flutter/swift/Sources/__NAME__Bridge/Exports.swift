import FlutterBackend
import SwiftUI
import __NAME__UI

@_cdecl("app_setup")
public func app_setup() {
    precondition(sf_check_threads() == 3, "Dart must run on the main thread")
    MainActor.assumeIsolated {
        Session.makeScene = { _, backend in
            ViewGraph(rootView: __NAME__RootView(), backend: backend)
        }
    }
}
