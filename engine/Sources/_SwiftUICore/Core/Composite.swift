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
    static let marker: KeyPath<ObservationEnd, Bool> & Sendable = \Self.[ObservationReader.marker]
    let registrar = ObservationRegistrar()
    var key: Bool { false }
    subscript(_ reader: ObservationReader) -> Bool { false }
    func include(_ reader: ObservationReader) { registrar.access(self, keyPath: \Self.[reader]) }
    @MainActor private static var spare: KeyPath<ObservationEnd, Bool>?

    @MainActor func hasOutsideReader() -> Bool {
        // A read set keeps the first occurrence of a key. An engine parent
        // already has its marker. Only an intervening caller keeps a new one.
        weak var probe: KeyPath<ObservationEnd, Bool>?
        do {
            var path = Self.spare ?? \Self.[ObservationReader()]
            Self.spare = nil
            read(path)
            if isKnownUniquelyReferenced(&path) {
                // No reader took this key. It carries no callback or registrar.
                Self.spare = path
                return false
            }
            // A temporary can also prevent a uniqueness proof. Drop the
            // local reference before checking whether the read set kept it.
            probe = path
        }
        return probe != nil
    }

    func hasPendingReader() -> Bool {
        weak var probe: ObservationReader?
        do {
            let reader = ObservationReader({})
            probe = reader
            include(reader)
        }
        return probe != nil
    }
    func read(_ path: KeyPath<Self, Bool>) { registrar.access(self, keyPath: path) }
    func cancel(_ path: KeyPath<Self, Bool>) { registrar.withMutation(of: self, keyPath: path) {} }
}

/// Swift merges nested reads into every enclosing observation. Record a
/// marker in the enclosing read set only. It must not own the registrar
/// tracked by that same read set, even indirectly through the lease.
private final class ObservationReader: Hashable, Sendable {
    static let marker = ObservationReader()
    private let ended: (@Sendable () -> Void)?

    init(_ ended: (@Sendable () -> Void)? = nil) { self.ended = ended }
    deinit { ended?() }

    static func == (lhs: ObservationReader, rhs: ObservationReader) -> Bool {
        lhs === rhs || (lhs.ended == nil && rhs.ended == nil)
    }
    func hash(into hasher: inout Hasher) {
        if ended != nil { hasher.combine(ObjectIdentifier(self)) }
    }
}

@MainActor
private final class ObservationLease {
    static var current: ObservationLease?
    let end = ObservationEnd()
    var children: [ObservationLease] = []
    var sharedMarker = false

    deinit {
        if sharedMarker {
            // A page can go away before the caller returns from its read.
            // Swift installs its callbacks on return. Dropping a registrar
            // first strands them. A fresh key also detects the same read.
            if end.hasPendingReader() {
                DispatchQueue.main.async { [end] in withExtendedLifetime(end) {} }
            }
            end.cancel(\.key)
        } else {
            end.cancel(ObservationEnd.marker)
        }
    }
}

@MainActor
func observingChanges<R>(invalidating attribute: AnyAttribute, _ body: () -> R) -> R {
    let parent = ObservationLease.current
    let lease = ObservationLease()
    defer { ObservationLease.current = parent }
    func read() -> R {
        lease.end.read(ObservationEnd.marker)
        let result = body()
        // Only a caller nested inside the rule also read its marker. Use
        // a separate cancellation key after that caller has returned.
        if lease.sharedMarker { lease.end.read(\.key) }
        return result
    }
    let changed: @Sendable () -> Void = { [stamp = attribute.observeCurrentRule(lease), weak attribute, weak lease,
                                          witness = attribute.graph.observationProbe?.record(attribute)] in
        defer { withExtendedLifetime(witness) {} }
        // The lease is already gone when its own cancellation key fires.
        if let stamp, lease != nil { invalidateOnMain(attribute, observedAt: stamp) }
    }
    // Once the caller has a copy of this parent's marker, a second child
    // would see a duplicate in either scope. Share the rest of this read.
    if parent?.sharedMarker == true || (parent ?? lease).end.hasOutsideReader() {
        // The caller already tracks the model. A second registration cannot
        // be cancelled without firing that caller. Recheck a still-live rule
        // when the caller releases its one-shot read set.
        parent?.sharedMarker = true
        lease.sharedMarker = true
        ObservationLease.current = nil
        lease.end.include(ObservationReader(changed))
        return body()
    }
    parent?.children.append(lease)
    ObservationLease.current = lease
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
