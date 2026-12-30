import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

extension EdgeInsets {
    /// Use leading and trailing as left and right for frame arithmetic.
    func physical(_ direction: LayoutDirection) -> EdgeInsets {
        guard direction == .rightToLeft else { return self }
        return EdgeInsets(top: top, leading: trailing, bottom: bottom, trailing: leading)
    }

    subscript(edge: Edge) -> CGFloat {
        get {
            switch edge {
            case .top: return top
            case .bottom: return bottom
            case .leading: return leading
            case .trailing: return trailing
            }
        }
        set {
            switch edge {
            case .top: top = newValue
            case .bottom: bottom = newValue
            case .leading: leading = newValue
            case .trailing: trailing = newValue
            }
        }
    }

    func adding(_ other: EdgeInsets) -> EdgeInsets {
        EdgeInsets(top: top + other.top, leading: leading + other.leading,
                   bottom: bottom + other.bottom, trailing: trailing + other.trailing)
    }
}

extension ProposedViewSize {
    func inset(by insets: EdgeInsets) -> ProposedViewSize {
        ProposedViewSize(width: width.map { max(0, $0 - insets.horizontal) },
                         height: height.map { max(0, $0 - insets.vertical) })
    }
}

extension ViewGeometry {
    func expanded(by insets: EdgeInsets) -> ViewGeometry {
        guard insets != EdgeInsets() else { return self }
        let size = CGSize(width: size.width + insets.horizontal, height: size.height + insets.vertical)
        return ViewGeometry(origin: CGPoint(x: origin.x - insets.leading, y: origin.y - insets.top),
                            size: size, proposal: ProposedViewSize(size))
    }
}

/// Distances from the edges of the host. System bars and the keyboard overlap.
/// Modifiers reserve space inside the remaining rectangle.
struct SafeAreas: Equatable {
    var container = EdgeInsets()
    var keyboard = EdgeInsets()
    var reserved = EdgeInsets()
    /// A modifier in the middle of a stack reserves space relative to its own edges.
    var origin = EdgeInsets()

    var combined: EdgeInsets {
        EdgeInsets(top: max(container.top, keyboard.top),
                   leading: max(container.leading, keyboard.leading),
                   bottom: max(container.bottom, keyboard.bottom),
                   trailing: max(container.trailing, keyboard.trailing)).adding(reserved)
    }

    func ignoring(_ regions: SafeAreaRegions, edges: Edge.Set) -> SafeAreas {
        var result = self
        for edge in Edge.allCases where edges.contains(Edge.Set(edge)) {
            if regions.contains(.container) {
                result.container[edge] = 0
                result.reserved[edge] = 0
            }
            if regions.contains(.keyboard) { result.keyboard[edge] = 0 }
        }
        return result
    }
}

extension _ViewInputs {
    private func distances(for placed: ViewGeometry) -> (EdgeInsets, CGFloat) {
        let size = host.hostProposal
        let offset = coordinateSpaces?.globalOffset() ?? .zero
        let frame = placed.frame.offsetBy(dx: offset.x, dy: offset.y)
        let distances = EdgeInsets(top: frame.minY, leading: frame.minX,
                                   bottom: (size.height ?? frame.maxY) - frame.maxY,
                                   trailing: (size.width ?? frame.maxX) - frame.maxX)
        // Subtracting the placed frame from the host loses precision at
        // the scale of the host dimensions, not the much smaller insets.
        let tolerance = host.renderer.backend.interfaceFamily == .phone
            ? 4 * max((size.height ?? frame.maxY).ulp, (size.width ?? frame.maxX).ulp) : 0
        return (distances.physical(host.hostLayoutDirection), tolerance)
    }

    func reserving(_ insets: EdgeInsets) -> SafeAreas {
        var result = safeAreas.value
        guard insets != EdgeInsets() else { return result }
        let (distances, tolerance) = distances(for: geometry.value)
        let current = result.combined
        let values = insets.physical(environment.value.layoutDirection).physical(host.hostLayoutDirection)
        for edge in Edge.allCases where values[edge] != 0 {
            if distances[edge] > result.origin[edge] + current[edge] + tolerance {
                result.origin[edge] = distances[edge]
                result.container[edge] = 0
                result.keyboard[edge] = 0
                result.reserved[edge] = 0
            }
            result.reserved[edge] += values[edge]
        }
        return result
    }

    func ignoring(_ regions: SafeAreaRegions, edges: Edge.Set) -> SafeAreas {
        var hostEdges = edges
        if environment.value.layoutDirection != host.hostLayoutDirection {
            hostEdges.subtract(.horizontal)
            if edges.contains(.leading) { hostEdges.insert(.trailing) }
            if edges.contains(.trailing) { hostEdges.insert(.leading) }
        }
        return safeAreas.value.ignoring(regions, edges: hostEdges)
    }

    func geometryProxy(for placed: ViewGeometry) -> GeometryProxy {
        let env = environment.value
        let direction = env.layoutDirection
        let insets = safeAreaExpansion(for: placed).physical(direction)
        let cornerInsets = env._containerShape?.roundedGeometry()?.cornerInsets(for: globalLayoutFrame(placed, spaces: coordinateSpaces), direction: direction)
        return GeometryProxy(geometry: placed, spaces: coordinateSpaces, safeAreaInsets: insets, cornerInsets: cornerInsets,
                             reportsMissingCornerInsets: true)
    }

    /// An edge belongs to a view only if the frame reaches the corresponding safe boundary.
    /// A frame inside an exclusion can only expand by the distance still left to the host edge.
    func safeAreaExpansion(for placed: ViewGeometry, ignoring regions: SafeAreaRegions = .all,
                           edges: Edge.Set = .all) -> EdgeInsets {
        let areas = safeAreas.value
        let before = areas.combined
        guard before != EdgeInsets() else { return EdgeInsets() }
        let after = ignoring(regions, edges: edges).combined
        let (distances, tolerance) = distances(for: placed)
        var expansion = EdgeInsets()
        for edge in Edge.allCases {
            let distance = distances[edge] - areas.origin[edge]
            if distance <= before[edge] + tolerance {
                expansion[edge] = max(0, min(distance, before[edge]) - after[edge])
            }
        }
        return expansion.physical(host.hostLayoutDirection)
    }
}

/// Layout is measured in the safe rectangle. Only placement can tell which of its
/// edges this view touches, so expand there without affecting siblings' measurements.
struct _IgnoreSafeArea: ViewModifier {
    let regions: SafeAreaRegions
    let edges: Edge.Set
    let name: String
    var alignment: Alignment? = nil
    typealias Body = Never

    private var unsupported: _UnsupportedModifier {
        _UnsupportedModifier(name: edges.isEmpty || regions.isEmpty ? nil : name)
    }

    static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
                              body: @escaping @MainActor (_ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        let phone = AnyAttribute.withoutDependencies { inputs.environment.value.interfaceFamily == .phone }
        if !phone {
            let report = modifier.project(inputs.subgraph) { $0.unsupported }
            return _UnsupportedModifier._makeViewList(modifier: report, inputs: inputs, body: body)
        }
        return _ViewListOutputs(list: applyToEach(of: body(inputs).list, modifier: modifier, inputs: inputs))
    }

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
                          body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let phone = AnyAttribute.withoutDependencies { inputs.environment.value.interfaceFamily == .phone }
        guard phone else {
            let report = modifier.project(inputs.subgraph) { $0.unsupported }
            return _UnsupportedModifier._makeView(modifier: report, inputs: inputs, body: body)
        }
        let geometry = inputs.makeChildGeometry()
        var child = inputs.child(geometry: geometry)
        child.safeAreas = Attribute<SafeAreas>(inputs.subgraph, isEqual: { $0 == $1 }) {
            let value = modifier.value
            return inputs.ignoring(value.regions, edges: value.edges)
        }
        let outputs = body(child)
        geometry.setRule {
            let placed = inputs.geometry.value
            let value = modifier.value
            let expansion = inputs.safeAreaExpansion(for: placed, ignoring: value.regions, edges: value.edges)
            guard expansion != EdgeInsets() else { return placed }
            // A fixed child of GeometryReader can already include the safe insets.
            // Move it to the ignored edge, but don't grow its alignment rectangle
            // beyond the host and center the child half an inset off screen.
            var expanded = placed.expanded(by: expansion)
            let host = inputs.host.hostProposal
            if let width = host.width {
                expanded.size.width = min(expanded.size.width, max(placed.size.width, width))
            }
            if let height = host.height {
                expanded.size.height = min(expanded.size.height, max(placed.size.height, height))
            }
            expanded.proposal = ProposedViewSize(expanded.size)
            let size = outputs.layout.value.sizeThatFits(expanded.proposal)
            return expanded.aligning(childSize: size, child: outputs.layout.value,
                                     container: ViewDimensions(size: expanded.size), alignment: value.alignment ?? .center,
                                     proposal: expanded.proposal)
        }
        return outputs
    }
}

/// Keep the layout reservation and the insets offered to descendants in sync.
/// In particular, a scroll view can fill the reservation with its viewport and
/// then consume it as a content margin.
struct _SafeAreaPadding: ViewModifier {
    let insets: EdgeInsets
    typealias Body = Never

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
                          body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let phone = AnyAttribute.withoutDependencies { inputs.environment.value.interfaceFamily == .phone }
        if !phone {
            let padding = modifier.project(inputs) { _PaddingLayout(edges: .all, insets: $0.insets) }
            return _PaddingLayout._makeView(modifier: padding, inputs: inputs, body: body)
        }
        return inputs.makeUnaryLayout(component: "safeAreaPadding", body: { child in
            var child = child
            child.safeAreas = Attribute<SafeAreas>(inputs.subgraph, isEqual: { $0 == $1 }) {
                inputs.reserving(modifier.value.insets)
            }
            return body(child)
        }) { layout, path in
            let physical = modifier.value.insets.physical(inputs.environment.value.layoutDirection)
            return PaddingComputer(insets: physical, child: layout, path: path, tracer: inputs.tracer)
        }
    }
}

struct _SafeAreaInset<Inset: View>: ViewModifier {
    let edge: Edge
    let alignment: Alignment
    let spacing: CGFloat
    let inset: Inset
    @Environment(\.interfaceFamily) var family

    @ViewBuilder func body(content: Content) -> some View {
        if family == .phone {
            content.modifier(_SafeAreaInsetLayout(edge: edge, alignment: alignment, spacing: spacing, inset: inset))
        } else if edge == .top || edge == .bottom {
            VStack(alignment: alignment.horizontal, spacing: spacing) {
                if edge == .top { inset }
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
                if edge == .bottom { inset }
            }
        } else {
            HStack(alignment: alignment.vertical, spacing: spacing) {
                if edge == .leading { inset }
                content.frame(maxWidth: .infinity, maxHeight: .infinity)
                if edge == .trailing { inset }
            }
        }
    }
}

struct _SafeAreaInsetLayout<Inset: View>: ViewModifier {
    let edge: Edge
    let alignment: Alignment
    let spacing: CGFloat
    let inset: Inset
    typealias Body = Never

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
                          body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let primaryGeometry = inputs.makeChildGeometry()
        var primaryInputs = inputs.child(geometry: primaryGeometry)
        let areas = Attribute<SafeAreas>(inputs.subgraph, isEqual: { $0 == $1 })
        primaryInputs.safeAreas = areas
        let primary = body(primaryInputs)

        // The inset draws above the primary view, whose scroll viewport may extend beneath it.
        let insetGeometry = inputs.makeChildGeometry()
        var insetInputs = inputs.child(geometry: insetGeometry, path: "safeAreaInset")
        insetInputs.stackAxis = nil
        let inset = Inset._makeView(view: modifier.project(inputs) { $0.inset }, inputs: insetInputs)
        let layout = inputs.makeLayoutAttribute { [child = primary.layout, bar = inset.layout] in
            let value = modifier.value
            return SafeAreaInsetComputer(child: child.value, inset: bar.value,
                                         edge: value.edge, alignment: value.alignment, spacing: value.spacing,
                                         direction: inputs.environment.value.layoutDirection,
                                         path: inputs.path, tracer: inputs.tracer)
        }
        let placement = Attribute<SafeAreaPlacement>(inputs.subgraph, isEqual: { $0 == $1 }) {
            let computer = layout.value as! SafeAreaInsetComputer
            return computer.placement(in: inputs.geometry.value)
        }
        primaryGeometry.setRule { placement.value.primary }
        insetGeometry.setRule { placement.value.inset }
        areas.setRule {
            inputs.reserving(placement.value.reservation)
        }
        let preferences = PreferenceOutputs.combine([primary.preferences, inset.preferences],
                                                    keys: inputs.preferenceKeys, subgraph: inputs.subgraph)
        return _ViewOutputs(layout: layout, preferences: preferences)
    }
}

private struct SafeAreaPlacement: Equatable {
    let primary: ViewGeometry
    let inset: ViewGeometry
    let reservation: EdgeInsets
}

private final class SafeAreaInsetComputer: UnaryLayoutComputer {
    private let inset: LayoutComputer
    private let edge: Edge
    private let alignment: Alignment
    private let gap: CGFloat
    private let direction: LayoutDirection
    private var axis: Axis { edge == .top || edge == .bottom ? .vertical : .horizontal }

    init(child: LayoutComputer, inset: LayoutComputer, edge: Edge, alignment: Alignment,
         spacing: CGFloat, direction: LayoutDirection, path: ViewPath, tracer: UpdateTracer) {
        self.inset = inset
        self.edge = edge
        self.alignment = alignment
        self.gap = spacing
        self.direction = direction
        super.init(child: child, path: path, tracer: tracer)
    }

    private func measure(_ proposal: ProposedViewSize) -> (size: CGSize, reservation: EdgeInsets) {
        let size = inset.sizeThatFits(proposal)
        var reservation = EdgeInsets()
        reservation[edge] = size[axis] + gap
        return (size, reservation)
    }

    override func computeSize(_ proposal: ProposedViewSize) -> CGSize {
        let (bar, reservation) = measure(proposal)
        let primary = child.sizeThatFits(proposal.inset(by: reservation))
        var result = primary
        result[axis] += reservation[edge]
        result[axis.other] = max(primary[axis.other], bar[axis.other])
        return proposal.replacingUnspecifiedDimensions(by: result)
    }

    func placement(in geometry: ViewGeometry) -> SafeAreaPlacement {
        let proposal = ProposedViewSize(geometry.size)
        let (bar, reservation) = measure(proposal)
        let physical = reservation.physical(direction)
        let available = ViewGeometry(
            origin: CGPoint(x: geometry.origin.x + physical.leading, y: geometry.origin.y + physical.top),
            size: proposal.inset(by: physical).replacingUnspecifiedDimensions(),
            proposal: geometry.proposal.inset(by: physical)
        )
        let primary = available.aligning(childSize: child.sizeThatFits(available.proposal), child: child,
                                         container: ViewDimensions(size: available.size), alignment: .center,
                                         proposal: available.proposal)
        var alignment = alignment
        if direction == .rightToLeft {
            if alignment.horizontal == .leading { alignment.horizontal = .trailing }
            else if alignment.horizontal == .trailing { alignment.horizontal = .leading }
        }
        let placed = geometry.aligning(childSize: bar, child: inset, container: ViewDimensions(size: geometry.size),
                                       alignment: alignment, proposal: proposal)
        return SafeAreaPlacement(primary: primary, inset: placed, reservation: reservation)
    }
}
