import Foundation

/// A two-dimensional gradient over a rectangular grid of colored vertices.
public struct MeshGradient: Equatable, Sendable, ShapeStyle {
    public struct BezierPoint: Hashable, Sendable {
        public var position: SIMD2<Float>
        public var leadingControlPoint: SIMD2<Float>
        public var topControlPoint: SIMD2<Float>
        public var trailingControlPoint: SIMD2<Float>
        public var bottomControlPoint: SIMD2<Float>

        public init(position: SIMD2<Float>, leadingControlPoint: SIMD2<Float>, topControlPoint: SIMD2<Float>,
                    trailingControlPoint: SIMD2<Float>, bottomControlPoint: SIMD2<Float>) {
            self.position = position
            self.leadingControlPoint = leadingControlPoint
            self.topControlPoint = topControlPoint
            self.trailingControlPoint = trailingControlPoint
            self.bottomControlPoint = bottomControlPoint
        }
    }

    public enum Locations: Equatable, Sendable {
        case points([SIMD2<Float>])
        case bezierPoints([BezierPoint])
    }

    public enum Colors: Equatable, Sendable {
        case colors([Color])
        case resolvedColors([Color.Resolved])
    }

    public var width: Int
    public var height: Int
    public var locations: Locations
    public var colors: Colors
    public var background: Color
    public var smoothsColors: Bool
    public var colorSpace: Gradient.ColorSpace

    public init(width: Int, height: Int, locations: Locations, colors: Colors, background: Color = .clear,
                smoothsColors: Bool = true, colorSpace: Gradient.ColorSpace = .device) {
        self.width = width
        self.height = height
        self.locations = locations
        self.colors = colors
        self.background = background
        self.smoothsColors = smoothsColors
        self.colorSpace = colorSpace
    }

    public init(width: Int, height: Int, points: [SIMD2<Float>], colors: [Color], background: Color = .clear,
                smoothsColors: Bool = true, colorSpace: Gradient.ColorSpace = .device) {
        self.init(width: width, height: height, locations: .points(points), colors: .colors(colors),
                  background: background, smoothsColors: smoothsColors, colorSpace: colorSpace)
    }

    public init(width: Int, height: Int, points: [SIMD2<Float>], resolvedColors: [Color.Resolved], background: Color = .clear,
                smoothsColors: Bool = true, colorSpace: Gradient.ColorSpace = .device) {
        self.init(width: width, height: height, locations: .points(points), colors: .resolvedColors(resolvedColors),
                  background: background, smoothsColors: smoothsColors, colorSpace: colorSpace)
    }

    public init(width: Int, height: Int, bezierPoints: [BezierPoint], colors: [Color], background: Color = .clear,
                smoothsColors: Bool = true, colorSpace: Gradient.ColorSpace = .device) {
        self.init(width: width, height: height, locations: .bezierPoints(bezierPoints), colors: .colors(colors),
                  background: background, smoothsColors: smoothsColors, colorSpace: colorSpace)
    }

    public init(width: Int, height: Int, bezierPoints: [BezierPoint], resolvedColors: [Color.Resolved], background: Color = .clear,
                smoothsColors: Bool = true, colorSpace: Gradient.ColorSpace = .device) {
        self.init(width: width, height: height, locations: .bezierPoints(bezierPoints), colors: .resolvedColors(resolvedColors),
                  background: background, smoothsColors: smoothsColors, colorSpace: colorSpace)
    }

    public func _resolvePaint(in environment: EnvironmentValues) -> ResolvedPaint {
        let background = background.resolve(in: environment)
        let colors = switch colors {
        case .colors(let colors): colors.map { $0.resolve(in: environment) }
        case .resolvedColors(let colors): colors
        }
        let (count, overflow) = width.multipliedReportingOverflow(by: height)
        guard !overflow, width >= 2, height >= 2, count == colors.count else {
            UnsupportedNotes.shared.add("MeshGradient: dimensions and color count must describe a grid of at least 2 by 2")
            return .color(background)
        }
        let vertices: [BezierPoint]
        switch locations {
        case .points(let points):
            guard points.count == count else {
                UnsupportedNotes.shared.add("MeshGradient: vertex count must equal width × height")
                return .color(background)
            }
            vertices = points.indices.map { index in
                let point = points[index]
                // Catmull-Rom tangents for interior vertices and one-sided tangents at the edges.
                let x = index % width, y = index / width
                func tangent(_ at: Int, count: Int, stride: Int) -> SIMD2<Float> {
                    let previous = at > 0 ? points[index - stride] : point
                    let next = at < count - 1 ? points[index + stride] : point
                    let distance: Float = at > 0 && at < count - 1 ? 6 : 3
                    return (next - previous) / distance
                }
                let horizontal = tangent(x, count: width, stride: 1)
                let vertical = tangent(y, count: height, stride: width)
                return BezierPoint(position: point, leadingControlPoint: point - horizontal, topControlPoint: point - vertical,
                                   trailingControlPoint: point + horizontal, bottomControlPoint: point + vertical)
            }
        case .bezierPoints(let points):
            vertices = points
        }
        guard vertices.count == count, vertices.allSatisfy({ vertex in
            [vertex.position, vertex.leadingControlPoint, vertex.topControlPoint, vertex.trailingControlPoint, vertex.bottomControlPoint]
                .allSatisfy { $0.x.isFinite && $0.y.isFinite }
        }) else {
            UnsupportedNotes.shared.add("MeshGradient: expected width × height finite vertices and control points")
            return .color(background)
        }
        return .mesh(ResolvedMeshGradient(width: width, height: height, vertices: vertices, colors: colors,
                                          background: background, smoothsColors: smoothsColors, colorSpace: colorSpace))
    }
}

extension MeshGradient: View {
    public var body: some View { Rectangle().fill(self) }
}

public struct ResolvedMeshGradient: Hashable, Sendable {
    public let width: Int
    public let height: Int
    public let vertices: [MeshGradient.BezierPoint]
    public var colors: [Color.Resolved]
    public var background: Color.Resolved
    public let smoothsColors: Bool
    public let colorSpace: Gradient.ColorSpace
}
