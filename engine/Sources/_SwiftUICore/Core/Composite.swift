import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Observation

/// Creates the attribute that evaluates a composite view's (or custom modifier's) body.
///
/// The rule:
///  1. reads the view value (dependency with structural equality cut-off — an unchanged view value
///     never re-runs body),
///  2. installs dynamic properties (State, Environment, ObservedObject, ...) whose reads register
///     fine-grained dependencies,
///  3. runs body inside `withObservationTracking`, so reading an `@Observable` property makes body
///     depend on exactly that property.
@MainActor
func makeBodyAttribute<V, Body>(
    view: Attribute<V>,
    inputs: _ViewListInputs,
    path: ViewPath,
    body makeBody: @escaping @MainActor (V) -> Body
) -> Attribute<Body> {
    let context = DynamicPropertyContext(host: inputs.host, subgraph: inputs.subgraph, environment: inputs.environment, path: path)
    let buffer = DynamicPropertyBuffer(for: V.self)
    if buffer.holdsState { inputs.subgraph.holdsState = true }
    let view = animatedIfNeeded(view, host: inputs.host, scope: inputs.animationScope, subgraph: inputs.subgraph)
    let attribute = Attribute<Body>(inputs.subgraph)
    attribute.setLabel("body \(path)")
    context.owner = attribute
    let tracer = inputs.host.tracer
    attribute.setRule { [unowned attribute] in
        var value = view.value
        buffer.install(into: &value, context: context)
        tracer.record(.body, path)
        return observingChanges(invalidating: attribute) { makeBody(value) }
    }
    return attribute
}

/// A change on a private key retires a one-shot Observation, even if the
/// model never changes. The evaluation owns this key until it is replaced,
/// invalidated by the model, or destroyed.
private struct ObservationEnd: Observable, Sendable {
    let registrar = ObservationRegistrar()
    var key: Bool { false }
    func read() { registrar.access(self, keyPath: \.key) }
    func cancel() { registrar.willSet(self, keyPath: \.key) }
}

private final class ObservationLease: Hashable, Sendable {
    let end = ObservationEnd()
    static func == (lhs: ObservationLease, rhs: ObservationLease) -> Bool { lhs === rhs }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
    deinit { end.cancel() }
}

/// Swift merges nested reads into *every* enclosing observation. A private
/// key changed on child teardown alone would also fire the parent's callback.
/// Record the lease as a subscript argument in the enclosing read set only.
/// That keeps it until those observers also finish. This registrar never
/// publishes changes and is independent of the cancellation key.
private struct EnclosingObservation: Observable {
    subscript(_ lease: ObservationLease) -> Bool { false }
    func include(_ lease: ObservationLease) {
        ObservationRegistrar().access(self, keyPath: \Self.[lease])
    }
}

@MainActor
func observingChanges<R>(invalidating attribute: AnyAttribute, _ body: () -> R) -> R {
    let lease = ObservationLease()
    EnclosingObservation().include(lease)
    return withObservationTracking({
        let result = body()
        lease.end.read()
        return result
    }, onChange: { [stamp = attribute.observeCurrentRule(lease), weak attribute, weak lease,
                    witness = attribute.graph.observationProbe?.record(attribute)] in
        defer { withExtendedLifetime(witness) {} }
        // The lease is already gone when its own cancellation key fires.
        if let stamp, lease != nil { invalidateOnMain(attribute, observedAt: stamp) }
    })
}

nonisolated func invalidateOnMain(_ attribute: AnyAttribute?, observedAt stamp: UInt64? = nil) {
    guard let attribute else { return }
    // Check on delivery. The rule can change while a notification is queued.
    if isOnMainQueue {
        MainActor.assumeIsolated { attribute.invalidate(observedAt: stamp) }
    } else {
        DispatchQueue.main.async { attribute.invalidate(observedAt: stamp) }
    }
}

private let mainQueueKey: DispatchSpecificKey<Bool> = {
    let key = DispatchSpecificKey<Bool>()
    DispatchQueue.main.setSpecific(key: key, value: true)
    return key
}()

/// Whether the caller runs on the main queue, i.e. on the main actor. Usually that's the main
/// thread, but not always: after `dispatch_main()` (e.g. test runners on Linux/Android) worker
/// threads drain the main queue.
nonisolated var isOnMainQueue: Bool {
    Thread.isMainThread || DispatchQueue.getSpecific(key: mainQueueKey) == true
}

/// An attribute whose rule runs with Observation tracking (for rules that call user closures or
/// read bindings that may be backed by `@Observable` models).
@MainActor
func makeObservedAttribute<T>(_ subgraph: Subgraph, of type: T.Type = T.self, isEqual: ((T, T) -> Bool)? = nil, _ rule: @escaping @MainActor () -> T) -> Attribute<T> {
    let attribute = Attribute<T>(subgraph, isEqual: isEqual)
    attribute.setRule { [unowned attribute] in observingChanges(invalidating: attribute, rule) }
    return attribute
}
