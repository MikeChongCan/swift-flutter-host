import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// onAppear / onDisappear: fire after the update in which the view's identity was inserted /
/// removed (not on every update), like SwiftUI.
public struct _AppearanceActionModifier: ViewModifier {
    var appear: (@MainActor () -> Void)?
    var disappear: (@MainActor () -> Void)?
    public typealias Body = Never

    public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let host = inputs.host
        let attribute = modifier.attribute
        host.enqueueAfterUpdate { [weak attribute] in
            guard let attribute, !attribute.isDestroyed else { return }
            attribute.value.appear?()
        }
        inputs.subgraph.onDestroy { [weak host] in
            guard let disappear = attribute.peekValue?.disappear else { return }
            host?.enqueueAfterUpdate { disappear() }
        }
        return body(inputs)
    }

    public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs, body: @escaping @MainActor (_ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let host = inputs.host
        let attribute = modifier.attribute
        return makeListPresence(modifier: modifier, inputs: inputs, list: body(inputs).list) { [weak attribute, unowned host] subgraph in
            host.enqueueAfterUpdate { [weak attribute, weak subgraph] in
                guard subgraph?.isValid == true else { return }
                attribute?.value.appear?()
            }
        } left: {
            attribute.peekValue?.disappear
        }
    }
}

/// Whether a group of views (`Group`, `ForEach`, an `if`) under a lifecycle modifier has any view on screen. Like
/// SwiftUI, `onAppear`, `onDisappear`, `task` and `onChange` belong to the group: they start with its first view and end
/// with its last, and a view replaced by another in the same update (an `if` that switches) is neither.
@MainActor
private final class ListPresence {
    var count = 0
    var subgraph: Subgraph?
}

extension ViewModifier where Body == Never {
    /// The list form of a lifecycle modifier. `entered` runs when the first element is made, with a subgraph that lives
    /// until the last one is gone; `left` is read as an element goes and what it returns runs if that was the last.
    fileprivate static func makeListPresence(
        modifier: _GraphValue<Self>, inputs: _ViewListInputs, list: ViewList,
        entered: @escaping @MainActor (Subgraph) -> Void,
        left: @escaping @MainActor () -> (@MainActor () -> Void)? = { nil }
    ) -> _ViewListOutputs {
        // One view that is always there: its own appearance is the group's.
        if list.staticSingleElement != nil {
            return _ViewListOutputs(list: applyToEach(of: list, modifier: modifier, inputs: inputs))
        }
        let presence = ListPresence()
        let parent = inputs.subgraph
        let mapped = list.mapElements(in: parent) { element in
            ViewListElement(traits: element.traits) { placement in
                let elementInputs = inputs.instantiate(placement)
                let host = elementInputs.host
                presence.count += 1
                if presence.subgraph == nil {
                    let subgraph = parent.makeChild()
                    presence.subgraph = subgraph
                    entered(subgraph)
                }
                elementInputs.subgraph.onDestroy { [weak host] in
                    presence.count -= 1
                    guard presence.count == 0 else { return }
                    let action = left()
                    let end: @MainActor () -> Void = {
                        guard presence.count == 0, let subgraph = presence.subgraph else { return }
                        presence.subgraph = nil
                        subgraph.destroy()
                        action?()
                    }
                    if let host { host.enqueueAfterUpdate(end) } else { end() }
                }
                return element.make(elementInputs)
            }
        }
        return _ViewListOutputs(list: mapped)
    }
}

/// A publisher and its action follow the lifetime of the displayed content.
public struct SubscriptionView<PublisherType: Publisher, Content: View>: View where PublisherType.Failure == Never {
    public var content: Content
    public var publisher: PublisherType
    public var action: @MainActor (PublisherType.Output) -> Void

    public init(content: Content, publisher: PublisherType, action: @escaping @MainActor (PublisherType.Output) -> Void) {
        self.content = content
        self.publisher = publisher
        self.action = action
    }

    public var body: some View { content.onReceive(publisher, perform: action) }
}

public struct _ReceiveModifier<P: Publisher>: ViewModifier where P.Failure == Never {
    let publisher: P
    let action: @MainActor (P.Output) -> Void
    public typealias Body = Never

    public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        observe(modifier.attribute, host: inputs.host, subgraph: inputs.subgraph, depth: inputs.depth)
        return body(inputs)
    }

    public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs, body: @escaping @MainActor (_ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let host = inputs.host, depth = inputs.depth
        return makeListPresence(modifier: modifier, inputs: inputs, list: body(inputs).list) { [unowned host] subgraph in
            observe(modifier.attribute, host: host, subgraph: subgraph, depth: depth)
        }
    }

    private static func observe(_ source: Attribute<Self>, host: ViewGraph, subgraph: Subgraph, depth: Int) {
        // Compare only the publisher. Rebuilding a closure must not replay
        // a current value. Install the subscription before onAppear runs.
        let stream = source.map(subgraph) { $0.publisher }
        stream.order = depth
        var active: LastValue<AnyCancellable>?
        stream.onChange = { [weak source, weak host] publisher in
            // A value may already be waiting on the main queue when we
            // switch streams. Only the current connection can deliver it.
            let connection = LastValue<AnyCancellable>()
            active = connection
            // Publishers can call back from any thread. An actor-isolated
            // sink would assert before the queue check below.
            let witness = host?.graph.observationProbe?.record(source, subscription: true)
            connection.value = publisher.sink { @Sendable [weak connection, weak source, weak host] output in
                defer { withExtendedLifetime(witness) {} }
                // Combine does not constrain Output to Sendable. As with
                // receive(on:), only the destination reads the delivered value.
                nonisolated(unsafe) let value = output
                let deliver: @MainActor () -> Void = {
                    guard connection != nil, let host, let source, !source.isDestroyed else { return }
                    AnyAttribute.withoutDependencies { source.value.action(value) }
                    host.onNeedsUpdate?()
                }
                if isOnMainQueue { MainActor.assumeIsolated(deliver) } else { DispatchQueue.main.async(execute: deliver) }
            }
        }
        stream.isEager = true
        subgraph.onDestroy { active?.value?.cancel(); active = nil }
    }
}

/// onChange(of:): an eager attribute that compares the value after each update and runs the action
/// after the update completes.
public struct _ValueActionModifier<Value: Equatable>: ViewModifier {
    let value: Value
    let initial: Bool
    let action: @MainActor (Value, Value) -> Void
    public typealias Body = Never

    public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        observe(modifier.attribute, host: inputs.host, subgraph: inputs.subgraph, depth: inputs.depth)
        return body(inputs)
    }

    public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs, body: @escaping @MainActor (_ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let host = inputs.host, depth = inputs.depth
        return makeListPresence(modifier: modifier, inputs: inputs, list: body(inputs).list) { [unowned host] subgraph in
            observe(modifier.attribute, host: host, subgraph: subgraph, depth: depth)
        }
    }

    private static func observe(_ source: Attribute<Self>, host: ViewGraph, subgraph: Subgraph, depth: Int) {
        let observer = Attribute<Value>(subgraph, isEqual: { $0 == $1 }) { source.value.value }
        observer.order = depth
        observer.observeSettled(in: host) { [weak source] old, value in
            guard let current = source?.peekValue, old != nil || current.initial else { return }
            current.action(old ?? value, value)
        }
    }
}

/// `.task`: starts on appear, cancelled on disappear (or when `id` changes).
public struct _TaskModifier<ID: Equatable>: ViewModifier {
    let id: ID
    let start: @MainActor () -> Task<Void, Never>
    public typealias Body = Never

    public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        run(modifier.attribute, host: inputs.host, subgraph: inputs.subgraph, depth: inputs.depth)
        return body(inputs)
    }

    public static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs, body: @escaping @MainActor (_ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let host = inputs.host, depth = inputs.depth
        return makeListPresence(modifier: modifier, inputs: inputs, list: body(inputs).list) { [unowned host] subgraph in
            run(modifier.attribute, host: host, subgraph: subgraph, depth: depth)
        }
    }

    private static func run(_ source: Attribute<Self>, host: ViewGraph, subgraph: Subgraph, depth: Int) {
        let running = LastValue<Task<Void, Never>>()
        let id = Attribute<ID>(subgraph, isEqual: { $0 == $1 }) { source.value.id }
        id.order = depth
        id.onChange = { [weak source, unowned host] _ in
            host.enqueueAfterUpdate {
                running.value?.cancel()
                guard let source, !source.isDestroyed, let task = source.peekValue else { return }
                running.value = task.start()
            }
        }
        id.isEager = true
        subgraph.onDestroy { running.value?.cancel() }
    }
}

/// The API takes a closure that can be nil as Apple's does, without the actor: for `isOn ? { ... } : nil` the compiler (Swift 6.4) fails with it,
/// and gives no reason.
@MainActor func onMainActor(_ action: (() -> Void)?) -> (@MainActor () -> Void)? {
    guard let action else { return nil }
    return { action() }
}

extension View {
    public func onAppear(perform action: (() -> Void)? = nil) -> some View {
        modifier(_AppearanceActionModifier(appear: onMainActor(action), disappear: nil))
    }

    public func onDisappear(perform action: (() -> Void)? = nil) -> some View {
        modifier(_AppearanceActionModifier(appear: nil, disappear: onMainActor(action)))
    }

    public func onChange<V: Equatable>(of value: V, initial: Bool = false, _ action: @escaping @MainActor (_ oldValue: V, _ newValue: V) -> Void) -> some View {
        modifier(_ValueActionModifier(value: value, initial: initial, action: action))
    }

    public func onChange<V: Equatable>(of value: V, initial: Bool = false, _ action: @escaping @MainActor () -> Void) -> some View {
        modifier(_ValueActionModifier(value: value, initial: initial) { _, _ in action() })
    }

    /// `name` labels the task for debugging; `file`/`line` identify the call site.
    public func task(name: String? = nil, priority: TaskPriority = .userInitiated, file: String = #fileID, line: Int = #line, _ action: @escaping @MainActor @Sendable () async -> Void) -> some View {
        task(id: 0, name: name, priority: priority, file: file, line: line, action)
    }

    public func task<T: Equatable>(id value: T, name: String? = nil, priority: TaskPriority = .userInitiated, file: String = #fileID, line: Int = #line, _ action: @escaping @MainActor @Sendable () async -> Void) -> some View {
        modifier(_TaskModifier(id: value) {
            Task(name: name, priority: priority, operation: action)
        })
    }

    @available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
    public func task(name: String? = nil, executorPreference executor: any TaskExecutor,
                     priority: TaskPriority = .userInitiated, file: String = #fileID, line: Int = #line,
                     action: @escaping @Sendable @isolated(any) () async -> Void) -> some View {
        task(id: 0, name: name, executorPreference: executor, priority: priority, file: file, line: line, action)
    }

    @available(macOS 15, iOS 18, tvOS 18, watchOS 11, visionOS 2, *)
    public func task<ID: Equatable>(id value: ID, name: String? = nil, executorPreference executor: any TaskExecutor,
                                    priority: TaskPriority = .userInitiated, file: String = #fileID, line: Int = #line,
                                    _ action: @escaping @Sendable @isolated(any) () async -> Void) -> some View {
        modifier(_TaskModifier(id: value) {
            // The preference applies to unisolated work. An isolated action
            // still switches to its actor when invoked.
            Task(name: name, executorPreference: executor, priority: priority) { await action() }
        })
    }
}
