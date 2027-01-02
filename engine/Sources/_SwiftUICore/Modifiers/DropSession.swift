import Foundation
import CoreTransferable
import UniformTypeIdentifiers
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public struct DropSession: Identifiable, CustomDebugStringConvertible {
    public var debugDescription: String { "DropSession(\(phase), \(itemsCount) items at \(location))" }

    public enum Phase: Hashable, Sendable {
        case entering, active, exiting
        case ended(DropOperation)
        case dataTransferCompleted
    }

    public struct ID: Hashable, Sendable {
        let value = UUID()
    }

    public struct LocalSession {
        let ids: [AnyHashable]
        public func draggedItemIDs<ItemID: Hashable>(for type: ItemID.Type) -> [ItemID] {
            ids.compactMap { $0.base as? ItemID }
        }
    }

    public let id: ID
    public let phase: Phase
    public let localSession: LocalSession?
    public let suggestedOperations: DropOperation.Set
    public let itemsCount: Int
    public let location: CGPoint
    public let size: CGSize
}

struct _DragPayload {
    let providers: [NSItemProvider]
    var values: [Any] = []
    var ids: [AnyHashable] = []
    var index = 0
    var operations: DropOperation.Set = .copy
    var allowsExport = true
    var reorderContainer: ReorderContainerIdentity?
    var itemCount: Int { reorderContainer == nil ? providers.count : ids.count }
    var observe: (@MainActor (DragSession) -> Void)?
    var preview: (@MainActor (Bool) -> Void)?

    init(providers: [NSItemProvider]) { self.providers = providers }

    @MainActor init<T: Transferable>(items: [T]) {
        values = items
        providers = items.map { item in
            let provider = NSItemProvider()
            let box = UncheckedSendable(item)
            provider.register(box.value)
            return provider
        }
    }
}

/// One gesture, owned by the host session. Only the synchronous delegate call
/// can see its providers. A replacement target never inherits the old proposal.
@_spi(FlutterBackend) @MainActor
public final class DragInteraction {
    private let source: _DragPayload?
    private let sessionID = DropSession.ID()
    private let dragID = DragSession.ID()
    private var dragLocation: CGPoint
    private let allowed: DropOperation.Set
    private weak var destination: RenderNode?
    private var observer: (@MainActor (DropSession) -> Void)?
    private var point = CGPoint.zero
    private var size = CGSize.zero
    private var finished = false
    private var delayed = false
    private var limit: Int?
    private var proposedCount: Int?
    public private(set) var providers: [NSItemProvider]
    public private(set) var operation = DropOperation.cancel
    var isLocal: Bool { source != nil }
    public var allowsExport: Bool { source?.allowsExport == true && allowed.contains(.copy) }

    public init?(source node: RenderNode, location: CGPoint) {
        guard Self.enabled(node) else { return nil }
        let payload: _DragPayload
        if let make = node.actions.dragItems {
            guard let value = make() else { return nil }
            payload = value
        } else {
            guard let provider = node.actions.dragItem?() as? NSItemProvider else { return nil }
            payload = _DragPayload(providers: [provider])
        }
        guard !payload.operations.isEmpty, payload.itemCount > 0 else { return nil }
        source = payload
        providers = payload.providers
        allowed = payload.operations
        dragLocation = location
        notifySource(.initial)
        payload.preview?(true)
    }

    /// An external operation can copy bytes, but cannot authorize deletion of
    /// the sender's originals. Android supplies the actual files at drop time.
    public init(external providers: [NSItemProvider]) {
        source = nil
        self.providers = providers
        allowed = [.copy]
        dragLocation = .zero
    }

    public func replaceExternalItems(_ items: [NSItemProvider]) {
        guard source == nil, !finished else { return }
        providers = items
    }

    public func movedSource(to location: CGPoint) {
        guard !finished, source != nil else { return }
        dragLocation = location
        notifySource(.active)
    }

    private func notifySource(_ phase: DragSession.Phase, accepted: Bool = false) {
        guard let source else { return }
        source.observe?(DragSession(phase: phase, id: dragID, location: dragLocation,
                                    draggedItemIndex: source.index, ids: accepted ? localIDs : source.ids))
    }

    private func snapshot(_ phase: DropSession.Phase) -> DropSession {
        DropSession(id: sessionID, phase: phase, localSession: source.map { .init(ids: $0.ids) },
                    suggestedOperations: allowed, itemsCount: source?.itemCount ?? providers.count, location: point, size: size)
    }

    private func call<R>(_ action: () -> R) -> R {
        let old = (DragSessions.items, DragSessions.location, DragSessions.interaction)
        DragSessions.items = providers
        DragSessions.location = point
        DragSessions.interaction = self
        defer { (DragSessions.items, DragSessions.location, DragSessions.interaction) = old }
        return action()
    }

    var reorderContainer: ReorderContainerIdentity? { source?.reorderContainer }
    var localIDs: [AnyHashable] { Array((source?.ids ?? []).prefix(limit ?? .max)) }
    var localValues: [Any] { Array((source?.values ?? []).prefix(limit ?? .max)) }
    func hasMatchingItem(_ types: [String]) -> Bool {
        providers.contains { item in types.contains { item.hasItemConformingToTypeIdentifier($0) } }
    }
    var dropped: DropSession { snapshot(.ended(operation)) }
    func waitForImport() { delayed = true }

    private func leave() {
        if let destination { call { destination.actions.dropTargeted?(false) } }
        observer?(snapshot(.exiting))
        destination = nil
        observer = nil
        operation = .cancel
        limit = nil
    }

    private static func enabled(_ node: RenderNode) -> Bool {
        var current: RenderNode? = node
        while let ancestor = current {
            if ancestor.isParkedByLayout || ancestor.accessibility?.isDisabled == true { return false }
            current = ancestor.parent
        }
        return true
    }

    public func springLoad(_ node: RenderNode?) {
        guard !finished, let node, Self.enabled(node), node.actions.canSpringLoad?() == true else { return }
        node.actions.primary?()
    }

    /// An inner destination that is disabled or takes a different type must
    /// leave the outer destination reachable, without a spurious hover exit.
    public func matches(_ node: RenderNode?) -> Bool {
        guard !finished, let node, Self.enabled(node), node.actions.drop != nil else { return false }
        return node.actions.acceptsDrop?(self) ?? hasMatchingItem(node.actions.dropTypes)
    }

    /// Return true only for a live target, matching type and allowed proposal.
    public func hover(_ node: RenderNode?, at location: CGPoint) -> Bool {
        guard !finished else { return false }
        if node !== destination || destination == nil && observer != nil { leave() }
        guard let node, location.x.isFinite, location.y.isFinite, matches(node) else {
            leave()
            return false
        }
        point = location
        size = node.frame.size
        let actions = node.actions
        guard call({ actions.dropValidation?(location) ?? true }) else {
            leave()
            return false
        }
        let config = actions.dropConfiguration?(snapshot(destination == nil ? .entering : .active))
        if destination == nil {
            destination = node
            observer = actions.dropObserver
            observer?(snapshot(.entering))
            call { actions.dropTargeted?(true) }
        }
        observer?(snapshot(.active))
        let proposal = call { actions.dropProposal?(location) }
        guard config?.acceptedItemCount.map({ $0 > 0 }) ?? true else { operation = .cancel; return false }
        // Apply the accepted count at release only. A subsequent hover always
        // negotiates with the original selection, including at a new target.
        proposedCount = config?.acceptedItemCount
        switch config?.operation ?? proposal {
        case .cancel: operation = .cancel
        case .forbidden: operation = .forbidden
        case .copy: operation = allowed.contains(.copy) ? .copy : .cancel
        case .move: operation = allowed.contains(.move) ? .move : .cancel
        case .alias, .delete:
            UnsupportedNotes.shared.add("dropConfiguration: alias and delete")
            operation = .forbidden
        case nil: operation = allowed.contains(.copy) ? .copy : .move
        }
        return operation == .copy || operation == .move
    }

    @discardableResult public func drop(_ node: RenderNode?, at location: CGPoint) -> Bool {
        guard !finished else { return false }
        guard hover(node, at: location), let node, let perform = node.actions.drop else {
            finish(accepted: false)
            return false
        }
        limit = proposedCount
        notifySource(.ending(operation), accepted: true)
        let accepted = call { perform(Array(providers.prefix(limit ?? .max)), point) }
        finish(accepted: accepted)
        return accepted
    }

    public func finishExternalCopy(accepted: Bool) {
        guard !finished else { return }
        leave()
        operation = .copy
        if accepted && allowsExport { notifySource(.ending(.copy), accepted: true) }
        finish(accepted: accepted && allowsExport)
    }

    public func cancel() {
        guard !finished else { return }
        finish(accepted: false)
    }

    private func finish(accepted: Bool) {
        finished = true
        if !accepted && operation != .forbidden { operation = .cancel }
        if let destination { call { destination.actions.dropTargeted?(false) } }
        destination = nil
        source?.preview?(false)
        if !delayed { imported(accepted: accepted) }
    }

    func imported(accepted: Bool) {
        if !accepted && operation != .forbidden { operation = .cancel }
        observer?(snapshot(.ended(operation)))
        notifySource(.ended(operation), accepted: accepted)
        if accepted {
            observer?(snapshot(.dataTransferCompleted))
            notifySource(.dataTransferCompleted, accepted: true)
        }
        observer = nil
    }
}

struct _DragSource: ViewModifier {
    @State private var lifted = false
    let preview: AnyView
    let items: @MainActor (EnvironmentValues) -> _DragPayload?

    func body(content: Content) -> some View {
        content.modifier(_DragModifier(makePayload: { environment in
            guard var payload = items(environment) else { return nil }
            payload.preview = { lifted = $0 }
            return payload
        }))
        .overlay {
            if lifted {
                preview.fixedSize().accessibilityHidden(true).allowsHitTesting(false).modifier(_DragPreview())
            }
        }
    }
}

private struct _DragPreview: PlatformEffectModifier {
    static var hasActions: Bool { true }
    static var pathComponent: String { "dragPreview" }
    func effect(size: CGSize) -> DisplayEffect { .opacity(1) }
    func actions(modifier: Attribute<Self>) -> RenderActions {
        var actions = RenderActions()
        actions.isDragPreview = true
        return actions
    }
}
