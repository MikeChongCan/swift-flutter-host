import FlutterBackend
import _SwiftUICore

@_cdecl("hello_setup")
public func helloSetup() {
    precondition(sf_check_threads() == 3)
    MainActor.assumeIsolated {
        Session.makeScene = { _, backend in
            ViewGraph(rootView: Text("Hello, world!"), backend: backend)
        }
    }
}
