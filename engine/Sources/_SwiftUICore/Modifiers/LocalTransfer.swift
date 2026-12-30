import Foundation
import CoreTransferable
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if canImport(UniformTypeIdentifiers)
import UniformTypeIdentifiers
#endif

extension DropOperation {
    public struct Set: OptionSet, Sendable {
        public let rawValue: Int

        public init(rawValue: Int) { self.rawValue = rawValue }

        public static let cancel = Self(rawValue: 1 << 0)
        public static let forbidden = Self(rawValue: 1 << 1)
        public static let copy = Self(rawValue: 1 << 2)
        public static let move = Self(rawValue: 1 << 3)
        public static let delete = Self(rawValue: 1 << 4)
        public static let alias = Self(rawValue: 1 << 5)
    }
}

public struct DropConfiguration {
    public let operation: DropOperation
    public var acceptedItemCount: Int?

    public init(operation: DropOperation) {
        self.operation = operation
    }
}

public struct DropSession: Identifiable, CustomDebugStringConvertible {
    public struct ID: Hashable, Sendable {
        let value: UUID
    }

    public enum Phase: Hashable, Sendable {
        case entering, active, exiting
        case ended(DropOperation)
        case dataTransferCompleted
    }

    public struct LocalSession {
        let itemIDs: [AnyHashable]

        public func draggedItemIDs<ItemID: Hashable>(for type: ItemID.Type) -> [ItemID] {
            itemIDs.compactMap { $0.base as? ItemID }
        }
    }

    public let id: ID
    public let localSession: LocalSession?
    public let suggestedOperations: DropOperation.Set
    public var location: CGPoint
    public var size: CGSize
    public var phase: Phase
    public var itemsCount: Int
    public var debugDescription: String { "DropSession(\(phase), \(itemsCount) items at \(location))" }
}

/// In-process drag data. The providers remain available for representations and legacy drop handlers.
@_spi(FlutterBackend) public struct LocalDragPayload {
    public let providers: [AnyObject]
    let values: [Any]
    let itemIDs: [AnyHashable]
    let reorderContainer: ReorderContainerIdentity?
    let id: DragSession.ID
    public internal(set) var operations: DropOperation.Set = .copy
    var notify: (@MainActor (DragSession) -> Void)?

    init(providers: [AnyObject], values: [Any] = [], itemIDs: [AnyHashable] = [],
         reorderContainer: ReorderContainerIdentity? = nil, id: DragSession.ID = .init()) {
        self.providers = providers
        self.values = values
        self.itemIDs = itemIDs
        self.reorderContainer = reorderContainer
        self.id = id
    }

    var itemCount: Int { reorderContainer == nil ? providers.count : itemIDs.count }

    @MainActor public func report(_ phase: DragSession.Phase) {
        notify?(DragSession(id: id, phase: phase, itemIDs: itemIDs))
    }

    public func session(at location: CGPoint, in size: CGSize, phase: DropSession.Phase) -> DropSession {
        DropSession(id: .init(value: id.value), localSession: .init(itemIDs: itemIDs), suggestedOperations: operations,
                    location: location, size: size, phase: phase, itemsCount: itemCount)
    }

    public func accepted(by configuration: DropConfiguration) -> Self {
        guard let limit = configuration.acceptedItemCount else { return self }
        let count = max(0, limit)
        // An identifier associated with a provider exists only for typed, identified payloads.
        var accepted = Self(providers: Array(providers.prefix(count)), values: Array(values.prefix(count)),
                            itemIDs: Array(itemIDs.prefix(count)), reorderContainer: reorderContainer, id: id)
        accepted.operations = operations
        accepted.notify = notify
        return accepted
    }
}

extension _DropHandler {
    func acceptsLocal(_ payload: LocalDragPayload, types: [String]) -> Bool {
        payload.providers.contains { item in
            guard let provider = item as? NSItemProvider else { return false }
            return types.contains { provider.hasItemConformingToTypeIdentifier($0) }
        }
    }

    func performLocal(_ payload: LocalDragPayload, session: DropSession, types: [String],
                      completion: @escaping @MainActor (Bool) -> Void) {
        completion(perform(providers: payload.providers, location: session.location, types: types))
    }
}

@_spi(FlutterBackend) @MainActor public struct LocalDropDestination {
    let handler: any _DropHandler
    let types: [String]
    let configure: (@MainActor (DropSession) -> DropConfiguration)?
    let notify: (@MainActor (DropSession) -> Void)?

    public func accepts(_ payload: LocalDragPayload) -> Bool { handler.acceptsLocal(payload, types: types) }

    public func configuration(for session: DropSession, payload: LocalDragPayload) -> DropConfiguration {
        let defaultOperation: DropOperation = payload.operations.contains(.copy) ? .copy : .move
        return configure?(session) ?? .init(operation: defaultOperation)
    }

    public func report(_ session: DropSession) { notify?(session) }

    public func perform(payload: LocalDragPayload, session: DropSession,
                        completion: @escaping @MainActor (Bool) -> Void) {
        guard handler.acceptsLocal(payload, types: types) else { completion(false); return }
        handler.performLocal(payload, session: session, types: types, completion: completion)
    }
}

private struct DragContainerEntry {
    let itemType: ObjectIdentifier
    let idType: ObjectIdentifier
    let namespace: Namespace.ID?
    let payload: @MainActor ([AnyHashable]) -> LocalDragPayload?
}

private struct DragSelectionEntry {
    let idType: ObjectIdentifier
    let namespace: Namespace.ID?
    let selection: @MainActor () -> [AnyHashable]
}

private enum DragContainersKey: EnvironmentKey { static var defaultValue: [DragContainerEntry] { [] } }
private enum DragSelectionKey: EnvironmentKey { static var defaultValue: [DragSelectionEntry] { [] } }
private enum DragConfigurationKey: EnvironmentKey { static let defaultValue = DragConfiguration() }
private enum DropConfigurationKey: EnvironmentKey {
    static var defaultValue: (@MainActor (DropSession) -> DropConfiguration)? { nil }
}
private enum DragObserverKey: EnvironmentKey {
    static var defaultValue: (@MainActor (DragSession) -> Void)? { nil }
}
private enum DropObserverKey: EnvironmentKey {
    static var defaultValue: (@MainActor (DropSession) -> Void)? { nil }
}
private enum SpringLoadingKey: EnvironmentKey { static let defaultValue: SpringLoadingBehavior? = nil }
private enum AutomaticSpringLoadingKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    fileprivate var dragContainers: [DragContainerEntry] {
        get { self[DragContainersKey.self] }
        set { self[DragContainersKey.self] = newValue }
    }

    fileprivate var dragSelection: [DragSelectionEntry] {
        get { self[DragSelectionKey.self] }
        set { self[DragSelectionKey.self] = newValue }
    }

    var _dragConfiguration: DragConfiguration {
        get { self[DragConfigurationKey.self] }
        set { self[DragConfigurationKey.self] = newValue }
    }

    var _configureDrop: (@MainActor (DropSession) -> DropConfiguration)? {
        get { self[DropConfigurationKey.self] }
        set { self[DropConfigurationKey.self] = newValue }
    }

    var _dragObserver: (@MainActor (DragSession) -> Void)? {
        get { self[DragObserverKey.self] }
        set { self[DragObserverKey.self] = newValue }
    }

    var _dropObserver: (@MainActor (DropSession) -> Void)? {
        get { self[DropObserverKey.self] }
        set { self[DropObserverKey.self] = newValue }
    }

    public internal(set) var springLoadingBehavior: SpringLoadingBehavior {
        get { self[SpringLoadingKey.self] ?? .automatic }
        set { self[SpringLoadingKey.self] = newValue }
    }

    var hasSpringLoadingPolicy: Bool { self[SpringLoadingKey.self] != nil || _springLoadsAutomatically }

    var _springLoadsAutomatically: Bool {
        get { self[AutomaticSpringLoadingKey.self] }
        set { self[AutomaticSpringLoadingKey.self] = newValue }
    }
}

@MainActor
func transferableDragPayload<T: Transferable>(_ items: [T], itemIDs: [AnyHashable] = []) -> LocalDragPayload {
    let providers = items.map { item in
        let provider = NSItemProvider()
        let value = UncheckedSendable(item)
        provider.register(value.value)
        return provider
    }
    return LocalDragPayload(providers: providers, values: items, itemIDs: itemIDs)
}

@MainActor
func selectedDragItemIDs(startingWith id: AnyHashable, idType: ObjectIdentifier, namespace: Namespace.ID?, in environment: EnvironmentValues) -> [AnyHashable] {
    let selection = environment.dragSelection.last { $0.idType == idType && $0.namespace == namespace }?.selection() ?? []
    var seen: Set<AnyHashable> = []
    return selection.contains(id) ? selection.filter { seen.insert($0).inserted } : [id]
}

@MainActor
private func containerPayload<ItemID: Hashable>(for id: ItemID, itemType: ObjectIdentifier?,
                                               namespace: Namespace.ID?, in environment: EnvironmentValues) -> (() -> LocalDragPayload?)? {
    let idType = ObjectIdentifier(ItemID.self)
    guard let container = environment.dragContainers.last(where: {
        $0.idType == idType && $0.namespace == namespace && (itemType == nil || itemType == $0.itemType)
    }) else { return nil }
    return {
        let ids = selectedDragItemIDs(startingWith: AnyHashable(id), idType: idType, namespace: namespace, in: environment)
        return container.payload(ids)
    }
}

extension View {
    public func dragConfiguration(_ configuration: DragConfiguration) -> some View {
        environment(\._dragConfiguration, configuration)
    }

    public func dropConfiguration(_ configuration: @escaping @MainActor (DropSession) -> DropConfiguration) -> some View {
        environment(\._configureDrop, configuration)
    }

    public func onDropSessionUpdated(_ onUpdate: @escaping @MainActor (DropSession) -> Void) -> some View {
        environment(\._dropObserver, onUpdate)
    }

    public func springLoadingBehavior(_ behavior: SpringLoadingBehavior) -> some View {
        environment(\.springLoadingBehavior, behavior)
    }

    public func itemProvider(_ action: (@MainActor () -> NSItemProvider?)?) -> some View {
        modifier(_DragModifier(makeItem: { action?() }))
    }

    public func dragContainer<Item: Transferable & Identifiable, Data: Collection>(
        for itemType: Item.Type = Item.self, in namespace: Namespace.ID? = nil,
        _ payload: @escaping @MainActor ([Item.ID]) -> Data
    ) -> some View where Item == Data.Element, Item.ID: Sendable {
        dragContainer(for: itemType, itemID: \.id, in: namespace, payload)
    }

    public func dragContainer<ItemID: Hashable & Sendable, Item: Transferable, Data: Collection>(
        for itemType: Item.Type = Item.self, itemID: KeyPath<Item, ItemID>, in namespace: Namespace.ID? = nil,
        _ payload: @escaping @MainActor ([ItemID]) -> Data
    ) -> some View where Item == Data.Element {
        let entry = DragContainerEntry(itemType: ObjectIdentifier(itemType), idType: ObjectIdentifier(ItemID.self),
                                       namespace: namespace) { ids in
            let items = Array(payload(ids.compactMap { $0.base as? ItemID }))
            guard !items.isEmpty else { return nil }
            return transferableDragPayload(items, itemIDs: items.map { AnyHashable($0[keyPath: itemID]) })
        }
        return transformEnvironment(\.dragContainers) { $0.append(entry) }
    }

    public func dragContainerSelection<ItemID: Hashable & Sendable>(
        _ selection: @autoclosure @escaping @MainActor () -> [ItemID], containerNamespace: Namespace.ID? = nil
    ) -> some View {
        let entry = DragSelectionEntry(idType: ObjectIdentifier(ItemID.self), namespace: containerNamespace) {
            selection().map(AnyHashable.init)
        }
        return transformEnvironment(\.dragSelection) { $0.append(entry) }
    }

    public func draggable<ItemID: Hashable & Sendable>(
        containerItemID: ItemID, containerNamespace: Namespace.ID? = nil
    ) -> some View {
        modifier(_DragModifier(makePayload: { environment in
            containerPayload(for: containerItemID, itemType: nil, namespace: containerNamespace, in: environment)?()
        }))
    }

    public func draggable<Item: Transferable, ItemID: Hashable & Sendable>(
        _ itemType: Item.Type = Item.self, id: KeyPath<Item, ItemID>, containerNamespace: Namespace.ID? = nil,
        _ payload: @escaping @MainActor () -> Item?
    ) -> some View {
        modifier(_DragModifier(makePayload: { environment in
            guard let item = payload() else { return nil }
            let identifier = item[keyPath: id]
            if let container = containerPayload(for: identifier, itemType: ObjectIdentifier(itemType),
                                                namespace: containerNamespace, in: environment) {
                return container()
            }
            return transferableDragPayload([item], itemIDs: [AnyHashable(identifier)])
        }))
    }

    public func draggable<Item: Transferable & Identifiable>(
        _ itemType: Item.Type = Item.self, containerNamespace: Namespace.ID? = nil,
        _ item: @escaping @MainActor () -> Item?
    ) -> some View where Item.ID: Sendable {
        draggable(itemType, id: \.id, containerNamespace: containerNamespace, item)
    }

    public func draggable<Item: Transferable, ItemID: Hashable & Sendable>(
        _ itemType: Item.Type = Item.self, id: KeyPath<Item, ItemID>,
        item: @autoclosure @escaping @MainActor () -> Item?, containerNamespace: Namespace.ID? = nil
    ) -> some View {
        draggable(itemType, id: id, containerNamespace: containerNamespace, item)
    }

    public func draggable<Item: Transferable & Identifiable>(
        _ itemType: Item.Type = Item.self, item: @autoclosure @escaping @MainActor () -> Item?,
        containerNamespace: Namespace.ID? = nil
    ) -> some View where Item.ID: Sendable {
        draggable(itemType, id: \.id, containerNamespace: containerNamespace, item)
    }

    public func draggable<Item: Transferable & Identifiable>(
        _ item: @autoclosure @escaping @MainActor () -> Item,
        containerNamespace: Namespace.ID
    ) -> some View where Item.ID: Sendable {
        draggable(Item.self, id: \.id, containerNamespace: containerNamespace) { item() }
    }
}
