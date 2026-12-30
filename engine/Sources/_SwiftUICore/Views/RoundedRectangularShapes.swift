import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public protocol RoundedRectangularShape: InsettableShape, Sendable {
    typealias Corners = RoundedRectangularShapeCorners
    func corners(in size: CGSize?) -> Corners?
}

public struct RoundedRectangularShapeCorners: Hashable, Sendable {
    public var topLeading, topTrailing, bottomLeading, bottomTrailing: Edge.Corner.Style

    public init(topLeading: Edge.Corner.Style, topTrailing: Edge.Corner.Style,
                bottomLeading: Edge.Corner.Style, bottomTrailing: Edge.Corner.Style) {
        (self.topLeading, self.topTrailing) = (topLeading, topTrailing)
        (self.bottomLeading, self.bottomTrailing) = (bottomLeading, bottomTrailing)
    }

    public init(all: Edge.Corner.Style) {
        self.init(topLeading: all, topTrailing: all, bottomLeading: all, bottomTrailing: all)
    }

    public subscript(corner: Edge.Corner) -> Edge.Corner.Style {
        get {
            switch corner {
            case .topLeading: topLeading
            case .topTrailing: topTrailing
            case .bottomLeading: bottomLeading
            case .bottomTrailing: bottomTrailing
            }
        }
        set {
            switch corner {
            case .topLeading: topLeading = newValue
            case .topTrailing: topTrailing = newValue
            case .bottomLeading: bottomLeading = newValue
            case .bottomTrailing: bottomTrailing = newValue
            }
        }
    }

    public static var concentric: Self { Self(all: .concentric) }
    public static func concentric(minimum: Edge.Corner.Style? = nil) -> Self { Self(all: .concentric(minimum: minimum)) }
    public static func fixed(_ radius: CGFloat) -> Self { Self(all: .fixed(radius)) }

    var usesContainer: Bool {
        topLeading.usesContainer || topTrailing.usesContainer || bottomLeading.usesContainer || bottomTrailing.usesContainer
    }
}

extension RoundedRectangularShapeCorners: Animatable {
    public var animatableData: AnimatablePair<AnimatablePair<CGFloat, CGFloat>, AnimatablePair<CGFloat, CGFloat>> {
        get { AnimatablePair(AnimatablePair(topLeading.radius, topTrailing.radius), AnimatablePair(bottomLeading.radius, bottomTrailing.radius)) }
        set {
            (topLeading.radius, topTrailing.radius) = (newValue.first.first, newValue.first.second)
            (bottomLeading.radius, bottomTrailing.radius) = (newValue.second.first, newValue.second.second)
        }
    }

}

extension Edge.Corner.Style: Animatable {
    public var animatableData: CGFloat {
        get { radius }
        set { radius = newValue }
    }
}

extension Rectangle: RoundedRectangularShape {
    public func corners(in size: CGSize?) -> Corners? { .fixed(0) }
}

extension RoundedRectangle: RoundedRectangularShape {
    public func corners(in size: CGSize?) -> Corners? {
        let radius = max(0, min(cornerSize.width, cornerSize.height))
        return .fixed(min(radius, maximumRadius(for: size)))
    }
}

extension Capsule: RoundedRectangularShape {
    public func corners(in size: CGSize?) -> Corners? { .fixed(maximumRadius(for: size)) }
}

extension Circle: RoundedRectangularShape {
    public func corners(in size: CGSize?) -> Corners? { .fixed(maximumRadius(for: size)) }
}

extension UnevenRoundedRectangle: RoundedRectangularShape {
    public func corners(in size: CGSize?) -> Corners? {
        let limit = maximumRadius(for: size)
        func corner(_ radius: CGFloat) -> Edge.Corner.Style { .fixed(max(0, min(limit, radius))) }
        return Corners(topLeading: corner(cornerRadii.topLeading), topTrailing: corner(cornerRadii.topTrailing),
                       bottomLeading: corner(cornerRadii.bottomLeading), bottomTrailing: corner(cornerRadii.bottomTrailing))
    }
}

private func maximumRadius(for size: CGSize?) -> CGFloat {
    size.map { max(0, min($0.width, $0.height) / 2) } ?? .infinity
}

extension Edge.Corner {
    var oppositeSide: Self {
        switch self {
        case .topLeading: .topTrailing
        case .topTrailing: .topLeading
        case .bottomLeading: .bottomTrailing
        case .bottomTrailing: .bottomLeading
        }
    }
}

struct RoundedContainerGeometry {
    let frame: CGRect
    let direction: LayoutDirection
    let corners: RoundedRectangularShapeCorners
}

struct ShapeContainer: Sendable {
    let path: @MainActor @Sendable (CGRect) -> Path
    let roundedGeometry: @MainActor @Sendable () -> RoundedContainerGeometry?
}

private struct ContainerShapeKey: EnvironmentKey { static let defaultValue: ShapeContainer? = nil }

extension EnvironmentValues {
    var _containerShape: ShapeContainer? {
        get { self[ContainerShapeKey.self] }
        set { self[ContainerShapeKey.self] = newValue }
    }
}

private struct _ContainerShapeModifier<S: InsettableShape>: ViewModifier {
    typealias Body = Never
    let shape: S

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
                          body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        var child = inputs
        let outer = inputs.environment, geometry = inputs.geometry, spaces = inputs.coordinateSpaces
        let container = ShapeContainer(path: { rect in
            modifier.value.shape.path(in: rect, layoutDirection: outer.value.layoutDirection)
        }, roundedGeometry: {
            guard let shape = modifier.value.shape as? any RoundedRectangularShape,
                  let corners = shape.corners(in: geometry.value.size) else { return nil }
            return RoundedContainerGeometry(frame: globalLayoutFrame(geometry.value, spaces: spaces), direction: outer.value.layoutDirection, corners: corners)
        })
        // Geometry is read only by the renderer through the closures. Layout
        // can resolve inherited values without depending on its own size.
        child.environment = Attribute(inputs.subgraph) {
            var environment = outer.value
            environment._containerShape = container
            return environment
        }
        return body(child)
    }
}

extension View {
    public func containerShape<S: InsettableShape>(_ shape: S) -> some View { modifier(_ContainerShapeModifier(shape: shape)) }
}
