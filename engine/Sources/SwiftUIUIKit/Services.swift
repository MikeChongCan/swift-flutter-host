import Foundation
import _SwiftUICore

/// For what has no effect here: the backend reports it with its next frame.
func note(_ api: String) { UnsupportedNotes.shared.add(api) }

/// Services belong to no view, so the newest window's backend carries them out. Before the first window there is none: that is reported.
@MainActor
func withBackend(_ api: String, _ action: (any RenderBackend) -> Void) {
    if let backend = ViewGraph._live.last?._backend { action(backend) } else { note("\(api) before the first window") }
}

/// For classes that Apple lets every thread use.
func onMainActor<Value: Sendable>(_ action: @MainActor () -> Value) -> Value {
    if Thread.isMainThread { return MainActor.assumeIsolated(action) }
    return DispatchQueue.main.sync { MainActor.assumeIsolated(action) }
}
