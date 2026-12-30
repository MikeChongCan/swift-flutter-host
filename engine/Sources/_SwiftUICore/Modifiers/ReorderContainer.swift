import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public struct ReorderableSingleCollectionIdentifier: Hashable, Sendable {
    public init() {}
}

public protocol DynamicViewContent<Data>: View {
    associatedtype Data: Collection
    var data: Data { get }
}

extension ForEach: DynamicViewContent where Content: View {}

extension ModifiedContent: DynamicViewContent where Content: DynamicViewContent, Modifier: ViewModifier {
    public var data: Content.Data { content.data }
}

public struct ReorderDifference<ItemID: Hashable & Sendable, CollectionID: Hashable & Sendable>: Hashable, Sendable {
    public struct Destination: Hashable, Sendable {
        public enum Position: Hashable, Sendable {
            case before(ItemID), end
        }

        public let position: Position
        public let collectionID: CollectionID

        public init(position: Position, collectionID: CollectionID) {
            self.position = position
            self.collectionID = collectionID
        }
    }

    public let sources: [ItemID]
    public let destination: Destination
}

extension ReorderDifference.Destination where CollectionID == ReorderableSingleCollectionIdentifier {
    public init(position: Position) { self.init(position: position, collectionID: .init()) }
}

struct ReorderItemKey: Hashable {
    let item: AnyHashable
    let collection: AnyHashable
}

@MainActor final class ReorderContainerIdentity {
    var frames: [ReorderItemKey: CGRect] = [:]
}

private struct ReorderScope {
    let identity: ReorderContainerIdentity
    let itemType: ObjectIdentifier
    let itemIDType: ObjectIdentifier
    let collectionIDType: ObjectIdentifier
    let identify: @MainActor (Any) -> AnyHashable?
    let move: @MainActor ([AnyHashable], AnyHashable?, AnyHashable) -> Bool
}

private enum ReorderScopeKey: EnvironmentKey {
    static var defaultValue: ReorderScope? { nil }
}

private extension EnvironmentValues {
    var reorderScope: ReorderScope? {
        get { self[ReorderScopeKey.self] }
        set { self[ReorderScopeKey.self] = newValue }
    }
}

private struct ReorderContainerModifier<Item, ItemID: Hashable & Sendable, CollectionID: Hashable & Sendable>: ViewModifier {
    let key: KeyPath<Item, ItemID>
    let enabled: Bool
    let move: @MainActor (ReorderDifference<ItemID, CollectionID>) -> Void
    @State private var identity = ReorderContainerIdentity()

    func body(content: Content) -> some View {
        let scope = ReorderScope(identity: identity, itemType: ObjectIdentifier(Item.self),
                                 itemIDType: ObjectIdentifier(ItemID.self), collectionIDType: ObjectIdentifier(CollectionID.self),
                                 identify: { ($0 as? Item).map { AnyHashable($0[keyPath: key]) } },
                                 move: { sources, successor, collection in
            let ids = sources.compactMap { $0.base as? ItemID }
            guard !ids.isEmpty, let collection = collection.base as? CollectionID else { return false }
            let before = successor?.base as? ItemID
            move(ReorderDifference(sources: ids, destination: .init(position: before.map { .before($0) } ?? .end,
                                                                    collectionID: collection)))
            return true
        })
        return content.environment(\.reorderScope, enabled ? scope : nil)
            ._unsupported(enabled, "reorderContainer empty destinations, drag autoscroll, and lifted-row placeholder")
    }
}

private enum ReorderEdge {
    case left, right, top, bottom

    var horizontal: Bool { self == .left || self == .right }
}

private struct ReorderDropHandler: _DropHandler {
    let scope: ReorderScope?
    let key: ReorderItemKey?
    let previous: AnyHashable?
    let next: AnyHashable?
    let following: @MainActor () -> [AnyHashable]

    func accepts(_ interaction: DragInteraction, types: [String]) -> Bool {
        guard let scope, let key else { return false }
        return interaction.reorderContainer === scope.identity && interaction.localIDs != [key.item]
    }

    func targeted(_ value: Bool) {}
    func updated(location: CGPoint) {}
    func perform(providers: [AnyObject], location: CGPoint, types: [String]) -> Bool {
        guard let scope, let key, let drag = DragSessions.interaction,
              let relation = relation(in: drag.dropped) else { return false }
        let dragged = Set(drag.localIDs)
        let before = relation.before && !dragged.contains(key.item) ? key.item : following().first { !dragged.contains($0) }
        return scope.move(drag.localIDs, before, key.collection)
    }

    func relation(in session: DropSession) -> (before: Bool, edge: ReorderEdge)? {
        guard let scope, let key else { return nil }
        let frames = scope.identity.frames
        let origin = frames[key]
        let next = next.flatMap { frames[.init(item: $0, collection: key.collection)] }
        let last = previous.flatMap { frames[.init(item: $0, collection: key.collection)] }
        let delta: CGPoint
        if let origin, let next {
            delta = CGPoint(x: next.midX - origin.midX, y: next.midY - origin.midY)
        } else if let origin, let last {
            delta = CGPoint(x: origin.midX - last.midX, y: origin.midY - last.midY)
        } else {
            delta = CGPoint(x: 0, y: 1)
        }
        if abs(delta.x) > abs(delta.y) {
            let left = session.location.x < session.size.width / 2
            return (left == (delta.x > 0), left ? .left : .right)
        }
        let above = session.location.y < session.size.height / 2
        return (above == (delta.y > 0), above ? .top : .bottom)
    }
}

private struct ReorderRow<Item, CollectionID: Hashable & Sendable, Content: View>: View {
    let item: Item
    let collection: CollectionID
    let previous: Item?
    let next: Item?
    let followers: @MainActor () -> [Item]
    let content: Content

    @Environment(\.reorderScope) private var scope
    @Environment(\.layoutDirection) private var direction
    @State private var marker: ReorderEdge?

    private func alignment(for edge: ReorderEdge) -> Alignment {
        switch edge {
        case .top: .top
        case .bottom: .bottom
        case .left: direction == .leftToRight ? .leading : .trailing
        case .right: direction == .leftToRight ? .trailing : .leading
        }
    }

    var body: some View {
        let scope = scope.flatMap { context in
            context.itemType == ObjectIdentifier(Item.self) && context.collectionIDType == ObjectIdentifier(CollectionID.self)
                ? context : nil
        }
        let key = scope?.identify(item).map { ReorderItemKey(item: $0, collection: AnyHashable(collection)) }
        let handler = ReorderDropHandler(scope: scope, key: key,
                                         previous: previous.flatMap { scope?.identify($0) }, next: next.flatMap { scope?.identify($0) }) {
            followers().compactMap { scope?.identify($0) }
        }
        return reorderableContent(scope: scope, key: key, handler: handler)
    }

    private func reorderableContent(scope: ReorderScope?, key: ReorderItemKey?, handler: ReorderDropHandler) -> some View {
        content
            .overlay(alignment: marker.map(alignment) ?? .top) {
                if let marker, key != nil {
                    Rectangle().fill(Color.accentColor)
                        .frame(width: marker.horizontal ? 2 : nil, height: marker.horizontal ? nil : 2)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
            .modifier(_DragModifier(makePayload: { environment in
                guard let scope, let key else { return nil }
                let ids = selectedDragItemIDs(startingWith: key.item, idType: scope.itemIDType, namespace: nil, in: environment)
                var payload = _DragPayload(providers: [])
                payload.ids = ids
                payload.index = ids.firstIndex(of: key.item) ?? 0
                payload.reorderContainer = scope.identity
                return payload
            }))
            .modifier(_DropModifier(types: [], isTargeted: nil, delegate: handler, enabled: key != nil))
            .transformEnvironment(\._dropObserver) { observer in
                let parent = observer
                observer = { session in
                    switch session.phase {
                    case .entering, .active: marker = handler.relation(in: session)?.edge
                    default: marker = nil
                    }
                    parent?(session)
                }
            }
            .onGeometryChange(for: CGRect.self, of: { $0.frame(in: .global) }) { frame in
                if let scope, let key { scope.identity.frames[key] = frame }
            }
            .onDisappear {
                if let scope, let key { scope.identity.frames[key] = nil }
                marker = nil
            }
    }
}

extension ForEach where Content: View {
    public func reorderable() -> some DynamicViewContent<Data> {
        reorderable(collectionID: ReorderableSingleCollectionIdentifier())
    }

    public func reorderable<CollectionID: Hashable & Sendable>(collectionID: CollectionID) -> some DynamicViewContent<Data> {
        let indexes = Dictionary(data.indices.map { (identify(data[$0]), $0) }, uniquingKeysWith: { first, _ in first })
        let inputs = UncheckedSendable((data: data, identify: identify, indexes: indexes, content: content))
        return ForEach<Data, ID, ReorderRow<Data.Element, CollectionID, Content>>(data: data, content: { item in
            let item = UncheckedSendable(item)
            // The graph evaluates ForEach's content on the main actor.
            return MainActor.assumeIsolated {
                let item = item.value
                let input = inputs.value
                let data = input.data
                let index = input.indexes[input.identify(item)] ?? data.startIndex
                let following = data.index(after: index)
                let previous = index == data.startIndex ? nil : data[data.index(before: index)]
                let next = following == data.endIndex ? nil : data[following]
                return UncheckedSendable(ReorderRow(item: item, collection: collectionID, previous: previous, next: next,
                                                     followers: { Array(data[following...]) }, content: input.content(item)))
            }.value
        }, identify: identify)
    }
}

extension View {
    public func reorderContainer<Item: Identifiable>(for item: Item.Type, isEnabled: Bool = true,
        move: @escaping @MainActor (ReorderDifference<Item.ID, ReorderableSingleCollectionIdentifier>) -> Void
    ) -> some View where Item.ID: Sendable {
        reorderContainer(for: item, itemID: \.id, isEnabled: isEnabled, move: move)
    }

    public func reorderContainer<Item: Identifiable, CollectionID: Hashable & Sendable>(for item: Item.Type,
        in collectionID: CollectionID.Type, isEnabled: Bool = true,
        move: @escaping @MainActor (ReorderDifference<Item.ID, CollectionID>) -> Void
    ) -> some View where Item.ID: Sendable {
        reorderContainer(for: item, itemID: \.id, in: collectionID, isEnabled: isEnabled, move: move)
    }

    public func reorderContainer<Item, ItemID: Hashable & Sendable>(for item: Item.Type,
        itemID: KeyPath<Item, ItemID>, isEnabled: Bool = true,
        move: @escaping @MainActor (ReorderDifference<ItemID, ReorderableSingleCollectionIdentifier>) -> Void
    ) -> some View {
        reorderContainer(for: item, itemID: itemID, in: ReorderableSingleCollectionIdentifier.self, isEnabled: isEnabled, move: move)
    }

    public func reorderContainer<Item, ItemID: Hashable & Sendable, CollectionID: Hashable & Sendable>(for item: Item.Type,
        itemID: KeyPath<Item, ItemID>, in collectionID: CollectionID.Type, isEnabled: Bool = true,
        move: @escaping @MainActor (ReorderDifference<ItemID, CollectionID>) -> Void
    ) -> some View {
        modifier(ReorderContainerModifier(key: itemID, enabled: isEnabled, move: move))
    }
}
