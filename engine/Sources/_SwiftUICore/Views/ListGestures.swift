import Foundation
import Observation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// The backend arbitrates touches. The row owns the interaction and receives total
/// translation in points, including any scroll displacement for a held drag.
public struct ListGestureAction {
    public static let autoScrollBand: CGFloat = 44
    public static let autoScrollSpeed: CGFloat = 360

    public internal(set) var flags: UInt8 = 0
    let perform: @MainActor (Int, CGSize) -> Void

    @MainActor public func handle(_ phase: Int, translation: CGSize) {
        perform(phase, translation)
    }
}

struct _ListMove {
    let token: Int
    let index: Int
    let perform: @MainActor (IndexSet, Int) -> Void
}

enum _MoveCountTraitKey: _ViewTraitKey {
    static var defaultValue: Int { 0 }
}

struct _ListMoveTarget {
    let token: Int
    let index: Int
    let count: Int
    var listID: ViewListID?
}

struct _ListSwipeButton {
    let label: AnyView
    let name: String
    let color: Color
    let enabled: Bool
    let perform: @MainActor () -> Void
}

struct _ListSwipeEdge {
    var buttons: [_ListSwipeButton] = []
    var allowsFullSwipe = false
}

/// A list shares one interaction, including across sections. Frames are in the
/// content's coordinates. Only materialized rows participate in hit testing.
@Observable
@MainActor
final class _ListGestureState {
    struct Row: Equatable {
        let frame: CGRect
        let token: Int?
        let index: Int?
    }

    enum Interaction {
        case swiping(ObjectIdentifier, start: CGFloat, offset: CGFloat)
        case open(ObjectIdentifier, offset: CGFloat)
        case moving(ObjectIdentifier, start: Row, distance: CGFloat)

        var owner: ObjectIdentifier {
            switch self {
            case .swiping(let owner, _, _), .open(let owner, _), .moving(let owner, _, _): owner
            }
        }
    }

    private(set) var active: Interaction?

    // The move index is local to a ForEach. The lazy list needs the full
    // identity, including the section, until the gesture ends.
    var movingID: ViewListID? {
        guard case .moving(let owner, _, _) = active else { return nil }
        return rows[owner]?.listID
    }

    // Layout coordinates may be local to different lazy row containers.
    // Compare presented frames in one space, ignoring the scroll displacement
    // already included in the pointer translation.
    private struct Target {
        weak var node: RenderNode?
        let token: Int?
        let index: Int?
        let listID: ViewListID?

        @MainActor var snapshot: Row? {
            guard let node else { return nil }
            return Row(frame: node.absoluteFrame, token: token, index: index)
        }
    }
    @ObservationIgnored private var rows: [ObjectIdentifier: Target] = [:]

    func register(_ owner: ObjectIdentifier, node: RenderNode, row: Row, listID: ViewListID?) {
        rows[owner] = Target(node: node, token: row.token, index: row.index, listID: listID)
        if case .moving(let id, let start, _) = active, id == owner,
           start.token != row.token || start.index != row.index {
            active = nil
        }
    }

    func remove(_ owner: ObjectIdentifier) {
        rows[owner] = nil
        close(owner)
    }

    func close(_ owner: ObjectIdentifier) {
        if active?.owner == owner { active = nil }
    }

    func offset(_ owner: ObjectIdentifier) -> CGSize {
        guard active?.owner == owner else { return .zero }
        switch active {
        case .swiping(_, _, let x), .open(_, let x): return CGSize(width: x, height: 0)
        case .moving(_, _, let y): return CGSize(width: 0, height: y)
        case nil: return .zero
        }
    }

    func isMoving(_ owner: ObjectIdentifier) -> Bool {
        if case .moving(let id, _, _) = active { return id == owner }
        return false
    }

    func isOpen(_ owner: ObjectIdentifier) -> Bool {
        if case .open(let id, _) = active { return id == owner }
        return false
    }

    func revealedOffset(_ owner: ObjectIdentifier) -> CGFloat? {
        switch active {
        case .open(let id, let offset) where id == owner: return offset
        case .swiping(let id, let start, let offset) where id == owner && start * offset > 0: return start
        default: return nil
        }
    }

    func closeSwipe() {
        switch active {
        case .open, .swiping: active = nil
        case .moving, nil: break
        }
    }

    func handle(_ phase: Int, _ translation: CGSize, row: _ListRowGesture) {
        let owner = row.owner
        guard row.enabled, let source = rows[owner]?.snapshot else { return }
        let x = translation.width
        switch phase {
        case 0: // Begin a swipe, continuing from the revealed position if any.
            guard row.canSwipe else { return }
            let start = isOpen(owner) ? offset(owner).width : 0
            active = .swiping(owner, start: start, offset: start)
        case 1, 2:
            guard case .swiping(let id, let start, _) = active, id == owner else { return }
            let distance = start + x
            let edge = distance > 0 ? row.left : row.right
            let width = min(source.frame.width, row.buttonWidth * CGFloat(edge.buttons.count))
            guard width > 0 else {
                // Clamp at closed without losing the drag if it reverses.
                active = phase == 1 ? .swiping(owner, start: start, offset: 0) : nil
                return
            }
            let direction: CGFloat = distance > 0 ? 1 : -1
            let full = edge.allowsFullSwipe && edge.buttons.first?.enabled == true
            if phase == 1 {
                let limit = full ? source.frame.width : width
                active = .swiping(owner, start: start, offset: direction * min(abs(distance), limit))
            } else if full && abs(distance) >= source.frame.width * 0.83 {
                active = nil
                edge.buttons.first?.perform()
            } else if abs(distance) >= min(width / 2, row.buttonWidth / 2) {
                active = .open(owner, offset: direction * width)
            } else {
                active = nil
            }
        case 3:
            guard row.move != nil else { return }
            active = .moving(owner, start: source, distance: 0)
        case 4, 5:
            guard case .moving(let id, let start, _) = active, id == owner,
                  let move = row.move, start.index == move.index, start.token == move.token else { return }
            if phase == 4 {
                active = .moving(owner, start: start, distance: translation.height)
                return
            }
            active = nil
            let center = start.frame.midY + translation.height
            var destination = move.index
            for entry in rows.values where entry.token == move.token {
                guard let target = entry.snapshot, let index = target.index else { continue }
                if index > move.index, center >= target.frame.midY {
                    destination = max(destination, index + 1)
                } else if index < move.index, center <= target.frame.midY {
                    destination = min(destination, index)
                }
            }
            if destination != move.index { move.perform(IndexSet(integer: move.index), destination) }
        case 6, 8: close(owner)
        default: break
        }
    }
}

@MainActor
struct _ListRowGesture {
    let owner: ObjectIdentifier
    let state: _ListGestureState
    let enabled: Bool
    let move: _ListMove?
    let target: _ListMoveTarget?
    let left: _ListSwipeEdge
    let right: _ListSwipeEdge
    let buttonWidth: CGFloat
    let isOpen: Bool
    let isMoving: Bool

    var canSwipe: Bool { !left.buttons.isEmpty || !right.buttons.isEmpty }
    var flags: UInt8 {
        guard enabled else { return 0 }
        var flags: UInt8 = 0
        if !left.buttons.isEmpty { flags |= 1 }
        if move != nil { flags |= 2 }
        if isOpen { flags |= 8 }
        if isMoving { flags |= 128 }
        if !right.buttons.isEmpty { flags |= 32 }
        return flags
    }

    func activate(_ button: _ListSwipeButton) {
        guard enabled, button.enabled else { return }
        state.close(owner)
        button.perform()
    }
}

/// The platform container stays in place while the row slides. The gesture
/// sink updates its capabilities independently of the row's layout.
struct _ListGestureModifier: ViewModifier {
    let row: _ListRowGesture
    var isHandle = false
    typealias Body = Never

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let inputs = inputs.with(path: "listGesture")
        let renderer = inputs.host.renderer
        let source = modifier.attribute
        var actions = RenderActions()
        actions.listGesture = ListGestureAction(perform: { [weak source] phase, translation in
            guard let source, !source.isDestroyed else { return }
            let row = source.value.row
            row.state.handle(phase, translation, row: row)
        })
        var child = inputs
        child.render = inputs.makePlatformNode(content: inputs.constant(.effect(.group)), actions: actions)
        let node = child.render.parent
        let flags = Attribute<UInt8>(inputs.subgraph, isEqual: { $0 == $1 }) {
            let value = source.value
            return value.isHandle ? 18 : value.row.flags
        }
        flags.onChange = { flags in
            node.actions.listGesture?.flags = flags
            node.needsContent = true
            renderer.update(node, frame: node.targetFrame, content: node.targetContent)
        }
        flags.isEager = true
        if !AnyAttribute.withoutDependencies({ source.value.isHandle }) {
            let geometry = inputs.geometry
            let frame = Attribute<_ListGestureState.Row>(inputs.subgraph, isEqual: { $0 == $1 }) {
                let row = source.value.row
                return .init(frame: geometry.value.frame, token: row.target?.token, index: row.target?.index)
            }
            frame.onChange = { value in
                let row = source.value.row
                row.state.register(row.owner, node: node, row: value, listID: row.target?.listID)
            }
            frame.isEager = true
            let row = AnyAttribute.withoutDependencies { source.value.row }
            inputs.subgraph.onDestroy { row.state.remove(row.owner) }
        }
        return body(child)
    }
}

/// Gives the shifted body one frame, after the revealed buttons in paint order.
private struct _ListRowBody: PlatformEffectModifier {
    static var hasActions: Bool { false }
    static var pathComponent: String { "rowBody" }
    func effect(size: CGSize) -> DisplayEffect { .group }
}

/// Keep the desktop menu and native drag/drop. On a phone the row's own context
/// menu remains available independently of the swipe actions.
struct _ListRowInteractions: ViewModifier {
    let swipeActions: [AnyView]
    let delete: (@MainActor () -> Void)?
    let reorder: (token: Int, index: Int, move: @MainActor (IndexSet, Int) -> Void)?
    let target: _ListMoveTarget?
    let rowDisabled: Bool
    var corners: UnevenRoundedRectangle? = nil
    @Environment(\.listContext) private var context
    @Environment(\.swipeActionsScope) private var standalone
    @Environment(\.interfaceFamily) private var family
    @Environment(\.layoutDirection) private var direction
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.editMode) private var editMode
    @State private var owner = _FocusedValueOwner()
    private var enabled: Bool { isEnabled && !rowDisabled }

    func body(content: Content) -> some View {
        if family == .phone, let state = context?.gestures ?? standalone, !swipeActions.isEmpty || delete != nil || target != nil {
            let editing = editMode?.wrappedValue.isEditing == true
            let row = makeRow(state: state, editing: editing)
            let shift = state.offset(row.owner)
            let shown = presentedEdge(state.revealedOffset(row.owner))
            content
                .modifier(_EditControls(row: row, delete: editing && enabled ? delete : nil, editing: editing))
                // Back transparent rows with the phone surface. An explicit
                // row background still paints over it as part of the content.
                .background { if row.isMoving { Color.controlBackground } }
                .modifier(_ListRowBody())
                .offset(x: shift.width)
                .background(alignment: shift.width > 0 ? .leading : .trailing) {
                    if shift.width != 0 {
                        _SwipeButtons(row: row, distance: shift.width)
                    }
                }
                .modifier(_ListGestureModifier(row: row))
                ._accessibility { properties in
                    properties.isDisabled = !row.enabled
                    for button in row.left.buttons + row.right.buttons where button.enabled {
                        properties.actions.append(.init(kind: .named(button.name)) { row.activate(button) })
                    }
                    if let move = row.move {
                        if move.index > 0 {
                            properties.actions.append(.init(kind: .named("Move up")) {
                                move.perform(IndexSet(integer: move.index), move.index - 1)
                            })
                        }
                        if let target, move.index + 1 < target.count {
                            properties.actions.append(.init(kind: .named("Move down")) {
                                move.perform(IndexSet(integer: move.index), move.index + 2)
                            })
                        }
                    }
                }
                // Move the clip with the entire row. The renderer paints the
                // lifted gesture branch last and casts its shadow outside this clip.
                .clipShape(corners ?? UnevenRoundedRectangle())
                .offset(y: shift.height)
                .onChange(of: row.flags & ~(8 | 128)) { state.close(row.owner) }
                .onChange(of: shown) { old, new in notifyPresentation(from: old, to: new) }
                .onDisappear { notifyPresentation(from: shown, to: nil) }
        } else if let corners {
            content.clipShape(corners)
        } else {
            content
                .modifier(_RowContextMenu(swipeActions: swipeActions, delete: delete))
                ._unsupported(swipeActions.contains { ($0.storage.anyView as? _RowSwipeActions)?.onPresentationChanged != nil },
                              "swipeActions onPresentationChanged requires a phone swipe surface")
                .modifier(_OptionalReorder(reorder: context?.isForm == true ? nil : reorder))
        }
    }

    private func presentedEdge(_ offset: CGFloat?) -> HorizontalEdge? {
        guard let offset else { return nil }
        return (offset > 0) == (direction == .leftToRight) ? .leading : .trailing
    }

    private func notifyPresentation(from old: HorizontalEdge?, to new: HorizontalEdge?) {
        guard old != new else { return }
        for view in swipeActions {
            guard let action = view.storage.anyView as? _RowSwipeActions else { continue }
            if action.edge == old { action.onPresentationChanged?(false) }
            if action.edge == new { action.onPresentationChanged?(true) }
        }
    }

    private func makeRow(state: _ListGestureState, editing: Bool) -> _ListRowGesture {
        var leading = _ListSwipeEdge()
        var trailing = _ListSwipeEdge()
        if enabled && !editing {
            for view in swipeActions {
                guard let group = view.storage.anyView as? _RowSwipeActions else { continue }
                let buttons = _ListSwipeButton.collect(group.content)
                if group.edge == .leading {
                    if leading.buttons.isEmpty { leading.allowsFullSwipe = group.allowsFullSwipe }
                    leading.buttons += buttons
                } else {
                    if trailing.buttons.isEmpty { trailing.allowsFullSwipe = group.allowsFullSwipe }
                    trailing.buttons += buttons
                }
            }
            if trailing.buttons.isEmpty, let delete {
                trailing.allowsFullSwipe = true
                trailing.buttons = [.init(label: AnyView(Text("Delete")), name: "Delete", color: .red, enabled: true, perform: delete)]
            }
        }
        let move = enabled ? reorder.map { _ListMove(token: $0.token, index: $0.index, perform: $0.move) } : nil
        let rtl = direction == .rightToLeft
        return _ListRowGesture(owner: ObjectIdentifier(owner), state: state, enabled: enabled, move: move, target: target,
                               left: rtl ? trailing : leading, right: rtl ? leading : trailing,
                               buttonWidth: typeSize.isAccessibilitySize ? 128 : 107.333,
                               isOpen: state.isOpen(ObjectIdentifier(owner)),
                               isMoving: state.isMoving(ObjectIdentifier(owner)))
    }
}

/// Keep the original button label and per-button tint, including through
/// .disabled and .tint. A full swipe and a revealed tap use the same action.
@MainActor
private protocol _SwipeButtonContent {
    func swipeButtons(in environment: EnvironmentValues) -> [_ListSwipeButton]
}

extension Button: _SwipeButtonContent {
    fileprivate func swipeButtons(in environment: EnvironmentValues) -> [_ListSwipeButton] {
        let (title, image) = MenuItems.title(of: label)
        return [_ListSwipeButton(label: AnyView(label), name: title.isEmpty ? image ?? "Action" : title,
                                 color: role == .destructive ? .red : environment.tint ?? .gray,
                                 enabled: environment.isEnabled, perform: action)]
    }
}

extension ModifiedContent: _SwipeButtonContent where Content: View, Modifier: ViewModifier {
    fileprivate func swipeButtons(in environment: EnvironmentValues) -> [_ListSwipeButton] {
        var environment = environment
        if let writer = modifier as? _EnvironmentApplying { writer._apply(to: &environment) }
        return _ListSwipeButton.collect(content, in: environment)
    }
}

extension _ListSwipeButton {
    @MainActor
    static func collect(_ view: any View, in environment: EnvironmentValues = EnvironmentValues()) -> [_ListSwipeButton] {
        if let button = view as? _SwipeButtonContent { return button.swipeButtons(in: environment) }
        if let any = view as? AnyView { return collect(any.storage.anyView, in: environment) }
        if let tuple = view as? _ChildrenReadable {
            return tuple._children.flatMap { collect($0, in: environment) }
        }
        if view is EmptyView { return [] }
        if !_isPrimitive(view) { return collect(view._anyBody, in: environment) }
        return MenuItems.items(view, environment: environment).compactMap { item in
            guard case let .button(name, image, _, enabled, destructive, action) = item else {
                UnsupportedNotes.shared.add("swipeActions: expected a Button")
                return nil
            }
            let label = image.map { AnyView(Label(name, systemImage: $0)) } ?? AnyView(Text(name))
            return _ListSwipeButton(label: label, name: name, color: destructive ? .red : environment.tint ?? .gray,
                                    enabled: enabled, perform: action)
        }
    }
}

private struct _SwipeButtons: View {
    let row: _ListRowGesture
    let distance: CGFloat

    var body: some View {
        let edge = distance > 0 ? row.left : row.right
        let buttons = distance > 0 ? edge.buttons : Array(edge.buttons.reversed())
        let revealed = abs(distance) / CGFloat(max(1, buttons.count))
        let width = row.isOpen ? revealed : max(row.buttonWidth, revealed)
        HStack(spacing: 0) {
            ForEach(Array(buttons.enumerated()), id: \.offset) { item in
                let button = item.element
                Button { row.activate(button) } label: {
                    button.label
                        .font(.caption)
                        .foregroundStyle(Color.white)
                        .frame(width: max(0, width - 20))
                        .frame(maxHeight: .infinity)
                        .background(Capsule().fill(button.color))
                        .padding(.vertical, 4)
                        .padding(.horizontal, 10)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(button.name)
                .disabled(!button.enabled)
            }
        }
        .accessibilityHidden(!row.isOpen)
    }
}

private struct _EditControls: ViewModifier {
    let row: _ListRowGesture
    let delete: (@MainActor () -> Void)?
    let editing: Bool
    @Environment(\.layoutDirection) private var direction

    func body(content: Content) -> some View {
        if editing {
            let rtl = direction == .rightToLeft
            content
                .padding(rtl ? .trailing : .leading, delete == nil ? 0 : 64)
                .padding(rtl ? .leading : .trailing, row.move == nil ? 0 : 64)
                .overlay(alignment: rtl ? .trailing : .leading) {
                    if let delete {
                        Button { delete() } label: {
                            Circle().fill(Color.red)
                                .frame(width: 26, height: 26)
                                .overlay { Rectangle().fill(Color.white).frame(width: 12, height: 2) }
                                .frame(width: 64, height: 44)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Delete")
                    }
                }
                .overlay(alignment: rtl ? .leading : .trailing) {
                    if row.move != nil {
                        VStack(spacing: 3.5) {
                            ForEach(0..<3, id: \.self) { _ in
                                Rectangle().fill(Color.secondary).frame(width: 21, height: 1)
                            }
                        }
                        .frame(width: 64, height: 44)
                        .modifier(_ListGestureModifier(row: row, isHandle: true))
                        .accessibilityLabel("Reorder")
                        .accessibilityAddTraits(.isButton)
                    }
                }
        } else {
            content
        }
    }
}
