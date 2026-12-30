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
    var observer: ((DropSession) -> Void)? = nil

    static var pathComponent: String { "onDrop" }
    func effect(size: CGSize) -> DisplayEffect { .opacity(1) }

    func actions(modifier: Attribute<Self>) -> RenderActions {
        var actions = RenderActions()
        actions.dropTypes = types
        actions.activeDropTypes = { [weak modifier] in
            guard let modifier, !modifier.isDestroyed else { return [] }
            return AnyAttribute.withoutDependencies { modifier.value.types }
        }
        actions.dropObserver = { [weak modifier] session in
            guard let modifier, !modifier.isDestroyed else { return }
            AnyAttribute.withoutDependencies { modifier.value.observer?(session) }
        }
        actions.dropValidation = { [weak modifier] point in
            guard let modifier, !modifier.isDestroyed else { return false }
            return AnyAttribute.withoutDependencies { modifier.value.delegate.validate(location: point) }
        }
        actions.dropProposal = { [weak modifier] point in
            guard let modifier, !modifier.isDestroyed else { return .cancel }
            return AnyAttribute.withoutDependencies { modifier.value.delegate.proposal(location: point) }
        }
        actions.dropTargeted = { [weak modifier] targeted in
            guard let modifier, !modifier.isDestroyed else { return }
            AnyAttribute.withoutDependencies {
                let value = modifier.value
                if let isTargeted = value.isTargeted, isTargeted.wrappedValue != targeted {
                    isTargeted.wrappedValue = targeted
                }
                value.delegate.targeted(targeted)
            }
        }
        actions.dropUpdated = { [weak modifier] location in
            guard let modifier, !modifier.isDestroyed else { return }
            AnyAttribute.withoutDependencies { modifier.value.delegate.updated(location: location) }
        }
        actions.drop = { [weak modifier] providers, location in
            guard let modifier, !modifier.isDestroyed else { return false }
            return AnyAttribute.withoutDependencies {
                modifier.value.delegate.perform(providers: providers, location: location, types: modifier.value.types)
            }
        }
        return actions
    }
}

@MainActor
protocol _DropHandler {
    func targeted(_ value: Bool)
    func validate(location: CGPoint) -> Bool
    func proposal(location: CGPoint) -> DropOperation?
    func updated(location: CGPoint)
    func perform(providers: [AnyObject], location: CGPoint, types: [String]) -> Bool
}

extension _DropHandler {
    func validate(location: CGPoint) -> Bool { true }
    func proposal(location: CGPoint) -> DropOperation? { nil }
}

struct _DragModifier: PlatformEffectModifier {
    static var hasActions: Bool { true }
    let makeItem: @MainActor () -> AnyObject?
    var makeItems: (@MainActor () -> _DragPayload?)? = nil
    static var pathComponent: String { "onDrag" }
    func effect(size: CGSize) -> DisplayEffect { .opacity(1) }

    func actions(modifier: Attribute<Self>) -> RenderActions {
        var actions = RenderActions()
        if makeItems != nil {
            actions.dragItems = { [weak modifier] in
                guard let modifier, !modifier.isDestroyed else { return nil }
                return AnyAttribute.withoutDependencies { modifier.value.makeItems?() }
            }
        }
        actions.dragItem = { [weak modifier] in
            guard let modifier, !modifier.isDestroyed else { return nil }
            return AnyAttribute.withoutDependencies { modifier.value.makeItem() }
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

public enum DropOperation: Hashable, Sendable { case cancel, forbidden, copy, move }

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
    func validate(location: CGPoint) -> Bool { delegate.validateDrop(info: info(at: location)) }
    func proposal(location: CGPoint) -> DropOperation? { delegate.dropUpdated(info: info(at: location))?.operation }
    func updated(location: CGPoint) { _ = proposal(location: location) }
    func perform(providers: [AnyObject], location: CGPoint, types: [String]) -> Bool {
        let info = DropInfo(location: location, providers: providers.compactMap { $0 as? NSItemProvider })
        guard DragSessions.interaction != nil || delegate.validateDrop(info: info) else { return false }
        return delegate.performDrop(info: info)
    }
}

extension View {
    public func onDrop(of supportedContentTypes: [UTType], isTargeted: Binding<Bool>?, perform action: @escaping @MainActor ([NSItemProvider]) -> Bool) -> some View {
        modifier(_DropDestination(types: supportedContentTypes.map(\.identifier), isTargeted: isTargeted, delegate: ClosureDropHandler { providers, _ in action(providers) }))
    }

    public func onDrop(of supportedContentTypes: [UTType], isTargeted: Binding<Bool>?, perform action: @escaping @MainActor ([NSItemProvider], CGPoint) -> Bool) -> some View {
        modifier(_DropDestination(types: supportedContentTypes.map(\.identifier), isTargeted: isTargeted, delegate: ClosureDropHandler(action: action)))
    }

    public func onDrop(of supportedContentTypes: [UTType], delegate: any DropDelegate) -> some View {
        modifier(_DropDestination(types: supportedContentTypes.map(\.identifier), isTargeted: nil, delegate: DelegateDropHandler(delegate: delegate)))
    }

    /// Drag source: `data` builds the item provider when a drag starts.
    public func onDrag(_ data: @escaping @MainActor () -> NSItemProvider) -> some View {
        modifier(_DragSource { _ in _DragPayload(providers: [data()]) })
    }

    public func onDrag<V: View>(_ data: @escaping @MainActor () -> NSItemProvider, @ViewBuilder preview: () -> V) -> some View {
        modifier(_DragSource(preview: AnyView(preview())) { _ in _DragPayload(providers: [data()]) })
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

    public init(allowMove: Bool = true, allowCopy: Bool = true, allowDelete: Bool = false, allowAlias: Bool = false) {
        self.allowMove = allowMove
        self.allowCopy = allowCopy
        self.allowDelete = allowDelete
        self.allowAlias = allowAlias
    }
}

/// A drag in progress, as `onDragSessionUpdated` reports it.
public struct DragSession: Identifiable {
    public enum Phase {
        case initial, active
        case ended(DropOperation)
        case dataTransferCompleted
    }

    public struct ID: Hashable, Sendable {
        let value = UUID()
    }

    public var phase: Phase
    public var id = ID()
    public var location = CGPoint.zero
    public var draggedItemIndex = 0
    var ids: [AnyHashable] = []
    public func draggedItemIDs<ItemID: Hashable>(for type: ItemID.Type) -> [ItemID] {
        ids.compactMap { $0.base as? ItemID }
    }
}

/// Drag sessions started by this app's drag sources; backends report their phases.
@MainActor
public enum DragSessions {
    final class Observer {
        var action: (DragSession) -> Void = { _ in }
    }

    static var interaction: DragInteraction?
    static var observers: [ObjectIdentifier: Observer] = [:]

    /// What the drag over the window carries (platform item providers), and where it is in the target it enters or
    /// leaves: for the delegate's `DropInfo` before the drop. Set by backends that know.
    public static var items: [AnyObject] = []
    public static var location = CGPoint.zero

    /// Called by backends when a drag starts and ends.
    public static func update(_ phase: DragSession.Phase) {
        for observer in observers.values { observer.action(DragSession(phase: phase)) }
    }
}

struct _DragSessionObserverModifier: ViewModifier {
    let action: (DragSession) -> Void
    @State private var observer = DragSessions.Observer()

    func body(content: Content) -> some View {
        observer.action = action
        let observer = self.observer
        return content
            .transformEnvironment(\.dragContext) { $0.observe = action }
            .onAppear { DragSessions.observers[ObjectIdentifier(observer)] = observer }
            .onDisappear { DragSessions.observers[ObjectIdentifier(observer)] = nil }
    }
}

extension View {
    public func dragConfiguration(_ configuration: DragConfiguration) -> some View {
        if configuration.allowAlias || configuration.allowDelete {
            UnsupportedNotes.shared.add("dragConfiguration: alias and delete")
        }
        return transformEnvironment(\.dragContext) { $0.configuration = configuration }
    }

    public func onDragSessionUpdated(_ action: @escaping (DragSession) -> Void) -> some View {
        modifier(_DragSessionObserverModifier(action: action))
    }

    public func onDropSessionUpdated(_ action: @escaping (DropSession) -> Void) -> some View {
        transformEnvironment(\.dragContext) { $0.drop = action }
    }

    public func draggable<ItemID: Hashable & Sendable>(containerItemID: ItemID, containerNamespace: Namespace.ID? = nil) -> some View {
        modifier(_DragSource { context in
            guard let container = context.containers[containerNamespace] else {
                UnsupportedNotes.shared.add("draggable: no matching drag container")
                return nil
            }
            let current = AnyHashable(containerItemID)
            let selected = context.selection[containerNamespace]?() ?? []
            return container(selected.contains(current) ? selected : [current], current)
        })
    }

    public func dragContainerSelection<ItemID: Hashable & Sendable>(_ selection: @autoclosure @escaping () -> [ItemID], containerNamespace: Namespace.ID? = nil) -> some View {
        transformEnvironment(\.dragContext) { context in
            context.selection[containerNamespace] = { selection().map(AnyHashable.init) }
        }
    }

    public func dragContainer<ItemID: Hashable & Sendable, Item: Transferable, Data: Collection>(for itemType: Item.Type = Item.self, itemID: KeyPath<Item, ItemID>, in namespace: Namespace.ID? = nil, _ payload: @escaping (_ draggedItemIDs: [ItemID]) -> Data) -> some View where Item == Data.Element {
        transformEnvironment(\.dragContext) { context in
            context.containers[namespace] = { ids, current in
                let items = Array(payload(ids.compactMap { $0.base as? ItemID }))
                var result = _DragPayload(items: items)
                result.ids = items.map { AnyHashable($0[keyPath: itemID]) }
                result.index = result.ids.firstIndex(of: current) ?? 0
                return result
            }
        }
    }

    public func dragContainer<Item: Transferable & Identifiable, Data: Collection>(for itemType: Item.Type = Item.self, in namespace: Namespace.ID? = nil, _ payload: @escaping ([Item.ID]) -> Data) -> some View where Item == Data.Element, Item.ID: Sendable {
        dragContainer(for: itemType, itemID: \.id, in: namespace, payload)
    }
}
