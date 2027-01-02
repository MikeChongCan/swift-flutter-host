import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - ScrollView

public struct ScrollView<Content: View>: View {
    public var content: Content
    public var axes: Axis.Set
    public var showsIndicators: Bool

    public init(_ axes: Axis.Set = .vertical, @ViewBuilder content: () -> Content) {
        self.init(axes, showsIndicators: true, content: content)
    }

    public init(_ axes: Axis.Set = .vertical, showsIndicators: Bool = true, @ViewBuilder content: () -> Content) {
        self.axes = axes
        self.showsIndicators = showsIndicators
        self.content = content()
    }

    public var body: Never { primitiveBody(Self.self) }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let inputs = inputs.with(path: "ScrollView")
        let axes = Attribute<Axis.Set>(inputs.subgraph, isEqual: { $0 == $1 }) { view.attribute.value.axes }
        let geometry = inputs.geometry
        let phone = inputs.host.renderer.backend.interfaceFamily == .phone
        let supportsEdgeEffects = inputs.host.renderer.backend.supportsCompositing
        let safeInsets = Attribute<EdgeInsets>(inputs.subgraph, isEqual: { $0 == $1 }) {
            var edges = Edge.Set.all
            if phone {
                let scrolling = axes.value
                if !scrolling.contains(.vertical) { edges.subtract(.vertical) }
                if !scrolling.contains(.horizontal) { edges.subtract(.horizontal) }
            }
            return inputs.safeAreaExpansion(for: geometry.value, edges: edges)
        }
        let margins = Attribute<EdgeInsets>(inputs.subgraph, isEqual: { $0 == $1 }) {
            let env = inputs.environment.value
            let content = env.scrollConfiguration.contentMargins
            let physical = env.interfaceFamily == .phone ? content.physical(env.layoutDirection) : content
            return physical.adding(safeInsets.value)
        }
        let viewport = Attribute<ViewGeometry>(inputs.subgraph, isEqual: { $0 == $1 }) {
            geometry.value.expanded(by: safeInsets.value)
        }
        // Content lives in its own coordinate space (origin = top-left of the scrollable content).
        let contentGeometry = inputs.makeChildGeometry(label: "scroll content \(inputs.path)")
        let zero = inputs.constant(CGPoint.zero)
        // Scroll offset reported by the backend; requests come from ScrollViewReader.
        let offset = Attribute<CGPoint>(inputs.subgraph, value: .zero, isEqual: { $0 == $1 })
        let request = Attribute<ScrollRequest>(inputs.subgraph, value: ScrollRequest(id: 0, offset: nil), isEqual: { $0 == $1 })
        let environment = inputs.environment
        let refreshing = phone ? Attribute<Bool>(inputs.subgraph, value: false, isEqual: { $0 == $1 }) : nil
        let content = Attribute<RenderContent>(inputs.subgraph, isEqual: { $0 == $1 }) {
            let placed = contentGeometry.value
            let currentRequest = request.value
            let env = environment.value
            let configuration = env.scrollConfiguration
            let margins = margins.value
            let scrollAxes = axes.value
            var anchor = configuration.anchor(for: .initialOffset)
            if scrollAxes.contains(.horizontal), env.layoutDirection == .rightToLeft {
                let logical = anchor ?? .topLeading
                anchor = UnitPoint(x: 1 - logical.x, y: logical.y)
            }
            let insets = safeInsets.value
            let scrollEdges = env.scrollEdgeEffects.resolve(insets: insets, axes: scrollAxes, direction: env.layoutDirection,
                                                            color: (env.colorScheme == .dark ? Color.black : .white).resolve(in: env))
            if !supportsEdgeEffects, scrollEdges != nil { UnsupportedNotes.shared.add("scrollEdgeEffectStyle: requires Flutter rendering") }
            return .scrollView(ResolvedScrollView(
                axes: scrollAxes,
                contentSize: CGSize(width: placed.size.width + margins.trailing, height: placed.size.height + margins.bottom),
                contentOrigin: placed.origin,
                showsIndicators: view.attribute.value.showsIndicators,
                requestedOffset: currentRequest.offset,
                scrollRequestID: currentRequest.id,
                isScrollEnabled: !env.scrollDisabled,
                verticalIndicator: configuration.verticalIndicator,
                horizontalIndicator: configuration.horizontalIndicator,
                verticalBounce: configuration.verticalBounce,
                horizontalBounce: configuration.horizontalBounce,
                clipsContent: !configuration.clipDisabled,
                initialAnchor: anchor,
                flashCount: configuration.flashCount,
                snaps: configuration.targetBehavior != .none,
                canRefresh: phone && axes.value.contains(.vertical) && env.refresh != nil && env.isEnabled && !env.scrollDisabled,
                isRefreshing: refreshing?.value == true,
                refreshTitleHeight: phone && env.refresh != nil && env.phoneBarMode?.value == .large && safeInsets.value.top > 44
                    ? PhoneMetrics.Bar.largeTitleHeight(env.dynamicTypeSize) - PhoneMetrics.inlineBarGap : 0,
                animatesScrollRequest: currentRequest.animated,
                correctsScrollLayout: currentRequest.correctsLayout,
                dismissesKeyboard: configuration.dismissesKeyboard,
                indicatorInsets: insets,
                edgeEffects: supportsEdgeEffects ? scrollEdges : nil
            ))
        }
        var actions = RenderActions()
        let host = inputs.host
        let scrollNode = _RenderNodeRef()
        let targetsRef = _ScrollTargetsRef()
        actions.scrolled = { [weak host] point in
            scrollNode.node?.contentOffset = point
            host?.hoverTracker.contentScrolled()
            targetsRef.targets?.userMoved = true
            targetsRef.targets?.relinquishDestination()
            offset.setValue(point)
        }
        actions.newestScrollRequest = { request.peekValue?.id ?? 0 }
        if let refreshing {
            let running = LastValue<Task<Void, Never>>()
            actions.refresh = { [weak refreshing] in
                guard let refreshing, !refreshing.isDestroyed, refreshing.peekValue != true,
                      case .scrollView(let scroll) = scrollNode.node?.content, scroll.canRefresh,
                      let action = AnyAttribute.withoutDependencies({ environment.value.refresh }) else { return }
                refreshing.setValue(true)
                running.value = Task { @MainActor [weak refreshing] in
                    await action()
                    if let refreshing, !refreshing.isDestroyed { refreshing.setValue(false) }
                }
            }
            inputs.subgraph.onDestroy { running.value?.cancel() }
        }
        let scrollGeometry = Attribute<ScrollGeometry>(inputs.subgraph, isEqual: { $0 == $1 }) {
            ScrollGeometry(contentOffset: offset.value, contentSize: contentGeometry.value.size,
                           contentInsets: margins.value, containerSize: viewport.value.size)
        }
        let maxOffset = Attribute<CGPoint>(inputs.subgraph, isEqual: { $0 == $1 }) {
            let size = contentGeometry.value.size
            let margin = environment.value.interfaceFamily == .phone ? margins.value : EdgeInsets()
            let viewport = viewport.value.size
            return CGPoint(x: max(0, size.width + margin.horizontal - viewport.width),
                           y: max(0, size.height + margin.vertical - viewport.height))
        }
        let original = LastValue<CGPoint>()
        actions.scrollPhase = { phase in
            if phase == .tracking || (phase == .interacting && original.value == nil) {
                original.value = offset.peekValue
            }
            let (observers, scrollGeometry) = AnyAttribute.withoutDependencies {
                (environment.value.scrollPhaseObservers, scrollGeometry.value)
            }
            for observer in observers where observer.phase != phase {
                let old = observer.phase
                observer.phase = phase
                observer.action?(old, phase, ScrollPhaseChangeContext(geometry: scrollGeometry))
            }
        }
        func snap(_ point: CGPoint, velocity: CGVector) -> CGPoint? {
            AnyAttribute.withoutDependencies {
                let env = environment.value
                guard let behavior = env.scrollConfiguration.targetBehavior?.behavior else { return nil }
                let size = geometry.value.size
                let scrollAxes = axes.value
                let limit = maxOffset.value
                let start = original.value ?? offset.value
                let origin = ScrollTarget(rect: CGRect(origin: start, size: size))
                var context = ScrollTargetBehaviorContext(axes: scrollAxes, containerSize: size,
                    contentSize: contentGeometry.value.size, originalTarget: origin, velocity: velocity, environment: env)
                if behavior is ViewAlignedScrollTargetBehavior {
                    guard let targets = targetsRef.targets else { return nil }
                    let inset = safeInsets.value
                    context.frames = targets.layoutFrames.map {
                        $0.frame.offsetBy(dx: -inset.leading, dy: -inset.top)
                    }
                    guard !context.frames.isEmpty else { return nil }
                    context.compact = (scrollAxes.contains(.vertical) ? env.verticalSizeClass : env.horizontalSizeClass) == .compact
                }
                var projected = point
                if behavior.properties(context: .init(axes: scrollAxes, environment: env)).limitsScrolls {
                    // Limit the fling beyond the finger's release, not the drag itself.
                    let release = offset.value
                    if scrollAxes.contains(.horizontal) {
                        projected.x = min(release.x + size.width, max(release.x - size.width, projected.x))
                    }
                    if scrollAxes.contains(.vertical) {
                        projected.y = min(release.y + size.height, max(release.y - size.height, projected.y))
                    }
                }
                var target = ScrollTarget(rect: CGRect(origin: projected, size: size))
                behavior.updateTarget(&target, context: context)
                let anchor = target.anchor ?? .topLeading
                let x = target.rect.minX - (size.width - target.rect.width) * anchor.x
                let y = target.rect.minY - (size.height - target.rect.height) * anchor.y
                guard x.isFinite, y.isFinite else { return nil }
                return CGPoint(x: scrollAxes.contains(.horizontal) ? min(max(0, x), limit.x) : point.x,
                               y: scrollAxes.contains(.vertical) ? min(max(0, y), limit.y) : point.y)
            }
        }
        actions.scrollSnapTarget = { snap($0, velocity: .zero) }
        if phone {
            actions.settleScroll = { point, velocity in
                defer { original.value = nil }
                guard let target = snap(point, velocity: velocity) else { return }
                targetsRef.targets?.relinquishDestination()
                request.setValue(ScrollRequest(id: (request.peekValue?.id ?? 0) + 1, offset: target, animated: true))
            }
        }
        var viewportInputs = inputs
        viewportInputs.geometry = viewport
        let render = viewportInputs.makePlatformNode(content: content, actions: actions, childOrigin: zero)
        scrollNode.node = render.parent
        var contentInputs = inputs.child(geometry: contentGeometry, render: render)
        contentInputs.stackAxis = nil
        contentInputs.safeAreas = inputs.constant(SafeAreas())
        let scrollTransform = Attribute<CGPoint>(inputs.subgraph, isEqual: { $0 == $1 }) {
            let origin = viewport.value.origin
            let scrolled = offset.value
            return CGPoint(x: origin.x - scrolled.x, y: origin.y - scrolled.y)
        }
        let boundary = CoordinateSpaces(scrollTransform: scrollTransform, parent: inputs.coordinateSpaces)
        // `.scrollView`: the visible region (content point minus the content offset).
        let viewportSize = Attribute<CGSize>(inputs.subgraph, isEqual: { $0 == $1 }) { viewport.value.size }
        contentInputs.coordinateSpaces = CoordinateSpaces(name: AnyHashable(_ScrollViewCoordinateSpaceName()), origin: offset, size: viewportSize, parent: boundary)
        let visibleRect = Attribute<CGRect>(inputs.subgraph, isEqual: { $0 == $1 }) {
            let inset = safeInsets.value
            // The bar keeps its expanded layout reservation during collapse.
            // Mount the rows exposed at the top without moving the bottom edge.
            let revealed = phone && inset.top > 0 ? min(inset.top, environment.value[PhoneTitleOffset.self]?.value ?? 0) : 0
            var size = geometry.value.size
            size.height += revealed
            return CGRect(origin: CGPoint(x: offset.value.x + inset.leading, y: offset.value.y + inset.top - revealed),
                          size: size)
        }
        contentInputs.scrollViewport = visibleRect
        let targets = ScrollTargets(axes: AnyAttribute.withoutDependencies { axes.value })
        contentInputs.scrollTargets = targets
        contentInputs.targetLayout = nil
        contentInputs.insideTargetLayout = false
        targets.visibleRect = { visibleRect.value }
        contentInputs.spaceOrigin = nil
        func move(to proposed: CGPoint, refining: Bool) {
            let point = CGPoint(
                x: axes.value.contains(.horizontal) ? max(0, min(proposed.x, maxOffset.value.x)) : 0,
                y: axes.value.contains(.vertical) ? max(0, min(proposed.y, maxOffset.value.y)) : 0
            )
            if refining, let previous = offset.peekValue,
               abs(previous.x - point.x) < 0.0001, abs(previous.y - point.y) < 0.0001 {
                return
            }
            targetsRef.targets?.userMoved = false
            let current = request.peekValue ?? ScrollRequest(id: 0, offset: nil)
            request.setValue(ScrollRequest(id: current.id + 1, offset: point))
            offset.setValue(point)
        }
        targets.scrollToOffset = { proposed in
            AnyAttribute.withoutDependencies {
                targetsRef.targets?.relinquishDestination()
                move(to: proposed, refining: false)
            }
        }
        targets.correctLayoutOffset = { axis, delta in
            // At the leading edge, newly measured rows above a retained row must
            // stay visible. Preserve a row's screen position only after scrolling.
            guard let targets = targetsRef.targets, !targets.hasDestination,
                  !offset.isDestroyed, axes.value.contains(axis == .vertical ? .vertical : .horizontal),
                  let previous = offset.peekValue,
                  previous[axis] > 0 else { return }
            var point = previous
            point[axis] = max(0, previous[axis] + delta)
            let current = request.peekValue ?? ScrollRequest(id: 0, offset: nil)
            request.setValue(ScrollRequest(id: current.id + 1, offset: point, correctsLayout: true))
            scrollNode.node?.contentOffset = point
            offset.setValue(point)
        }
        targets.scroll = { target, anchor, refining in
            AnyAttribute.withoutDependencies {
                let viewport = geometry.value.size
                let inset = safeInsets.value
                let unit = anchor ?? .top
                let point = CGPoint(
                    x: target.minX - inset.leading - (viewport.width - target.width) * unit.x,
                    y: target.minY - inset.top - (viewport.height - target.height) * unit.y
                )
                move(to: point, refining: refining)
            }
        }
        targetsRef.targets = targets
        var previousLimit: CGPoint?
        maxOffset.onChange = { [unowned host] limit in
            defer { previousLimit = limit }
            guard let old = previousLimit, targetsRef.targets?.hasDestination != true,
                  let previous = offset.peekValue else { return }
            let env = environment.value
            guard let anchor = env.scrollConfiguration.anchor(for: .sizeChanges),
                  inputs.transaction.scrollContentOffsetAdjustmentBehavior != .disabled else { return }
            // Keep an already anchored edge (or center) attached as the view resizes.
            // Never pull a reader away from a different place in the transcript.
            let x = env.layoutDirection == .rightToLeft ? 1 - anchor.x : anchor.x
            var proposed = previous
            if axes.value.contains(.horizontal), abs(previous.x - old.x * x) < 0.5 {
                proposed.x = limit.x * x
            }
            if axes.value.contains(.vertical), abs(previous.y - old.y * anchor.y) < 0.5 {
                proposed.y = limit.y * anchor.y
            }
            guard proposed != previous else { return }
            let sequence = request.peekValue?.id
            host.enqueueAfterUpdate {
                guard targetsRef.targets?.hasDestination != true, !offset.isDestroyed,
                      offset.peekValue == previous, request.peekValue?.id == sequence,
                      maxOffset.peekValue == limit else { return }
                move(to: proposed, refining: true)
            }
        }
        maxOffset.isEager = true
        if let box = AnyAttribute.withoutDependencies({ environment.value.scrollProxyBox }) {
            box.register(targets)
        }
        let isHorizontal = AnyAttribute.withoutDependencies { axes.value } == .horizontal
        let list = Content._makeViewList(view: view.project(inputs) { $0.content }, inputs: contentInputs.listInputs)
        let contentOutputs = isHorizontal
            ? contentInputs.makeUnary(list: list.list, layout: _HStackLayout())
            : contentInputs.makeUnary(list: list.list)
        let contentLayout = contentOutputs.layout
        let tracer = inputs.tracer
        let path = inputs.path
        contentGeometry.setRule {
            let viewport = viewport.value.size
            let scrollAxes = axes.value
            let margins = margins.value
            let proposal = ProposedViewSize(
                width: scrollAxes.contains(.horizontal) ? nil : max(0, viewport.width - margins.horizontal),
                height: scrollAxes.contains(.vertical) ? nil : max(0, viewport.height - margins.vertical)
            )
            let size = contentLayout.value.sizeThatFits(proposal)
            tracer.record(.placement, path)
            let env = environment.value
            let alignment = env.scrollConfiguration.anchor(for: .alignment) ?? .topLeading
            let fraction = env.layoutDirection == .rightToLeft ? 1 - alignment.x : alignment.x
            let freeWidth = viewport.width - margins.horizontal - size.width
            let freeHeight = viewport.height - margins.vertical - size.height
            let x = margins.leading + (scrollAxes.contains(.horizontal) ? max(0, freeWidth) * fraction : freeWidth / 2)
            let y = margins.top + (scrollAxes.contains(.vertical) ? max(0, freeHeight) * alignment.y : freeHeight / 2)
            return ViewGeometry(origin: CGPoint(x: x, y: y), size: size, proposal: proposal)
        }
        let layout = inputs.makeLayoutAttribute {
            ScrollViewComputer(axes: axes.value, margins: environment.value.scrollConfiguration.contentMargins, path: path, tracer: tracer, content: contentLayout.value)
        }
        // onScrollGeometryChange: observers get the live geometry after each update.
        scrollGeometry.onChange = { [weak targets, unowned host] scrollGeometry in
            let (observers, visibilityObservers) = AnyAttribute.withoutDependencies {
                (environment.value.scrollGeometryObservers, environment.value.scrollTargetVisibilityObservers)
            }
            if !observers.isEmpty {
                host.enqueueAfterUpdate { [weak visibleRect] in
                    guard let visibleRect, !visibleRect.isDestroyed else { return }
                    for observer in observers { observer.update(scrollGeometry) }
                }
            }
            if !visibilityObservers.isEmpty, let targets {
                host.enqueueAfterUpdate { [weak visibleRect] in
                    guard let visibleRect, !visibleRect.isDestroyed else { return }
                    let viewport = visibleRect.value
                    let frames = targets.layoutFrames.compactMap { target in target.id.map { ($0, target.frame) } }
                        .sorted { ($0.1.minY, $0.1.minX) < ($1.1.minY, $1.1.minX) }
                    for observer in visibilityObservers {
                        let visible = frames.filter { visibleFraction(of: $0.1, in: viewport) >= observer.threshold }.map(\.0)
                        guard visible != observer.last else { continue }
                        observer.last = visible
                        observer.update?(visible)
                    }
                }
            }
        }
        scrollGeometry.isEager = AnyAttribute.withoutDependencies {
            !environment.value.scrollGeometryObservers.isEmpty || !environment.value.scrollTargetVisibilityObservers.isEmpty
        }
        var preferences = contentOutputs.preferences
        if inputs.requests(ScrollOffsetKey.self) {
            // A horizontal pager leaves title collapse to the vertical scroller inside it.
            let nested = phone ? preferences.attribute(for: ScrollOffsetKey.self, in: inputs.subgraph) : nil
            preferences[ScrollOffsetKey.self] = Attribute<ScrollOffsetSource?>(inputs.subgraph, isEqual: { $0 == $1 }) {
                guard axes.value.contains(.vertical) else { return nested?.value }
                return ScrollOffsetSource(offset: offset, refreshing: refreshing)
            }
        }
        return _ViewOutputs(layout: layout, preferences: preferences)
    }
}

@MainActor final class _ScrollTargetsRef { weak var targets: ScrollTargets? }
@MainActor final class _RenderNodeRef { weak var node: RenderNode? }

/// Scroll views are flexible along their scrolling axes and take their content's size on the
/// other axis (measured on macOS SwiftUI). Content changes affect the parent only when they change
/// an answer the parent already got, so growth along the scrolling axis stays isolated.
final class ScrollViewComputer: LayoutComputer {
    let axes: Axis.Set
    let margins: EdgeInsets
    private(set) var content: LayoutComputer

    init(axes: Axis.Set, margins: EdgeInsets = EdgeInsets(), path: ViewPath, tracer: UpdateTracer, content: LayoutComputer) {
        self.axes = axes
        self.margins = margins
        self.content = content
        super.init(path: path, tracer: tracer)
    }

    override func computeSize(_ proposal: ProposedViewSize) -> CGSize {
        let fitted = content.sizeThatFits(ProposedViewSize(
            width: axes.contains(.horizontal) ? nil : proposal.width.map { max(0, $0 - margins.horizontal) },
            height: axes.contains(.vertical) ? nil : proposal.height.map { max(0, $0 - margins.vertical) }
        ))
        return CGSize(
            width: axes.contains(.horizontal) ? proposal.width ?? fitted.width + margins.horizontal : fitted.width + margins.horizontal,
            height: axes.contains(.vertical) ? proposal.height ?? fitted.height + margins.vertical : fitted.height + margins.vertical
        )
    }

    override func isEquivalent(to other: LayoutComputer) -> Bool {
        guard let other = other as? ScrollViewComputer, other.axes == axes, other.margins == margins else { return false }
        for (proposal, size) in other.answeredSizes where sizeThatFits(proposal) != size { return false }
        // The previous computer stays in place; let it measure the current content from now on.
        other.content = content
        return true
    }
}

// MARK: - GeometryReader

public struct GeometryProxy {
    let geometry: ViewGeometry
    var spaces: CoordinateSpaces?

    public let safeAreaInsets: EdgeInsets
    let resolvedCornerInsets: RectangleCornerInsets?
    let reportsMissingCornerInsets: Bool

    init(geometry: ViewGeometry, spaces: CoordinateSpaces? = nil, safeAreaInsets: EdgeInsets = EdgeInsets(),
         cornerInsets: RectangleCornerInsets? = nil, reportsMissingCornerInsets: Bool = false) {
        self.geometry = geometry
        self.spaces = spaces
        self.safeAreaInsets = safeAreaInsets
        resolvedCornerInsets = cornerInsets
        self.reportsMissingCornerInsets = reportsMissingCornerInsets
    }

    public var size: CGSize { geometry.size }

    public var containerCornerInsets: RectangleCornerInsets {
        if let resolvedCornerInsets { return resolvedCornerInsets }
        if reportsMissingCornerInsets { UnsupportedNotes.shared.add("GeometryProxy.containerCornerInsets: system corner insets are unavailable") }
        return RectangleCornerInsets()
    }

    /// The bounds of a named coordinate space (`.scrollView`: the scroll view's visible region) in
    /// this view's local coordinates; nil when no such space encloses the view.
    /// Nonisolated as Apple's (value types' helpers read it); geometry is read on the main thread.
    public nonisolated func bounds(of coordinateSpace: NamedCoordinateSpace) -> CGRect? {
        nonisolated(unsafe) let proxy = self
        return _onMainActor { proxy._bounds(of: coordinateSpace) }
    }

    @MainActor
    private func _bounds(of coordinateSpace: NamedCoordinateSpace) -> CGRect? {
        guard let bounds = spaces?.bounds(of: coordinateSpace.name) else { return nil }
        return bounds.offsetBy(dx: -geometry.origin.x, dy: -geometry.origin.y)
    }

    public nonisolated func frame(in coordinateSpace: some CoordinateSpaceProtocol) -> CGRect {
        frame(in: coordinateSpace.coordinateSpace)
    }

    @_disfavoredOverload
    public nonisolated func frame(in coordinateSpace: CoordinateSpace) -> CGRect {
        nonisolated(unsafe) let proxy = self
        return _onMainActor { proxy._frame(in: coordinateSpace) }
    }

    @MainActor
    private func _frame(in coordinateSpace: CoordinateSpace) -> CGRect {
        switch coordinateSpace {
        case .local: return CGRect(origin: .zero, size: geometry.size)
        case .global:
            let offset = spaces?.globalOffset() ?? .zero
            return geometry.frame.offsetBy(dx: offset.x, dy: offset.y)
        case .named(let name):
            // Unknown names behave like the global space (as in SwiftUI).
            let offset = spaces?.offset(to: name) ?? spaces?.globalOffset() ?? .zero
            return geometry.frame.offsetBy(dx: offset.x, dy: offset.y)
        }
    }

}

extension GeometryProxy: Equatable {
    public static func == (lhs: GeometryProxy, rhs: GeometryProxy) -> Bool {
        lhs.geometry == rhs.geometry && lhs.safeAreaInsets == rhs.safeAreaInsets
            && lhs.resolvedCornerInsets == rhs.resolvedCornerInsets && lhs.reportsMissingCornerInsets == rhs.reportsMissingCornerInsets
    }
}

public enum CoordinateSpace: Hashable, @unchecked Sendable {
    case global, local
    case named(AnyHashable)

    public var isGlobal: Bool { self == .global }
    public var isLocal: Bool { self == .local }
}

/// A coordinate space for geometry and gestures (`.local`, `.global`, `.named(_:)`).
public protocol CoordinateSpaceProtocol {
    var coordinateSpace: CoordinateSpace { get }
}

public struct LocalCoordinateSpace: CoordinateSpaceProtocol {
    public init() {}
    public var coordinateSpace: CoordinateSpace { .local }
}

public struct GlobalCoordinateSpace: CoordinateSpaceProtocol {
    public init() {}
    public var coordinateSpace: CoordinateSpace { .global }
}

extension NamedCoordinateSpace: CoordinateSpaceProtocol {
    public var coordinateSpace: CoordinateSpace { .named(name) }
}

extension CoordinateSpaceProtocol where Self == LocalCoordinateSpace {
    public static var local: LocalCoordinateSpace { LocalCoordinateSpace() }
}

extension CoordinateSpaceProtocol where Self == GlobalCoordinateSpace {
    public static var global: GlobalCoordinateSpace { GlobalCoordinateSpace() }
}

extension CoordinateSpaceProtocol where Self == NamedCoordinateSpace {
    public static func named(_ name: some Hashable) -> NamedCoordinateSpace { NamedCoordinateSpace(name: AnyHashable(name)) }
    /// The coordinate space of the nearest enclosing scroll view's content.
    public static var scrollView: NamedCoordinateSpace { NamedCoordinateSpace(name: AnyHashable(_ScrollViewCoordinateSpaceName())) }
    public static func scrollView(axis: Axis) -> NamedCoordinateSpace { scrollView }
}

struct _ScrollViewCoordinateSpaceName: Hashable {}

/// Whether a GeometryReader's content is still being built (its proxy is empty until then).
final class GeometryReaderBuildState {
    var isBuilding = true
}

public struct GeometryReader<Content: View>: View {
    public var content: (GeometryProxy) -> Content

    public init(@ViewBuilder content: @escaping (GeometryProxy) -> Content) {
        self.content = content
    }

    public var body: Never { primitiveBody(Self.self) }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let inputs = inputs.with(path: "GeometryReader")
        let geometry = inputs.geometry
        // The content can be evaluated while the view graph is still being built (a descendant
        // reading static information, such as a scroll view's axes or environment), before the parent
        // has bound this reader's geometry: placing it then would build the parent's layout from the
        // children still being made (an attribute cycle). Until the content is built the proxy is
        // empty; it is invalidated then, so the content reads the placed geometry.
        let building = GeometryReaderBuildState()
        let proxy = Attribute<GeometryProxy>(inputs.subgraph, isEqual: { $0 == $1 }) {
            guard !building.isBuilding, let placed = geometry.valueIfPresent else {
                return GeometryProxy(geometry: ViewGeometry(origin: .zero, size: .zero, proposal: .unspecified), spaces: inputs.coordinateSpaces)
            }
            return inputs.geometryProxy(for: placed)
        }
        let contentView = Attribute<Content>(inputs.subgraph)
        contentView.setRule { [unowned contentView] in
            let reader = view.attribute.value
            let currentProxy = proxy.value
            return observingChanges(invalidating: contentView) { reader.content(currentProxy) }
        }
        let contentGeometry = inputs.makeChildGeometry()
        var contentInputs = inputs.child(geometry: contentGeometry)
        contentInputs.stackAxis = nil
        let list = Content._makeViewList(view: _GraphValue(contentView), inputs: contentInputs.listInputs)
        let contentOutputs = contentInputs.makeUnary(list: list.list, layout: _ZStackLayout(alignment: .topLeading))
        building.isBuilding = false
        proxy.invalidate()
        let contentLayout = contentOutputs.layout
        contentGeometry.setRule {
            let placed = geometry.value
            let size = contentLayout.value.sizeThatFits(ProposedViewSize(placed.size))
            return ViewGeometry(origin: placed.origin, size: size, proposal: ProposedViewSize(placed.size))
        }
        let tracer = inputs.tracer
        let path = inputs.path
        // Layout boundary: the reader takes the proposed size whatever its content does.
        return _ViewOutputs(layout: inputs.makeLayoutAttribute { FlexibleLayoutComputer(path: path, tracer: tracer) }, preferences: contentOutputs.preferences)
    }
}
