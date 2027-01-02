import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Scroll targets & ScrollViewReader

struct ScrollRequest: Equatable {
    var id: Int
    var offset: CGPoint?
    var animated = false
    var correctsLayout = false
}

/// Views a scroll view can scroll to (`.id` views, list elements, lazy stack rows).
@MainActor
final class ScrollTargets {
    let axes: Axis.Set
    var userMoved = false
    var visibleRect: (() -> CGRect)?
    var scrollToOffset: ((CGPoint) -> Void)?
    var correctLayoutOffset: ((Axis, CGFloat) -> Void)?
    typealias Target = (id: AnyHashable?, frame: CGRect)
    private var layouts: [ObjectIdentifier: () -> [Target]] = [:]

    func addLayout(_ owner: AnyObject, _ frames: @escaping () -> [Target]) {
        layouts[ObjectIdentifier(owner)] = frames
    }

    func removeLayout(_ owner: AnyObject) {
        layouts[ObjectIdentifier(owner)] = nil
    }

    /// Layout children may have no explicit identity. Reader lookups also cover
    /// explicit ids outside a marked layout, including those in nested stacks.
    var layoutFrames: [Target] {
        if !layouts.isEmpty { return layouts.values.flatMap { $0() } }
        return allIDs.compactMap { id in frame(for: id).map { (id, $0) } }
    }

    func visibleID(anchor: UnitPoint?, accepts: (AnyHashable) -> Bool) -> AnyHashable? {
        guard let visible = visibleRect?() else { return nil }
        let vertical = axes.contains(.vertical)
        let fraction = vertical ? anchor?.y ?? 0 : anchor?.x ?? 0
        func coordinate(_ rect: CGRect) -> CGFloat {
            vertical ? rect.minY + rect.height * fraction : rect.minX + rect.width * fraction
        }
        let reference = coordinate(visible)
        var closest: AnyHashable?
        var distance = CGFloat.infinity
        for (id, frame) in layoutFrames {
            guard let id, accepts(id), frame.intersects(visible) else { continue }
            let candidate = anchor == nil ? coordinate(frame) : abs(coordinate(frame) - reference)
            if candidate < distance {
                distance = candidate
                closest = id
            }
        }
        return closest
    }
    /// Scrolls so that a content-space rect is visible (anchor: where it ends up in the viewport).
    var scroll: ((CGRect, UnitPoint?, Bool) -> Void)?
    private var destination: (id: AnyHashable, anchor: UnitPoint?)?
    var hasDestination: Bool { destination != nil }

    func jump(to id: AnyHashable, anchor: UnitPoint?) -> Bool {
        guard let frame = frame(for: id) else { return false }
        destination = (id, anchor)
        scroll?(frame, anchor, false)
        return true
    }

    func refineDestination() {
        guard let destination, let frame = frame(for: destination.id) else { return }
        scroll?(frame, destination.anchor, true)
    }

    func relinquishDestination() { destination = nil }
    func position(_ id: AnyHashable, anchor: UnitPoint?) {
        relinquishDestination()
        guard let frame = frame(for: id), let visible = visibleRect?() else { return }
        if let anchor {
            scroll?(frame, anchor, false)
            return
        }
        // With no anchor, move just enough to reveal the target.
        var origin = visible.origin
        if axes.contains(.horizontal) {
            if frame.minX < visible.minX { origin.x = frame.minX }
            else if frame.maxX > visible.maxX { origin.x += frame.maxX - visible.maxX }
        }
        if axes.contains(.vertical) {
            if frame.minY < visible.minY { origin.y = frame.minY }
            else if frame.maxY > visible.maxY { origin.y += frame.maxY - visible.maxY }
        }
        if origin != visible.origin { scroll?(CGRect(origin: origin, size: visible.size), .topLeading, false) }
    }
    private var frames: [AnyHashable: () -> CGRect?] = [:]
    private var resolvers: [ObjectIdentifier: (AnyHashable) -> CGRect?] = [:]

    init(axes: Axis.Set) { self.axes = axes }

    func register(_ id: AnyHashable, frame: @escaping () -> CGRect?) { frames[id] = frame }
    func unregister(_ id: AnyHashable) { frames[id] = nil }
    private var enumerators: [ObjectIdentifier: () -> [AnyHashable]] = [:]
    func addResolver(_ owner: AnyObject, enumerate: @escaping () -> [AnyHashable] = { [] }, _ resolve: @escaping (AnyHashable) -> CGRect?) {
        resolvers[ObjectIdentifier(owner)] = resolve
        enumerators[ObjectIdentifier(owner)] = enumerate
    }
    func removeResolver(_ owner: AnyObject) {
        resolvers[ObjectIdentifier(owner)] = nil
        enumerators[ObjectIdentifier(owner)] = nil
    }

    /// Identifiers of all registered targets (explicit ids of scroll content, including lazy rows).
    var allIDs: [AnyHashable] { Array(frames.keys) + enumerators.values.flatMap { $0() } }

    func frame(for id: AnyHashable) -> CGRect? {
        if let frame = frames[id]?() { return frame }
        for resolve in resolvers.values {
            if let frame = resolve(id) { return frame }
        }
        return nil
    }
}

@MainActor
final class ScrollProxyBox {
    // A reader can contain several scroll views. A nested one (for example
    // a horizontal row) must not replace the list's own scroll targets.
    private struct Source {
        weak var targets: ScrollTargets?
    }
    private var sources: [Source] = []

    var targets: ScrollTargets? { sources.first { $0.targets != nil }?.targets }

    func register(_ targets: ScrollTargets) {
        sources.removeAll { $0.targets == nil }
        sources.append(Source(targets: targets))
    }

    func scrollTo(_ id: AnyHashable, anchor: UnitPoint?) {
        for source in sources {
            if source.targets?.jump(to: id, anchor: anchor) == true { return }
        }
        UnsupportedNotes.shared.add("scrollTo: no scroll view here knows the id")
    }
}

struct ScrollProxyBoxKey: EnvironmentKey { static let defaultValue: ScrollProxyBox? = nil }
struct ScrollDisabledKey: EnvironmentKey { static let defaultValue = false }

extension EnvironmentValues {
    var scrollProxyBox: ScrollProxyBox? {
        get { self[ScrollProxyBoxKey.self] }
        set { self[ScrollProxyBoxKey.self] = newValue }
    }

    public var scrollDisabled: Bool {
        get { self[ScrollDisabledKey.self] }
        set { self[ScrollDisabledKey.self] = newValue }
    }
}

public struct ScrollViewProxy {
    let box: ScrollProxyBox

    @MainActor
    public func scrollTo<ID: Hashable>(_ id: ID, anchor: UnitPoint? = nil) {
        box.scrollTo(AnyHashable(id), anchor: anchor ?? Transaction.current.scrollTargetAnchor)
    }
}

public struct ScrollViewReader<Content: View>: View {
    public let content: (ScrollViewProxy) -> Content
    @State private var box = ScrollProxyBox()

    public init(@ViewBuilder content: @escaping (ScrollViewProxy) -> Content) {
        self.content = content
    }

    public var body: some View {
        // The content is laid out as one unit (an implicit stack), not flattened into the parent.
        VStack { content(ScrollViewProxy(box: box)) }
            .environment(\.scrollProxyBox, box)
    }
}

public enum ScrollIndicatorVisibility: Sendable { case automatic, visible, hidden, never }

extension View {
    public func scrollDisabled(_ disabled: Bool) -> some View { environment(\.scrollDisabled, disabled) }
    /// Dragging the content puts the on-screen keyboard away (Android; `automatic` leaves it). `interactively` does it as
    /// `immediately` does: only iOS lets a finger drag the keyboard.
    public func scrollDismissesKeyboard(_ mode: ScrollDismissesKeyboardMode) -> some View {
        environment(\.scrollDismissesKeyboardMode, mode)
    }
}

extension ViewListID {
    /// The innermost explicit identity (ForEach id or `.id`), used as a scroll target id.
    var lastExplicit: AnyHashable? {
        for component in components.reversed() {
            if case .explicit(let id) = component { return id }
        }
        return nil
    }
}

// MARK: - Lazy stacks

/// Sums of a sequence with point updates, both O(log n) (a Fenwick tree).
struct PrefixSums {
    private var tree: [CGFloat]

    init(zeros count: Int) { tree = Array(repeating: 0, count: count + 1) }

    init(_ values: [CGFloat]) {
        tree = [0] + values
        for index in 1..<max(tree.count, 1) {
            let parent = index + (index & -index)
            if parent < tree.count { tree[parent] += tree[index] }
        }
    }

    var count: Int { tree.count - 1 }

    /// Adds `delta` to the value at `index`.
    mutating func add(_ delta: CGFloat, at index: Int) {
        var position = index + 1
        while position < tree.count {
            tree[position] += delta
            position += position & -position
        }
    }

    /// The sum of the first `count` values.
    func prefix(_ count: Int) -> CGFloat {
        var position = min(count, tree.count - 1)
        var sum: CGFloat = 0
        while position > 0 {
            sum += tree[position]
            position -= position & -position
        }
        return sum
    }
}

/// Sizes measured so far and estimates for the rest; shared by a lazy stack's layout computers.
/// Estimates stay fixed so measuring a window of rows cannot move every unmeasured row above it.
@MainActor
final class LazyStackState {
    let axis: Axis
    /// Explicit spacing; nil uses the views' own spacing (measured between built neighbours).
    let fixedSpacing: CGFloat?
    private(set) var ids: ViewListIDs = (0..<0).lazy.map { _ in ViewListID() }
    private(set) lazy var index = ViewListPositions(ids)
    /// Measured sizes by identity (kept while a row is still in the data).
    private(set) var sizes: [ViewListID: CGFloat] = [:]
    /// Spacing before an element (from its previous neighbour), once both were built.
    private(set) var gaps: [ViewListID: CGFloat] = [:]
    private var estimatedSize: CGFloat?
    private var estimatedGap: CGFloat?
    private let rowEstimate: CGFloat?
    /// Per position: measured sizes and how many are measured, measured gaps and their count.
    private var sizeSums = PrefixSums([])
    private var sizeCounts = PrefixSums([])
    private var gapSums = PrefixSums([])
    private var gapCounts = PrefixSums([])
    /// Explicit ids (`ForEach` ids, `.id`) to positions, for scroll targets (built on demand).
    private var explicitIndex: [AnyHashable: Int]?
    unowned let tracer: UpdateTracer

    init(axis: Axis, spacing: CGFloat?, rowEstimate: CGFloat?, tracer: UpdateTracer) {
        self.axis = axis
        self.fixedSpacing = spacing
        self.rowEstimate = rowEstimate
        self.tracer = tracer
    }

    private weak var flatList: FlatViewList?

    /// The list changed: positions are rebuilt (O(n), once per list change).
    func setList(_ flat: FlatViewList) {
        guard flat !== flatList else { return }
        flatList = flat
        let newIDs = flat.ids
        guard !newIDs.elementsEqual(ids) else { return }
        let newIndex = flat.indexByID
        sizes = sizes.filter { newIndex[$0.key] != nil }
        gaps = gaps.filter { id, _ in
            guard let previous = index[id], let next = newIndex[id], previous > 0, next > 0 else { return false }
            return ids[previous - 1] == newIDs[next - 1]
        }
        if sizes.isEmpty { estimatedSize = nil }
        if gaps.isEmpty { estimatedGap = nil }
        ids = newIDs
        index = newIndex
        explicitIndex = nil
        if sizes.isEmpty && gaps.isEmpty {
            // No measurements to transfer on the first pass. The first gap
            // is always known to be zero, even for automatic spacing.
            let empty = PrefixSums(zeros: newIDs.count)
            sizeSums = empty
            sizeCounts = empty
            gapSums = empty
            gapCounts = empty
            gapCounts.add(1, at: 0)
            return
        }
        var sizeValues = [CGFloat](repeating: 0, count: newIDs.count)
        var sizeKnown = [CGFloat](repeating: 0, count: newIDs.count)
        var gapValues = [CGFloat](repeating: 0, count: newIDs.count)
        var gapKnown = [CGFloat](repeating: 0, count: newIDs.count)
        for (position, id) in newIDs.enumerated() {
            if let size = sizes[id] { sizeValues[position] = size; sizeKnown[position] = 1 }
            if position == 0 { gapKnown[position] = 1 } else if let gap = gaps[id] { gapValues[position] = gap; gapKnown[position] = 1 }
        }
        sizeSums = PrefixSums(sizeValues)
        sizeCounts = PrefixSums(sizeKnown)
        gapSums = PrefixSums(gapValues)
        gapCounts = PrefixSums(gapKnown)
    }

    func setSize(_ size: CGFloat, for id: ViewListID) {
        let old = sizes[id]
        guard old != size else { return }
        sizes[id] = size
        if estimatedSize == nil, size > 0 { estimatedSize = size }
        guard let position = index[id] else { return }
        sizeSums.add(size - (old ?? 0), at: position)
        if old == nil { sizeCounts.add(1, at: position) }
    }

    func setGap(_ gap: CGFloat, before id: ViewListID) {
        let old = gaps[id]
        guard old != gap else { return }
        gaps[id] = gap
        if estimatedGap == nil { estimatedGap = gap }
        guard let position = index[id], position > 0 else { return }
        gapSums.add(gap - (old ?? 0), at: position)
        if old == nil { gapCounts.add(1, at: position) }
    }

    var estimate: CGFloat { rowEstimate ?? estimatedSize ?? 28 }

    func size(at position: Int) -> CGFloat { sizes[ids[position]] ?? estimate }

    /// Leading offset of an element along the axis.
    func offset(at position: Int) -> CGFloat {
        let sizesBefore = sizeSums.prefix(position) + (CGFloat(position) - sizeCounts.prefix(position)) * estimate
        let gapsThrough: CGFloat
        if let fixedSpacing {
            gapsThrough = CGFloat(position) * fixedSpacing
        } else {
            gapsThrough = gapSums.prefix(position + 1) + (CGFloat(position + 1) - gapCounts.prefix(position + 1)) * (estimatedGap ?? 8)
        }
        return sizesBefore + gapsThrough
    }

    var totalLength: CGFloat {
        guard !ids.isEmpty else { return 0 }
        return offset(at: ids.count - 1) + size(at: ids.count - 1)
    }

    /// Indices intersecting `range` (stack-local coordinates along the axis).
    func visibleIndices(in range: ClosedRange<CGFloat>) -> [Int] {
        guard !ids.isEmpty else { return [] }
        // The first element ending past the range's start (ends grow with the index).
        var low = 0, high = ids.count
        while low < high {
            let middle = (low + high) / 2
            tracer.counters.listElementVisits += 1
            if offset(at: middle) + size(at: middle) > range.lowerBound { high = middle } else { low = middle + 1 }
        }
        var result: [Int] = []
        var position = low
        while position < ids.count {
            tracer.counters.listElementVisits += 1
            let start = offset(at: position)
            if start >= range.upperBound { break }
            if start + size(at: position) > range.lowerBound {
                result.append(position)
                // Nothing measured yet: build one row first so the estimate is real before filling
                // the viewport (avoids building rows that turn out to be off-screen).
                if rowEstimate == nil, sizes.isEmpty { break }
            }
            position += 1
        }
        return result
    }

    /// Position of an explicit id (scroll targets).
    func position(ofExplicit id: AnyHashable) -> Int? {
        if explicitIndex == nil {
            var map: [AnyHashable: Int] = [:]
            for (position, element) in ids.enumerated() {
                if let explicit = element.lastExplicit, map[explicit] == nil { map[explicit] = position }
            }
            explicitIndex = map
        }
        return explicitIndex?[id]
    }
}

final class LazyStackComputer: LayoutComputer {
    let state: LazyStackState
    let children: [(index: Int, id: ViewListID, computer: LayoutComputer)]
    let crossGuide: (AlignmentKey, any AlignmentID.Type)

    init(state: LazyStackState, children: [(index: Int, id: ViewListID, computer: LayoutComputer)], crossGuide: (AlignmentKey, any AlignmentID.Type), path: ViewPath, tracer: UpdateTracer) {
        self.state = state
        self.children = children
        self.crossGuide = crossGuide
        super.init(path: path, tracer: tracer)
    }

    private func measure(cross: CGFloat?) -> [CGSize] {
        let axis = state.axis
        let sizes = children.map { child in
            let size = child.computer.sizeThatFits(ProposedViewSize(main: nil, cross: cross, axis: axis))
            state.setSize(size[axis], for: child.id)
            return size
        }
        if state.fixedSpacing == nil {
            for (previous, child) in zip(children, children.dropFirst()) where child.index == previous.index + 1 {
                state.setGap(previous.computer.spacing.distance(to: child.computer.spacing, along: axis), before: child.id)
            }
        }
        return sizes
    }

    override func computeSize(_ proposal: ProposedViewSize) -> CGSize {
        let axis = state.axis
        let sizes = measure(cross: proposal[axis.other])
        // Lazy stacks take the proposed cross-axis size (unlike eager stacks).
        let fitted = sizes.reduce(CGFloat(0)) { max($0, $1[axis.other]) }
        let cross = proposal[axis.other].flatMap { $0.isFinite ? $0 : nil } ?? fitted
        return CGSize(main: state.totalLength, cross: cross, axis: axis)
    }

    func place(in geometry: ViewGeometry) -> Placements {
        let axis = state.axis
        let sizes = measure(cross: geometry.size[axis.other])
        let alignments = children.indices.map { children[$0].computer.dimensions(size: sizes[$0])[crossGuide.0, crossGuide.1] }
        let containerLine = geometry.size[axis.other] * (crossGuide.1 == HCenterAlignment.self || crossGuide.1 == VCenterAlignment.self ? 0.5 : crossGuide.1 == TrailingAlignment.self || crossGuide.1 == BottomAlignment.self ? 1 : 0)
        var geometries: [ViewGeometry] = []
        geometries.reserveCapacity(children.count)
        for (position, child) in children.enumerated() {
            let size = sizes[position]
            var origin = geometry.origin
            origin[axis] += state.offset(at: child.index)
            origin[axis.other] += containerLine - alignments[position]
            geometries.append(ViewGeometry(origin: origin, size: size, proposal: ProposedViewSize(main: nil, cross: geometry.size[axis.other], axis: axis)))
        }
        return Placements(geometries: geometries, hidden: Array(repeating: false, count: geometries.count))
    }

    override func isEquivalent(to other: LayoutComputer) -> Bool {
        guard let other = other as? LazyStackComputer, other.state === state, other.children.count == children.count else { return false }
        for (a, b) in zip(other.children, children) where a.computer !== b.computer || a.index != b.index { return false }
        return true
    }
}

extension _ViewInputs {
    /// Lazy stack: inside a scroll view only elements near the viewport are instantiated.
    func makeLazyStack(axis: Axis, crossGuide: (AlignmentKey, any AlignmentID.Type), spacing: CGFloat?, list: ViewList,
                       eagerLayout: Attribute<some Layout>, pinned: Attribute<ViewListID?>? = nil,
                       usesFullListPositions: Bool = false, rowEstimate: CGFloat? = nil) -> _ViewOutputs {
        guard let viewport = scrollViewport else {
            return makeLayoutContainer(layout: eagerLayout, list: list)
        }
        let state = LazyStackState(axis: axis, spacing: spacing, rowEstimate: rowEstimate, tracer: tracer)
        let geometry = self.geometry
        let targets = scrollTargets
        unowned let host = self.host
        func wantedIndices(_ viewport: CGRect) -> [Int] {
            let origin = geometry.peekValue?.origin ?? .zero
            let start = viewport.origin[axis] - origin[axis]
            var indices = state.visibleIndices(in: start...(start + viewport.size[axis]))
            if let id = pinned?.value, let index = state.index[id], !indices.contains(index) {
                indices.insert(index, at: indices.firstIndex { $0 > index } ?? indices.endIndex)
            }
            return indices
        }
        var placedRows: Set<ViewListID> = []
        var anchor: (position: Int, offset: CGFloat)?
        let container = ViewListContainer(list: list.standaloneSwipeRows(in: self), inputs: self, childAxis: axis, usesFullListPositions: usesFullListPositions) { flat in
            state.setList(flat)
            // Peek (no dependency): the viewport's size depends on this stack's layout. Viewport
            // changes re-run this filter through the observer below.
            // Until the viewport is known (first pass) nothing is built; the viewport observer
            // re-runs this once layout established it, within the same update.
            guard let current = viewport.peekValue else { return [] }
            let wanted = wantedIndices(current)
            let start = current.origin[axis] - (geometry.peekValue?.origin[axis] ?? 0)
            if targets != nil, targets?.hasDestination == false, start >= 0,
               let position = wanted.first(where: { placedRows.contains(flat.ids[$0]) }) {
                anchor = (position, state.offset(at: position))
            } else {
                anchor = nil
            }
            return wanted.map { flat[$0] }
        }
        let items = container.items!
        let viewportObserver = Attribute<CGRect>(subgraph, isEqual: { $0 == $1 }) { viewport.value }
        viewportObserver.order = depth
        viewportObserver.onChange = { _ in items.invalidate() }
        viewportObserver.isEager = true
        // While no row shows, nothing asks where the stack is: it finds out itself, or a stack that comes in (or moves)
        // in the middle of the viewport would go on filtering for its old place.
        let originObserver = Attribute<CGFloat>(subgraph, isEqual: { $0 == $1 }) { geometry.value.origin[axis] }
        originObserver.order = depth
        originObserver.onChange = { _ in if items.peekValue?.isEmpty ?? true { items.invalidate() } }
        originObserver.isEager = true
        let path = self.path
        let tracer = self.tracer
        let computer = Attribute<LayoutComputer>(subgraph, isEqual: LayoutComputer.equivalence) {
            let children = items.value.map { item in (index: state.index[item.id] ?? 0, id: item.id, computer: item.outputs.layout.value) }
            return LazyStackComputer(state: state, children: children, crossGuide: crossGuide, path: path, tracer: tracer)
        }
        let placements = Attribute<Placements>(subgraph, isEqual: { $0 == $1 }) {
            let engine = computer.value as! LazyStackComputer
            tracer.record(.placement, path)
            let result = engine.place(in: geometry.value)
            if let anchor, let targets {
                let delta = state.offset(at: anchor.position) - anchor.offset
                if abs(delta) >= 0.0001, self.transaction.scrollContentOffsetAdjustmentBehavior != .disabled {
                    host.enqueueAfterUpdate { targets.correctLayoutOffset?(axis, delta) }
                }
            }
            anchor = nil
            placedRows = Set(engine.children.map(\.id))
            // Measured sizes may change which rows should be visible: re-filter after this pass.
            let wanted = wantedIndices(viewport.peekValue ?? .zero)
            if wanted.count != engine.children.count || zip(wanted, engine.children).contains(where: { $0 != $1.index }) {
                host.enqueueAfterUpdate { items.invalidate() }
            }
            if let targets, targets.hasDestination {
                host.enqueueAfterUpdate { targets.refineDestination() }
            }
            return result
        }
        container.placement = { index in
            let all = placements.value.geometries
            return index < all.count ? all[index] : .zero
        }
        if let targets {
            let spaceOrigin = self.spaceOrigin
            func frame(at index: Int) -> CGRect {
                let space = spaceOrigin?.peekValue ?? .zero
                let local = geometry.peekValue?.origin ?? .zero
                let origin = CGPoint(x: local.x + space.x, y: local.y + space.y)
                var frame = CGRect(origin: origin, size: geometry.peekValue?.size ?? .zero)
                frame.origin[axis] += state.offset(at: index)
                if axis == .vertical { frame.size.height = state.size(at: index) } else { frame.size.width = state.size(at: index) }
                return frame
            }
            targets.addResolver(state, enumerate: { state.ids.compactMap(\.lastExplicit) }) { id in
                if let section = id.base as? ListSectionIndexTarget, let index = state.index[section.row] {
                    return frame(at: index)
                }
                return state.position(ofExplicit: id).map { frame(at: $0) }
            }
            if let enabled = targetLayout {
                targets.addLayout(state) {
                    guard enabled.value else { return [] }
                    return state.ids.indices.map { (state.ids[$0].lastExplicit, frame(at: $0)) }
                }
            }
            subgraph.onDestroy { [weak targets] in
                targets?.removeResolver(state)
                targets?.removeLayout(state)
            }
        }
        let preferences = PreferenceOutputs.combined(keys: preferenceKeys, subgraph: subgraph) {
            var parts: [PreferenceOutputs] = []
            for item in items.value where !item.outputs.preferences.isEmpty { parts.append(item.outputs.preferences) }
            return parts
        }
        return _ViewOutputs(layout: computer, preferences: preferences)
    }
}

public struct LazyVStack<Content: View>: View {
    let alignment: HorizontalAlignment
    let spacing: CGFloat?
    let content: Content

    public init(alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, pinnedViews: PinnedScrollableViews = [], @ViewBuilder content: () -> Content) {
        if !pinnedViews.isEmpty { UnsupportedNotes.shared.add("pinnedViews") }
        self.alignment = alignment
        self.spacing = spacing
        self.content = content()
    }

    public var body: Never { primitiveBody(Self.self) }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let inputs = inputs.with(path: "LazyVStack")
        let list = Content._makeViewList(view: view.project(inputs) { $0.content }, inputs: inputs.listInputs)
        let (alignment, spacing) = AnyAttribute.withoutDependencies { (view.attribute.value.alignment, view.attribute.value.spacing) }
        let layout = view.project(inputs) { _LazyEagerStackLayout(base: _VStackLayout(alignment: $0.alignment, spacing: $0.spacing), axis: .vertical) }
        return inputs.makeLazyStack(axis: .vertical, crossGuide: (alignment.key, alignment.id), spacing: spacing, list: list.list, eagerLayout: layout.attribute)
    }
}

public struct LazyHStack<Content: View>: View {
    let alignment: VerticalAlignment
    let spacing: CGFloat?
    let content: Content

    public init(alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, pinnedViews: PinnedScrollableViews = [], @ViewBuilder content: () -> Content) {
        if !pinnedViews.isEmpty { UnsupportedNotes.shared.add("pinnedViews") }
        self.alignment = alignment
        self.spacing = spacing
        self.content = content()
    }

    public var body: Never { primitiveBody(Self.self) }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let inputs = inputs.with(path: "LazyHStack")
        let list = Content._makeViewList(view: view.project(inputs) { $0.content }, inputs: inputs.listInputs)
        let (alignment, spacing) = AnyAttribute.withoutDependencies { (view.attribute.value.alignment, view.attribute.value.spacing) }
        let layout = view.project(inputs) { _LazyEagerStackLayout(base: _HStackLayout(alignment: $0.alignment, spacing: $0.spacing), axis: .horizontal) }
        return inputs.makeLazyStack(axis: .horizontal, crossGuide: (alignment.key, alignment.id), spacing: spacing, list: list.list, eagerLayout: layout.attribute)
    }
}

// MARK: - Scroll geometry

/// Mirrors `SwiftUI.ScrollGeometry`.
public struct ScrollGeometry: Equatable, Sendable, CustomDebugStringConvertible {
    public init(contentOffset: CGPoint, contentSize: CGSize, contentInsets: EdgeInsets, containerSize: CGSize) {
        self.contentOffset = contentOffset
        self.contentSize = contentSize
        self.contentInsets = contentInsets
        self.containerSize = containerSize
    }

    public var debugDescription: String {
        "ScrollGeometry(contentOffset: \(contentOffset), contentSize: \(contentSize), contentInsets: \(contentInsets), containerSize: \(containerSize))"
    }

    public var contentOffset: CGPoint
    public var contentSize: CGSize
    public var contentInsets: EdgeInsets
    public var containerSize: CGSize
    public var visibleRect: CGRect { CGRect(origin: contentOffset, size: containerSize) }
    public var bounds: CGRect { CGRect(origin: contentOffset, size: containerSize) }
}

/// One `onScrollGeometryChange` registration (called after updates when its value changes).
@MainActor
final class ScrollGeometryObserver {
    let update: @MainActor (ScrollGeometry) -> Void
    init(update: @escaping @MainActor (ScrollGeometry) -> Void) { self.update = update }
}

struct ScrollGeometryObserversKey: EnvironmentKey { static let defaultValue: [ScrollGeometryObserver] = [] }

extension EnvironmentValues {
    var scrollGeometryObservers: [ScrollGeometryObserver] {
        get { self[ScrollGeometryObserversKey.self] }
        set { self[ScrollGeometryObserversKey.self] = newValue }
    }
}

extension ScrollGeometryObserver: _GraphComparable {
    nonisolated static func _isIdentical(_ lhs: ScrollGeometryObserver, _ rhs: ScrollGeometryObserver) -> Bool { lhs === rhs }
}

struct _ScrollGeometryChangeModifier<T: Equatable>: ViewModifier {
    let transform: (ScrollGeometry) -> T
    let action: @MainActor (T, T) -> Void
    @State private var box = Box()

    @MainActor final class Box {
        var last: T?
        var transform: ((ScrollGeometry) -> T)?
        var action: (@MainActor (T, T) -> Void)?
        lazy var observer = ScrollGeometryObserver { [unowned self] geometry in
            guard let transform else { return }
            let value = transform(geometry)
            let old = last
            last = value
            if let old, old != value { action?(old, value) } else if old == nil { action?(value, value) }
        }
    }

    func body(content: Content) -> some View {
        box.transform = transform
        box.action = action
        let observer = box.observer
        return content.transformEnvironment(\.scrollGeometryObservers) { $0.append(observer) }
    }
}

extension View {
    public func onScrollGeometryChange<T: Equatable>(for type: T.Type, of transform: @escaping (ScrollGeometry) -> T, action: @escaping @MainActor (_ oldValue: T, _ newValue: T) -> Void) -> some View {
        modifier(_ScrollGeometryChangeModifier(transform: transform, action: action))
    }

}

public enum ScrollPhase: Hashable, Sendable, CustomDebugStringConvertible {
    case idle, tracking, interacting, decelerating, animating

    public var debugDescription: String {
        switch self {
        case .idle: "idle"
        case .tracking: "tracking"
        case .interacting: "interacting"
        case .decelerating: "decelerating"
        case .animating: "animating"
        }
    }
}

public enum ScrollDismissesKeyboardMode: Sendable { case automatic, immediately, interactively, never }

/// A lazy stack outside a scroll view (laid out eagerly). Like SwiftUI's, it takes the proposed
/// cross-axis size and has standard spacing around it (it is a container, not its children).
struct _LazyEagerStackLayout<Base: Layout>: Layout {
    let base: Base
    let axis: Axis

    typealias Cache = Base.Cache
    func makeCache(subviews: Subviews) -> Base.Cache { base.makeCache(subviews: subviews) }
    func updateCache(_ cache: inout Base.Cache, subviews: Subviews) { base.updateCache(&cache, subviews: subviews) }

    func spacing(subviews: Subviews, cache: inout Base.Cache) -> ViewSpacing { .default }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Base.Cache) -> CGSize {
        var size = base.sizeThatFits(proposal: proposal, subviews: subviews, cache: &cache)
        if let cross = proposal[axis.other], cross.isFinite { size[axis.other] = cross }
        return size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Base.Cache) {
        base.placeSubviews(in: bounds, proposal: proposal, subviews: subviews, cache: &cache)
    }
}
