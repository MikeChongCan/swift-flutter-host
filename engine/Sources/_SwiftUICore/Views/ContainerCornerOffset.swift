import Foundation

public struct RectangleCornerInsets: Hashable, Sendable {
    public var topLeading, topTrailing, bottomLeading, bottomTrailing: CGSize

    public init() { self.init(topLeading: .zero, topTrailing: .zero, bottomLeading: .zero, bottomTrailing: .zero) }

    public init(topLeading: CGSize, topTrailing: CGSize, bottomLeading: CGSize, bottomTrailing: CGSize) {
        (self.topLeading, self.topTrailing) = (topLeading, topTrailing)
        (self.bottomLeading, self.bottomTrailing) = (bottomLeading, bottomTrailing)
    }

    public func hash(into hasher: inout Hasher) {
        for size in [topLeading, topTrailing, bottomLeading, bottomTrailing] {
            hasher.combine(size.width)
            hasher.combine(size.height)
        }
    }

    func edges(_ edges: Edge.Set) -> EdgeInsets {
        EdgeInsets(top: edges.contains(.top) ? max(topLeading.height, topTrailing.height) : 0,
                   leading: edges.contains(.leading) ? max(topLeading.width, bottomLeading.width) : 0,
                   bottom: edges.contains(.bottom) ? max(bottomLeading.height, bottomTrailing.height) : 0,
                   trailing: edges.contains(.trailing) ? max(topTrailing.width, bottomTrailing.width) : 0)
    }
}

extension EdgeInsets {
    public func inset(by corners: RectangleCornerInsets, edges: Edge.Set = .all) -> EdgeInsets {
        adding(corners.edges(edges))
    }
}

extension RoundedContainerGeometry {
    func cornerInsets(for view: CGRect, direction: LayoutDirection) -> RectangleCornerInsets {
        guard !view.isEmpty, frame.intersects(view) else { return RectangleCornerInsets() }
        let left = view.minX - frame.minX, right = frame.maxX - view.maxX
        let top = view.minY - frame.minY, bottom = frame.maxY - view.maxY
        let leading = direction == .rightToLeft ? right : left, trailing = direction == .rightToLeft ? left : right
        let limit = max(0, min(frame.width, frame.height) / 2)
        func overlap(_ corner: Edge.Corner, _ x: CGFloat, _ y: CGFloat) -> CGSize {
            let parentCorner = self.direction == direction ? corner : corner.oppositeSide
            let radius = min(limit, max(0, corners[parentCorner].radius))
            guard radius > 0, x < radius, y < radius else { return .zero }
            // At the closest edge of the view, solve the quarter-circle for
            // the clearance along the other axis. Both values are in points.
            func shoulder(_ offset: CGFloat) -> CGFloat {
                let remaining = radius - max(0, offset)
                return radius - sqrt(max(0, radius * radius - remaining * remaining))
            }
            return CGSize(width: max(0, shoulder(y) - x), height: max(0, shoulder(x) - y))
        }
        return RectangleCornerInsets(topLeading: overlap(.topLeading, leading, top), topTrailing: overlap(.topTrailing, trailing, top),
                                     bottomLeading: overlap(.bottomLeading, leading, bottom), bottomTrailing: overlap(.bottomTrailing, trailing, bottom))
    }
}

@MainActor
func globalLayoutFrame(_ placement: ViewGeometry, spaces: CoordinateSpaces?) -> CGRect {
    let offset = spaces?.globalOffset() ?? .zero
    return placement.frame.offsetBy(dx: offset.x, dy: offset.y)
}

private struct ContainerCornerOffset: ViewModifier {
    typealias Body = Never
    let edges: Edge.Set
    let sizeToFit: Bool

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
                         body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let inputs = inputs.with(path: "containerCornerOffset")
        let parent = inputs.geometry, environment = inputs.environment, spaces = inputs.coordinateSpaces
        let backend = inputs.host.renderer.backend, path = inputs.path
        let child = inputs.makeChildGeometry()
        let outputs = body(inputs.child(geometry: child))
        let layout = outputs.layout
        child.setRule {
            let placement = parent.value
            let value = modifier.value
            guard !value.edges.isEmpty else { return placement }
            let env = environment.value
            guard let container = env._containerShape?.roundedGeometry() else {
                backend.reportUnsupported("containerCornerOffset: system corner insets are unavailable", path: path)
                return placement
            }
            let direction = env.layoutDirection
            let insets = container.cornerInsets(for: globalLayoutFrame(placement, spaces: spaces), direction: direction)
                .edges(value.edges).physical(direction)
            guard insets != EdgeInsets() else { return placement }
            var result = placement
            if value.sizeToFit {
                let available = CGSize(width: max(0, placement.size.width - insets.horizontal), height: max(0, placement.size.height - insets.vertical))
                result.proposal = ProposedViewSize(available)
                result.size = layout.value.sizeThatFits(result.proposal)
                result.origin.x += insets.leading >= insets.trailing ? insets.leading : placement.size.width - result.size.width - insets.trailing
                result.origin.y += insets.top >= insets.bottom ? insets.top : placement.size.height - result.size.height - insets.bottom
            } else {
                result.origin.x += insets.leading >= insets.trailing ? insets.leading : -insets.trailing
                result.origin.y += insets.top >= insets.bottom ? insets.top : -insets.bottom
            }
            return result
        }
        return outputs
    }
}

extension View {
    public func containerCornerOffset(_ edges: Edge.Set, sizeToFit: Bool = false) -> some View {
        modifier(ContainerCornerOffset(edges: edges, sizeToFit: sizeToFit))
    }
}
