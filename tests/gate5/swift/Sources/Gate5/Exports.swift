import FlutterBackend
import _SwiftUICore

@_cdecl("gate5_setup")
public func gate5_setup() {
    MainActor.assumeIsolated {
        Session.makeScene = { scene, backend in
            let screen = LayoutScreen.allCases[Int(scene)]
            return ViewGraph(rootView: LayoutScreenView(screen: screen, samples: LayoutSamples()), backend: backend)
        }
    }
}
