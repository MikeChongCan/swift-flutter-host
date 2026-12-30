import Foundation
import _SwiftUICore

/// For what has no effect here: the backend reports it with its next frame.
func note(_ api: String) { UnsupportedNotes.shared.add(api) }

func neverPosted(_ name: String) -> Notification.Name {
    note(name)
    return Notification.Name(name)
}

/// Services belong to no view, so the newest window's backend carries them out. Before the first window there is none: that is reported.
@MainActor
func withBackend(_ api: String, _ action: (any RenderBackend) -> Void) {
    if let backend = ViewGraph._live.last?._backend { action(backend) } else { note("\(api) before the first window") }
}

private let mainQueue: DispatchSpecificKey<Bool> = {
    let key = DispatchSpecificKey<Bool>()
    DispatchQueue.main.setSpecific(key: key, value: true)
    return key
}()

/// For classes that Apple lets every thread use.
func onMainActor<Value: Sendable>(_ action: @MainActor () -> Value) -> Value {
    // Off Apple platforms the main queue can run on another thread than the first one. To wait for it from there would never end.
    if Thread.isMainThread || DispatchQueue.getSpecific(key: mainQueue) == true { return MainActor.assumeIsolated(action) }
    return DispatchQueue.main.sync { MainActor.assumeIsolated(action) }
}
