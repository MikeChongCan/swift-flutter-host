import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Measurements belong to one arrangement of tracks. Cells keep their own
/// list IDs even when a width change regroups them into different lines.
@MainActor
private final class LazyGridLines {
    let tracks: [_LazyGridLayout.Track]
    let offsets: [CGFloat]
    let crossSize: CGFloat
    let spacing: CGFloat
    let cellCount: Int
    let count: Int
    // A section header or footer starts a new line, even after a partial row.
    // Keep one entry per such break. An ordinary grid needs no index.
    private struct Span {
        let cell: Int
        let line: Int
    }
    private let spans: [Span]
    private var sizes = [Int: CGFloat]()
    private var sums: PrefixSums
    private var measured: PrefixSums
    private var firstSize: CGFloat?

    init(tracks: [_LazyGridLayout.Track], layout: _LazyGridLayout, list: FlatViewList) {
        self.tracks = tracks
        cellCount = list.count
        var cell = 0, line = 0
        spans = list.sectionPositions.map { position in
            line += Self.lineCount(cells: position - cell, tracks: tracks.count)
            defer { cell = position + 1; line += 1 }
            return Span(cell: position, line: line)
        }
        count = tracks.isEmpty ? 0 : line + Self.lineCount(cells: list.count - cell, tracks: tracks.count)
        spacing = layout.spacing
        crossSize = layout.crossSize(tracks)
        var cross: CGFloat = 0
        offsets = tracks.map { track in
            defer { cross += track.size + track.gap }
            return cross
        }
        sums = PrefixSums(zeros: self.count)
        measured = PrefixSums(zeros: self.count)
    }

    static func lineCount(cells: Int, tracks: Int) -> Int {
        tracks == 0 ? 0 : cells / tracks + (cells % tracks == 0 ? 0 : 1)
    }

    private func bounds(_ includes: (Span) -> Bool) -> (Span, Span) {
        var low = 0, high = spans.count
        while low < high {
            let middle = (low + high) / 2
            if includes(spans[middle]) { low = middle + 1 } else { high = middle }
        }
        let before = low == 0 ? Span(cell: -1, line: -1) : spans[low - 1]
        let after = low == spans.count ? Span(cell: cellCount, line: count) : spans[low]
        return (before, after)
    }

    func slot(at cell: Int) -> (line: Int, offset: CGFloat, track: _LazyGridLayout.Track) {
        let (span, _) = bounds { $0.cell <= cell }
        if span.cell == cell {
            return (span.line, 0, .init(size: crossSize, gap: 0))
        }
        let offset = cell - span.cell - 1
        let line = span.line + 1 + offset / tracks.count
        let column = offset % tracks.count
        return (line, offsets[column], tracks[column])
    }

    private func cells(at line: Int) -> Range<Int> {
        let (span, next) = bounds { $0.line <= line }
        if span.line == line { return span.cell..<(span.cell + 1) }
        let first = span.cell + 1 + (line - span.line - 1) * tracks.count
        return first..<min(first + tracks.count, next.cell)
    }

    var estimate: CGFloat { firstSize ?? 28 }
    func size(at line: Int) -> CGFloat { sizes[line] ?? estimate }

    func setSize(_ size: CGFloat, at line: Int) {
        let previous = sizes[line]
        guard size != previous else { return }
        sizes[line] = size
        if firstSize == nil, size > 0, bounds({ $0.line <= line }).0.line != line { firstSize = size }
        sums.add(size - (previous ?? 0), at: line)
        if previous == nil { measured.add(1, at: line) }
    }

    func offset(at line: Int) -> CGFloat {
        sums.prefix(line) + (CGFloat(line) - measured.prefix(line)) * estimate + CGFloat(line) * spacing
    }

    var length: CGFloat { count == 0 ? 0 : offset(at: count - 1) + size(at: count - 1) }

    func cells(in range: ClosedRange<CGFloat>, tracer: UpdateTracer) -> [Int] {
        var low = 0, high = count
        while low < high {
            let middle = (low + high) / 2
            tracer.counters.listElementVisits += 1
            if offset(at: middle) + size(at: middle) > range.lowerBound { high = middle } else { low = middle + 1 }
        }
        var result: [Int] = []
        for line in low..<count {
            tracer.counters.listElementVisits += 1
            if offset(at: line) >= range.upperBound { break }
            result.append(contentsOf: cells(at: line))
            // Measure one ordinary line before estimating the rest of the viewport.
            if sizes.isEmpty, bounds({ $0.line <= line }).0.line != line { break }
        }
        return result
    }
}

private struct LazyGridWindow: Equatable {
    let viewport: CGRect
    let geometry: ViewGeometry
    let direction: LayoutDirection

    func range(on axis: Axis) -> ClosedRange<CGFloat> {
        let start = viewport.origin[axis] - geometry.origin[axis]
        let end = start + viewport.size[axis]
        if axis == .horizontal && direction == .rightToLeft {
            return (geometry.size.width - end)...(geometry.size.width - start)
        }
        return start...end
    }
}

@MainActor
private final class LazyGridSelection {
    weak var list: FlatViewList?
    var lines: LazyGridLines?
    var isEager = false
    var positions = [ViewListID: Int]()
    private var explicitPositions: [AnyHashable: Int]?

    /// A new order or cross-axis proposal can change every line's height.
    func update(list: FlatViewList, layout: _LazyGridLayout, window: LazyGridWindow?) -> Bool {
        let listChanged = self.list !== list
        if listChanged {
            self.list = list
            explicitPositions = nil
        }
        let available = window?.geometry.proposal[layout.axis.other]
        let eager = layout.spacing < 0 ||
            (window != nil && available?.isFinite != true)
        let tracks = !eager ? available.map { layout.tracks(available: $0) } : nil
        if let tracks {
            if listChanged || lines?.tracks != tracks || lines?.spacing != layout.spacing {
                lines = LazyGridLines(tracks: tracks, layout: layout, list: list)
                isEager = false
                return true
            }
        } else if lines != nil || eager != isEager {
            lines = nil
            isEager = eager
            return true
        }
        return listChanged
    }

    func position(of id: AnyHashable) -> Int? {
        if explicitPositions == nil, let list {
            var positions = [AnyHashable: Int]()
            for (index, element) in list.ids.enumerated() {
                if let key = element.lastExplicit, positions[key] == nil { positions[key] = index }
            }
            explicitPositions = positions
        }
        return explicitPositions?[id]
    }
}

private final class LazyGridComputer: LayoutComputer {
    let layout: _LazyGridLayout
    let lines: LazyGridLines?
    let cellCount: Int
    let children: [(position: Int, computer: LayoutComputer)]
    let direction: LayoutDirection

    init(layout: _LazyGridLayout, lines: LazyGridLines?, cellCount: Int, children: [(Int, LayoutComputer)],
         direction: LayoutDirection, path: ViewPath, tracer: UpdateTracer) {
        self.layout = layout
        self.lines = lines
        self.cellCount = cellCount
        self.children = children
        self.direction = direction
        super.init(path: path, tracer: tracer)
    }

    private func measure(_ lines: LazyGridLines) -> [CGSize] {
        let axis = layout.axis
        var heights = [Int: CGFloat]()
        let sizes = children.map { position, computer in
            let (line, _, track) = lines.slot(at: position)
            let size = computer.sizeThatFits(ProposedViewSize(main: nil, cross: track.size, axis: axis))
            heights[line] = max(heights[line] ?? 0, size[axis])
            return size
        }
        // The first positive line seen in layout order sets the estimate.
        for line in heights.keys.sorted() { lines.setSize(heights[line]!, at: line) }
        return sizes
    }

    override func computeSize(_ proposal: ProposedViewSize) -> CGSize {
        let axis = layout.axis
        let available = proposal[axis.other].flatMap { $0.isFinite ? $0 : nil } ?? CGFloat(layout.items.count) * 80
        let tracks = layout.tracks(available: available)
        if let lines, lines.tracks == tracks {
            _ = measure(lines)
            return CGSize(main: lines.length, cross: lines.crossSize, axis: axis)
        }
        // The parent can try other proposals before committing its placement.
        // Only the resolved offer changes which children are instantiated.
        let count = LazyGridLines.lineCount(cells: cellCount, tracks: tracks.count)
        let length = CGFloat(count) * (lines?.estimate ?? 28) + CGFloat(max(count - 1, 0)) * layout.spacing
        return CGSize(main: length, cross: layout.crossSize(tracks), axis: axis)
    }

    func place(in geometry: ViewGeometry) -> Placements {
        guard let lines, !lines.tracks.isEmpty else { return Placements(geometries: [], hidden: []) }
        let sizes = measure(lines)
        let axis = layout.axis
        let cross = geometry.origin[axis.other] + max(0, (geometry.size[axis.other] - lines.crossSize) / 2)
        let frames = zip(children, sizes).map { child, size in
            let (line, offset, track) = lines.slot(at: child.position)
            let (point, proposal) = layout.cellPlacement(size: size, lineSize: lines.size(at: line),
                main: geometry.origin[axis] + lines.offset(at: line), cross: cross + offset,
                slot: track.size, alignment: track.alignment ?? layout.alignment)
            var placed = ViewGeometry(origin: point, size: child.computer.sizeThatFits(proposal), proposal: proposal)
            if direction == .rightToLeft { placed.reflectHorizontally(in: geometry) }
            return placed
        }
        return Placements(geometries: frames, hidden: Array(repeating: false, count: frames.count))
    }
}

extension _ViewInputs {
    func makeLazyGrid(layout: Attribute<_LazyGridLayout>, list: ViewList) -> _ViewOutputs {
        let axis = AnyAttribute.withoutDependencies { layout.value.axis }
        guard let viewport = scrollViewport, let targets = scrollTargets,
              targets.axes.contains(axis == .vertical ? .vertical : .horizontal) else {
            return makeLayoutContainer(layout: layout, list: list)
        }
        var inputs = self
        if let attachment = inputs.accessibility, !attachment.isConsumed {
            inputs.render = inputs.makePlatformNode(content: inputs.constant(RenderContent.effect(.group)))
        }
        let geometry = self.geometry, environment = self.environment, tracer = self.tracer, path = self.path
        unowned let host = self.host
        let window = Attribute<LazyGridWindow>(subgraph, isEqual: { $0 == $1 }) {
            LazyGridWindow(viewport: viewport.value, geometry: geometry.value, direction: environment.value.layoutDirection)
        }
        let selection = LazyGridSelection()
        let computer = Attribute<LayoutComputer>(subgraph, isEqual: LayoutComputer.equivalence)
        var placedLines = Set<Int>()
        var anchor: (line: Int, offset: CGFloat)?
        let transformed = list.standaloneSwipeRows(in: inputs)
        let container = ViewListContainer(list: transformed, inputs: inputs, childAxis: nil, usesFullListPositions: true) { flat in
            let current = window.peekValue
            let changed = selection.update(list: flat, layout: layout.value, window: current)
            if changed {
                placedLines.removeAll()
                // The chosen IDs could be unchanged after a resize or append.
                host.enqueueAfterUpdate { if !computer.isDestroyed { computer.invalidate() } }
            }
            anchor = nil
            if selection.isEager { return flat.ids.indices.map { flat[$0] } }
            guard let current, let lines = selection.lines else { return [] }
            let range = current.range(on: axis)
            let indices = lines.cells(in: range, tracer: tracer)
            if axis == .vertical || current.direction == .leftToRight {
                if !targets.hasDestination, range.lowerBound >= 0,
                   let index = indices.first(where: { placedLines.contains(lines.slot(at: $0).line) }) {
                    let line = lines.slot(at: index).line
                    anchor = (line, lines.offset(at: line))
                }
            }
            let selected = indices.map { index in (index, flat[index]) }
            selection.positions = Dictionary(selected.map { ($0.1.0, $0.0) }, uniquingKeysWith: { first, _ in first })
            return selected.map(\.1)
        }
        let items = container.items!
        let flatList = container.fullList!
        window.order = depth
        var hadFiniteCrossOffer = false
        window.onChange = { current in
            let finite = current.geometry.proposal[axis.other]?.isFinite == true
            if !selection.isEager || finite != hadFiniteCrossOffer { items.invalidate() }
            hadFiniteCrossOffer = finite
        }
        window.isEager = true
        let eagerCache = LayoutCacheBox<Void>()
        eagerCache.cache = ()
        computer.setRule {
            let grid = layout.value, current = items.value
            let direction = environment.value.layoutDirection
            if selection.isEager {
                return LayoutEngineComputer(layout: grid, children: current.map { $0.outputs.layout.value },
                    traits: current.map(\.traits), direction: direction, cacheBox: eagerCache, path: path, tracer: tracer)
            }
            let children = current.compactMap { item in selection.positions[item.id].map { ($0, item.outputs.layout.value) } }
            return LazyGridComputer(layout: grid, lines: selection.lines, cellCount: flatList.value.count,
                children: children, direction: direction, path: path, tracer: tracer)
        }
        let placements = Attribute<Placements>(subgraph, isEqual: { $0 == $1 }) {
            let placed = geometry.value, engine = computer.value
            tracer.record(.placement, path)
            if let grid = engine as? LazyGridComputer {
                let oldLength = grid.lines?.length
                let result = grid.place(in: placed)
                if let lines = grid.lines, !lines.tracks.isEmpty {
                    if let anchor, !targets.hasDestination, self.transaction.scrollContentOffsetAdjustmentBehavior != .disabled {
                        let delta = lines.offset(at: anchor.line) - anchor.offset
                        if abs(delta) >= 0.0001 { host.enqueueAfterUpdate { targets.correctLayoutOffset?(axis, delta) } }
                    }
                    placedLines = Set(grid.children.map { lines.slot(at: $0.position).line })
                    if let current = window.peekValue {
                        let needed = lines.cells(in: current.range(on: axis), tracer: tracer)
                        if needed.count != grid.children.count || zip(needed, grid.children).contains(where: { $0 != $1.position }) {
                            host.enqueueAfterUpdate { if !items.isDestroyed { items.invalidate() } }
                        }
                    }
                }
                anchor = nil
                if oldLength != grid.lines?.length {
                    host.enqueueAfterUpdate { if !computer.isDestroyed { computer.invalidate() } }
                }
                if targets.hasDestination { host.enqueueAfterUpdate { targets.refineDestination() } }
                return result
            }
            return (engine as! LayoutEngineComputer<_LazyGridLayout>).place(in: placed)
        }
        placements.order = depth
        placements.isEager = true
        container.placement = { index in
            let frames = placements.value.geometries
            return index < frames.count ? frames[index] : .zero
        }

        let space = spaceOrigin
        func frame(at index: Int) -> CGRect? {
            guard let lines = selection.lines, !lines.tracks.isEmpty, let current = window.peekValue else { return nil }
            let (row, offset, track) = lines.slot(at: index)
            let parent = current.geometry
            var origin = parent.origin
            origin[axis] += lines.offset(at: row)
            origin[axis.other] += max(0, (parent.size[axis.other] - lines.crossSize) / 2) + offset
            let size = CGSize(main: lines.size(at: row), cross: track.size, axis: axis)
            var child = ViewGeometry(origin: origin, size: size, proposal: ProposedViewSize(size))
            if current.direction == .rightToLeft { child.reflectHorizontally(in: parent) }
            let outside = space?.peekValue ?? .zero
            return child.frame.offsetBy(dx: outside.x, dy: outside.y)
        }
        targets.addResolver(selection, enumerate: { selection.list?.ids.compactMap(\.lastExplicit) ?? [] }) { id in
            selection.position(of: id).flatMap { frame(at: $0) }
        }
        if let enabled = targetLayout {
            targets.addLayout(selection) {
                guard enabled.value, let list = selection.list else { return [] }
                if selection.isEager {
                    let origin = space?.peekValue ?? .zero
                    return items.value.compactMap { item in
                        guard let frame = item.space?.frame ?? item.geometry?.peekValue?.frame else { return nil }
                        return (item.id.lastExplicit, frame.offsetBy(dx: origin.x, dy: origin.y))
                    }
                }
                return list.ids.indices.compactMap { index in frame(at: index).map { (list.ids[index].lastExplicit, $0) } }
            }
        }
        subgraph.onDestroy { [weak targets] in
            targets?.removeResolver(selection)
            targets?.removeLayout(selection)
        }
        let preferences = PreferenceOutputs.combined(keys: preferenceKeys, subgraph: subgraph) {
            items.value.compactMap { $0.outputs.preferences.isEmpty ? nil : $0.outputs.preferences }
        }
        return _ViewOutputs(layout: computer, preferences: preferences)
    }
}
