import Foundation
import CoreTransferable
import UniformTypeIdentifiers
#if canImport(CoreGraphics)
import CoreGraphics
#endif

extension DropOperation {
    public struct Set: OptionSet, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let copy = Set(rawValue: 1)
        public static let move = Set(rawValue: 2)
        public static let cancel = Set(rawValue: 4)
        public static let forbidden = Set(rawValue: 8)
        public static let delete = Set(rawValue: 16)
        public static let alias = Set(rawValue: 32)
    }
}

public struct DropSession: Identifiable {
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
    var configuration = DragConfiguration()
    var observe: ((DragSession) -> Void)?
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
    public private(set) var providers: [NSItemProvider]
    public private(set) var operation = DropOperation.cancel
    public var allowsExport: Bool { source != nil && allowed.contains(.copy) }

    public init?(source node: RenderNode, location: CGPoint) {
        guard node.accessibility?.isDisabled != true else { return nil }
        let payload: _DragPayload
        if let make = node.actions.dragItems {
            guard let value = make() else { return nil }
            payload = value
        } else {
            guard let provider = node.actions.dragItem?() as? NSItemProvider else { return nil }
            payload = _DragPayload(providers: [provider])
        }
        var operations: DropOperation.Set = []
        if payload.configuration.allowCopy { operations.insert(.copy) }
        if payload.configuration.allowMove { operations.insert(.move) }
        guard !operations.isEmpty, !payload.providers.isEmpty else { return nil }
        source = payload
        providers = payload.providers
        allowed = operations
        dragLocation = location
        notifySource(.initial)
        payload.preview?(true)
        notifySource(.active)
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

    private func notifySource(_ phase: DragSession.Phase) {
        guard let source else { return }
        source.observe?(DragSession(phase: phase, id: dragID, location: dragLocation,
                                    draggedItemIndex: source.index, ids: source.ids))
    }

    private func snapshot(_ phase: DropSession.Phase) -> DropSession {
        DropSession(id: sessionID, phase: phase, localSession: source.map { .init(ids: $0.ids) },
                    suggestedOperations: allowed, itemsCount: providers.count, location: point, size: size)
    }

    private func call<R>(_ action: () -> R) -> R {
        let old = (DragSessions.items, DragSessions.location, DragSessions.interaction)
        DragSessions.items = providers
        DragSessions.location = point
        DragSessions.interaction = self
        defer { (DragSessions.items, DragSessions.location, DragSessions.interaction) = old }
        return action()
    }

    var localValues: [Any] { source?.values ?? [] }
    var dropped: DropSession { snapshot(.ended(operation)) }
    func waitForImport() { delayed = true }

    private func leave() {
        if let destination { call { destination.actions.dropTargeted?(false) } }
        observer?(snapshot(.exiting))
        destination = nil
        observer = nil
        operation = .cancel
    }

    /// An inner destination that is disabled or takes a different type must
    /// leave the outer destination reachable, without a spurious hover exit.
    public func matches(_ node: RenderNode?) -> Bool {
        guard !finished, let node, node.accessibility?.isDisabled != true, node.actions.drop != nil else { return false }
        let types = node.actions.activeDropTypes?() ?? node.actions.dropTypes
        return providers.contains { item in
            types.contains { item.hasItemConformingToTypeIdentifier($0) }
        }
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
        if destination == nil {
            destination = node
            observer = actions.dropObserver
            observer?(snapshot(.entering))
            call { actions.dropTargeted?(true) }
        }
        observer?(snapshot(.active))
        let proposal = call { actions.dropProposal?(location) }
        switch proposal {
        case .cancel: operation = .cancel
        case .forbidden: operation = .forbidden
        case .copy: operation = allowed.contains(.copy) ? .copy : .forbidden
        case .move: operation = allowed.contains(.move) ? .move : .forbidden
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
        let accepted = call { perform(providers, point) }
        finish(accepted: accepted)
        return accepted
    }

    public func finishExternalCopy(accepted: Bool) {
        guard !finished else { return }
        leave()
        operation = .copy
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
        observer?(snapshot(.ended(operation)))
        notifySource(.ended(operation))
        if accepted && !delayed { imported() }
    }

    func imported() {
        observer?(snapshot(.dataTransferCompleted))
        notifySource(.dataTransferCompleted)
        observer = nil
    }
}

struct DragContext {
    var selection: [Namespace.ID?: @MainActor () -> [AnyHashable]] = [:]
    var containers: [Namespace.ID?: @MainActor ([AnyHashable], AnyHashable) -> _DragPayload] = [:]
    var observe: ((DragSession) -> Void)?
    var drop: ((DropSession) -> Void)?
    var configuration = DragConfiguration()
}

private struct DragContextKey: EnvironmentKey {
    static var defaultValue: DragContext { DragContext() }
}

extension EnvironmentValues {
    var dragContext: DragContext {
        get { self[DragContextKey.self] }
        set { self[DragContextKey.self] = newValue }
    }
}

struct _DragSource: ViewModifier {
    @Environment(\.dragContext) private var context
    @State private var lifted = false
    var preview: AnyView? = nil
    let items: @MainActor (DragContext) -> _DragPayload?

    func body(content: Content) -> some View {
        let make: @MainActor () -> _DragPayload? = {
            guard var payload = items(context) else { return nil }
            payload.configuration = context.configuration
            payload.observe = context.observe
            if preview != nil { payload.preview = { lifted = $0 } }
            return payload
        }
        let source = content.modifier(_DragModifier(makeItem: { make()?.providers.first }, makeItems: make))
        if let preview {
            source.overlay {
                if lifted {
                    preview.fixedSize().accessibilityHidden(true).allowsHitTesting(false).modifier(_DragPreview())
                }
            }
        } else { source }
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

struct _DropDestination: ViewModifier {
    @Environment(\.dragContext) private var context
    let types: [String]
    let isTargeted: Binding<Bool>?
    let delegate: any _DropHandler

    func body(content: Content) -> some View {
        content.modifier(_DropModifier(types: types, isTargeted: isTargeted, delegate: delegate, observer: context.drop))
    }
}
