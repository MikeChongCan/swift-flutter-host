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
    subscript(_ reader: ObservationReader) -> Bool { false }
    func include(_ reader: ObservationReader) { registrar.access(self, keyPath: \Self.[reader]) }
    func read() { registrar.access(self, keyPath: \.key) }
    func cancel() { registrar.withMutation(of: self, keyPath: \.key) {} }
}

/// Swift merges nested reads into every enclosing observation. Record a
/// marker in the enclosing read set only. It must not own the registrar
/// tracked by that same read set, even indirectly through the lease.
private final class ObservationReader: Hashable, Sendable {
    static func == (lhs: ObservationReader, rhs: ObservationReader) -> Bool { lhs === rhs }
    func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(self)) }
}

@MainActor
private final class ObservationLease {
    static var current: ObservationLease?
    let end = ObservationEnd()
    private weak var reader: ObservationReader?
    private var children: [ObservationLease] = []

    init() {
        let reader = ObservationReader()
        self.reader = reader
        end.include(reader)
        // Retire nested registrations after the parent's read set is gone.
        Self.current?.children.append(self)
    }

    deinit {
        // Never publish into an enclosing observation owned by the caller.
        if reader == nil { end.cancel() }
    }
}

@MainActor
func observingChanges<R>(invalidating attribute: AnyAttribute, _ body: () -> R) -> R {
    let parent = ObservationLease.current
    let lease = ObservationLease()
    ObservationLease.current = lease
    defer { ObservationLease.current = parent }
    func read() -> R {
        let result = body()
        lease.end.read()
        return result
    }
    let changed: @Sendable () -> Void = { [stamp = attribute.observeCurrentRule(lease), weak attribute, weak lease,
                                          witness = attribute.graph.observationProbe?.record(attribute)] in
        defer { withExtendedLifetime(witness) {} }
        // The lease is already gone when its own cancellation key fires.
        if let stamp, lease != nil { invalidateOnMain(attribute, observedAt: stamp) }
    }
    #if compiler(>=6.4)
    if #available(macOS 27, iOS 27, tvOS 27, watchOS 27, visionOS 27, *) {
        // A frame can run after a background willSet but before the new value
        // is readable. Wait for the write so that frame cannot consume the change.
        return withObservationTracking(options: .didSet, read) { _ in changed() }
    }
    #endif
    return withObservationTracking(read, onChange: changed)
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
