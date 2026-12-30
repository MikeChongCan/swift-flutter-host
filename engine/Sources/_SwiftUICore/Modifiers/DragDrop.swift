import Foundation
import CoreTransferable
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

// Drag & drop. The core only routes events: backends hand dropped items over as platform item
// providers (`NSItemProvider` on Apple platforms) and ask drag sources for one.

struct _DropModifier: PlatformEffectModifier {
    static var hasActions: Bool { true }
    let types: [String]
    let isTargeted: Binding<Bool>?
    let delegate: (any _DropHandler)
    var enabled = true
    var needsSession = false

    static var pathComponent: String { "onDrop" }
    func effect(size: CGSize) -> DisplayEffect { .opacity(1) }

    func actions(modifier: Attribute<Self>) -> RenderActions {
        var actions = RenderActions()
        actions.dropTypes = types
        actions.dropTargeted = { [weak modifier] targeted in
            guard let modifier else { return }
            AnyAttribute.withoutDependencies {
                let value = modifier.value
                guard value.enabled || !targeted else { return }
                if let isTargeted = value.isTargeted, isTargeted.wrappedValue != targeted {
                    isTargeted.wrappedValue = targeted
                }
                value.delegate.targeted(targeted)
            }
        }
        actions.dropUpdated = { [weak modifier] location in
            guard let modifier else { return }
            AnyAttribute.withoutDependencies {
                if modifier.value.enabled { modifier.value.delegate.updated(location: location) }
            }
        }
        actions.drop = { [weak modifier] providers, location in
            guard let modifier else { return false }
            return AnyAttribute.withoutDependencies {
                let value = modifier.value
                guard value.enabled else { return false }
                return value.delegate.perform(providers: providers, location: location, types: value.types)
            }
        }
        return actions
    }

    func actions(modifier: Attribute<Self>, inputs: _ViewInputs) -> RenderActions {
        var actions = actions(modifier: modifier)
        let environment = inputs.environment
        let backend = inputs.host.renderer.backend
        if !backend.supportsLocalTransfer {
            let values = environment.value
            if needsSession { backend.reportUnsupported("dropDestination session details", path: inputs.path) }
            if values._configureDrop != nil { backend.reportUnsupported("dropConfiguration", path: inputs.path) }
            if values._dropObserver != nil { backend.reportUnsupported("onDropSessionUpdated", path: inputs.path) }
        }
        actions.localDrop = { [weak modifier, weak environment] in
            guard let value = modifier?.value, let environment = environment?.value,
                  value.enabled, environment.isEnabled else { return nil }
            return LocalDropDestination(handler: value.delegate, types: value.types,
                                        configure: environment._configureDrop, notify: environment._dropObserver)
        }
        return actions
    }
}

@MainActor
protocol _DropHandler {
    func targeted(_ value: Bool)
    func updated(location: CGPoint)
    func perform(providers: [AnyObject], location: CGPoint, types: [String]) -> Bool
    func acceptsLocal(_ payload: LocalDragPayload, types: [String]) -> Bool
    func performLocal(_ payload: LocalDragPayload, session: DropSession, types: [String],
                      completion: @escaping @MainActor (Bool) -> Void)
}

struct _DragModifier: PlatformEffectModifier {
    static var hasActions: Bool { true }
    let makePayload: @MainActor (EnvironmentValues) -> LocalDragPayload?

    init(makePayload: @escaping @MainActor (EnvironmentValues) -> LocalDragPayload?) {
        self.makePayload = makePayload
    }

    init(makeItem: @escaping @MainActor () -> AnyObject?) {
        makePayload = { _ in makeItem().map { LocalDragPayload(providers: [$0]) } }
    }
    static var pathComponent: String { "onDrag" }
    func effect(size: CGSize) -> DisplayEffect { .opacity(1) }

    func actions(modifier: Attribute<Self>, inputs: _ViewInputs) -> RenderActions {
        var actions = RenderActions()
        let environment = inputs.environment
        let backend = inputs.host.renderer.backend
        let path = inputs.path
        let read: @MainActor () -> LocalDragPayload? = { [weak modifier, weak environment] in
            AnyAttribute.withoutDependencies {
                guard let value = modifier?.value, let environment = environment?.value,
                      environment.isEnabled else { return nil }
                let configuration = environment._dragConfiguration
                guard var payload = value.makePayload(environment), payload.itemCount > 0 else { return nil }
                if configuration.allowAlias || configuration.allowDelete {
                    backend.reportUnsupported("dragConfiguration alias and delete operations", path: path)
                }
                payload.operations = payload.reorderContainer == nil ? configuration.localOperations : .move
                payload.notify = environment._dragObserver
                return payload.operations.isEmpty ? nil : payload
            }
        }
        actions.localDrag = read
        actions.dragItem = {
            guard let payload = read() else { return nil }
            if payload.providers.count != 1 || !payload.operations.contains(.copy) {
                backend.reportUnsupported("dragContainer or dragConfiguration requires local transfer support", path: path)
                return nil
            }
            if payload.operations != .copy {
                backend.reportUnsupported("dragConfiguration operation negotiation requires local transfer support", path: path)
            }
            return payload.providers.first
        }
        return actions
    }
}

#if canImport(UniformTypeIdentifiers)
/// Mirrors `SwiftUI.DropInfo`.
@MainActor
public struct DropInfo {
    public let location: CGPoint
    let providers: [NSItemProvider]

    public func hasItemsConforming(to contentTypes: [UTType]) -> Bool {
        providers.contains { provider in
            contentTypes.contains { type in provider.hasItemConformingToTypeIdentifier(type.identifier) }
        }
    }

    public func itemProviders(for contentTypes: [UTType]) -> [NSItemProvider] {
        providers.filter { provider in
            contentTypes.contains { type in provider.hasItemConformingToTypeIdentifier(type.identifier) }
        }
    }
}

public enum DropOperation: Hashable, Sendable { case cancel, forbidden, copy, move, delete, alias }

public struct DropProposal: Sendable {
    public let operation: DropOperation
    public init(operation: DropOperation) { self.operation = operation }
}

/// Mirrors `SwiftUI.DropDelegate`.
@MainActor @preconcurrency
public protocol DropDelegate {
    func validateDrop(info: DropInfo) -> Bool
    func performDrop(info: DropInfo) -> Bool
    func dropEntered(info: DropInfo)
    func dropUpdated(info: DropInfo) -> DropProposal?
    func dropExited(info: DropInfo)
}

extension DropDelegate {
    public func validateDrop(info: DropInfo) -> Bool { true }
    public func dropEntered(info: DropInfo) {}
    public func dropUpdated(info: DropInfo) -> DropProposal? { nil }
    public func dropExited(info: DropInfo) {}
}

private struct ClosureDropHandler: _DropHandler {
    let action: @MainActor ([NSItemProvider], CGPoint) -> Bool
    func targeted(_ value: Bool) {}
    func updated(location: CGPoint) {}
    func perform(providers: [AnyObject], location: CGPoint, types: [String]) -> Bool {
        let matching = providers.compactMap { $0 as? NSItemProvider }.filter { provider in
            types.contains { provider.hasItemConformingToTypeIdentifier($0) }
        }
        guard !matching.isEmpty else { return false }
        return action(matching, location)
    }
}

private struct DelegateDropHandler: _DropHandler {
    let delegate: any DropDelegate
    private func info(at location: CGPoint) -> DropInfo {
        DropInfo(location: location, providers: DragSessions.items.compactMap { $0 as? NSItemProvider })
    }
    func targeted(_ value: Bool) {
        let info = info(at: DragSessions.location)
        if value { delegate.dropEntered(info: info) } else { delegate.dropExited(info: info) }
    }
    func updated(location: CGPoint) { _ = delegate.dropUpdated(info: info(at: location)) }
    func perform(providers: [AnyObject], location: CGPoint, types: [String]) -> Bool {
        let info = DropInfo(location: location, providers: providers.compactMap { $0 as? NSItemProvider })
        guard delegate.validateDrop(info: info) else { return false }
        return delegate.performDrop(info: info)
    }
}

extension View {
    public func onDrop(of supportedContentTypes: [UTType], isTargeted: Binding<Bool>?, perform action: @escaping @MainActor ([NSItemProvider]) -> Bool) -> some View {
        modifier(_DropModifier(types: supportedContentTypes.map(\.identifier), isTargeted: isTargeted, delegate: ClosureDropHandler { providers, _ in action(providers) }))
    }

    public func onDrop(of supportedContentTypes: [UTType], isTargeted: Binding<Bool>?, perform action: @escaping @MainActor ([NSItemProvider], CGPoint) -> Bool) -> some View {
        modifier(_DropModifier(types: supportedContentTypes.map(\.identifier), isTargeted: isTargeted, delegate: ClosureDropHandler(action: action)))
    }

    public func onDrop(of supportedContentTypes: [UTType], delegate: any DropDelegate) -> some View {
        modifier(_DropModifier(types: supportedContentTypes.map(\.identifier), isTargeted: nil, delegate: DelegateDropHandler(delegate: delegate)))
    }

    /// Drag source: `data` builds the item provider when a drag starts.
    public func onDrag(_ data: @escaping @MainActor () -> NSItemProvider) -> some View {
        modifier(_DragModifier(makeItem: data))
    }

    public func onDrag<V: View>(_ data: @escaping @MainActor () -> NSItemProvider, @ViewBuilder preview: () -> V) -> some View {
        modifier(_DragModifier(makeItem: data))._unsupported(true, "onDrag custom preview")
    }
}
#endif

// MARK: - Drag sessions (macOS 26)

/// Which operations a drag started in this view allows.
public struct DragConfiguration: Sendable {
    public var allowMove: Bool
    public var allowCopy: Bool
    public var allowDelete: Bool
    public var allowAlias: Bool

    public init(allowMove: Bool = false, allowCopy: Bool = true, allowDelete: Bool = false, allowAlias: Bool = false) {
        self.allowMove = allowMove
        self.allowCopy = allowCopy
        self.allowDelete = allowDelete
        self.allowAlias = allowAlias
    }

    var localOperations: DropOperation.Set {
        var proposed: DropOperation.Set = []
        if allowCopy { proposed.insert(.copy) }
        if allowMove { proposed.insert(.move) }
        return proposed
    }
}

/// A drag in progress, as `onDragSessionUpdated` reports it.
public struct DragSession: Identifiable {
    public struct ID: Hashable, Sendable {
        let value: UUID
        init() { value = UUID() }
    }

    public enum Phase: Hashable, Sendable {
        case initial, active
        case ending(DropOperation), ended(DropOperation)
        case dataTransferCompleted
    }

    public let id: ID
    public var phase: Phase
    let itemIDs: [AnyHashable]

    init(id: ID = .init(), phase: Phase, itemIDs: [AnyHashable] = []) {
        self.id = id
        self.phase = phase
        self.itemIDs = itemIDs
    }

    public func draggedItemIDs<ItemID: Hashable>(for type: ItemID.Type) -> [ItemID] {
        itemIDs.compactMap { $0.base as? ItemID }
    }
}

/// Drag sessions started by this app's drag sources; backends report their phases.
@MainActor
public enum DragSessions {
    final class Observer {
        var action: @MainActor (DragSession) -> Void = { _ in }
    }

    static var observers: [ObjectIdentifier: Observer] = [:]

    /// What the drag over the window carries (platform item providers), and where it is in the target it enters or
    /// leaves: for the delegate's `DropInfo` before the drop. Set by backends that know.
    public static var items: [AnyObject] = []
    public static var location = CGPoint.zero

    /// Called by backends when a drag starts and ends.
    public static func update(_ phase: DragSession.Phase) {
        if phase == .initial || nativeID == nil { nativeID = .init() }
        guard let nativeID else { return }
        let session = DragSession(id: nativeID, phase: phase)
        for observer in Array(observers.values) { observer.action(session) }
        if case .ended = phase { self.nativeID = nil }
    }

    private static var nativeID: DragSession.ID?
}

struct _DragSessionObserverModifier: ViewModifier {
    let action: @MainActor (DragSession) -> Void
    @State private var observer = DragSessions.Observer()

    func body(content: Content) -> some View {
        observer.action = action
        let observer = self.observer
        return content
            .environment(\._dragObserver, action)
            .onAppear { DragSessions.observers[ObjectIdentifier(observer)] = observer }
            .onDisappear { DragSessions.observers[ObjectIdentifier(observer)] = nil }
    }
}

extension View {
    /// Calls `action` as a drag started by this app moves through its phases.
    public func onDragSessionUpdated(_ action: @escaping @MainActor (DragSession) -> Void) -> some View {
        modifier(_DragSessionObserverModifier(action: action))
    }
}
