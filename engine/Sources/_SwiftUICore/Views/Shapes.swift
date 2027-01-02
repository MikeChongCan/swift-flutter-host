import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Path

public struct Path: Equatable, Sendable {
    public enum Element: Equatable, Sendable {
        case move(to: CGPoint)
        case line(to: CGPoint)
        case quadCurve(to: CGPoint, control: CGPoint)
        case curve(to: CGPoint, control1: CGPoint, control2: CGPoint)
        case closeSubpath
    }

    public private(set) var elements: [Element] = []
    /// The winding rule of a content shape, independent of how a view is painted.
    public internal(set) var _usesEvenOddFill = false
    public internal(set) var _isAntialiased = true

    public init() {}

    public init(_ rect: CGRect) {
        addRect(rect)
    }

    public init(roundedRect rect: CGRect, cornerRadius: CGFloat, style: RoundedCornerStyle = .continuous) {
        addRoundedRect(in: rect, cornerSize: CGSize(width: cornerRadius, height: cornerRadius), style: style)
    }

    public init(ellipseIn rect: CGRect) {
        addEllipse(in: rect)
    }

    public init(_ build: (inout Path) -> Void) {
        build(&self)
    }

    public var isEmpty: Bool { elements.isEmpty }

    public mutating func move(to point: CGPoint) { elements.append(.move(to: point)) }
    public mutating func addLine(to point: CGPoint) { elements.append(.line(to: point)) }
    public mutating func addQuadCurve(to point: CGPoint, control: CGPoint) { elements.append(.quadCurve(to: point, control: control)) }
    public mutating func addCurve(to point: CGPoint, control1: CGPoint, control2: CGPoint) {
        elements.append(.curve(to: point, control1: control1, control2: control2))
    }
    public mutating func closeSubpath() { elements.append(.closeSubpath) }

    public mutating func addLines(_ points: [CGPoint]) {
        guard let first = points.first else { return }
        move(to: first)
        for point in points.dropFirst() { addLine(to: point) }
    }

    public mutating func addRect(_ rect: CGRect) {
        move(to: CGPoint(x: rect.minX, y: rect.minY))
        addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
        addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
        addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        closeSubpath()
    }

    public mutating func addRoundedRect(in rect: CGRect, cornerSize: CGSize, style: RoundedCornerStyle, transform: CGAffineTransform = .identity) {
        var path = Path()
        if CornerRule.isApple {
            path.addCorners(of: rect, topLeading: cornerSize, bottomLeading: cornerSize, bottomTrailing: cornerSize, topTrailing: cornerSize, style: style)
        } else {
            path.addRoundedRect(in: rect, cornerSize: cornerSize)
        }
        addPath(transform == .identity ? path : path.applying(transform))
    }

    /// Corners that are arcs.
    public mutating func addRoundedRect(in rect: CGRect, cornerSize: CGSize) {
        var rx = min(cornerSize.width, rect.width / 2)
        var ry = min(cornerSize.height, rect.height / 2)
        // Round corners stay round: a radius larger than the rectangle gives a capsule, not an ellipse.
        if cornerSize.width == cornerSize.height { rx = min(rx, ry); ry = rx }
        guard rx > 0, ry > 0 else { return addRect(rect) }
        let k: CGFloat = 0.5523 // circle approximation constant
        move(to: CGPoint(x: rect.minX + rx, y: rect.minY))
        addLine(to: CGPoint(x: rect.maxX - rx, y: rect.minY))
        addCurve(to: CGPoint(x: rect.maxX, y: rect.minY + ry), control1: CGPoint(x: rect.maxX - rx + rx * k, y: rect.minY), control2: CGPoint(x: rect.maxX, y: rect.minY + ry - ry * k))
        addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - ry))
        addCurve(to: CGPoint(x: rect.maxX - rx, y: rect.maxY), control1: CGPoint(x: rect.maxX, y: rect.maxY - ry + ry * k), control2: CGPoint(x: rect.maxX - rx + rx * k, y: rect.maxY))
        addLine(to: CGPoint(x: rect.minX + rx, y: rect.maxY))
        addCurve(to: CGPoint(x: rect.minX, y: rect.maxY - ry), control1: CGPoint(x: rect.minX + rx - rx * k, y: rect.maxY), control2: CGPoint(x: rect.minX, y: rect.maxY - ry + ry * k))
        addLine(to: CGPoint(x: rect.minX, y: rect.minY + ry))
        addCurve(to: CGPoint(x: rect.minX + rx, y: rect.minY), control1: CGPoint(x: rect.minX, y: rect.minY + ry - ry * k), control2: CGPoint(x: rect.minX + rx - rx * k, y: rect.minY))
        closeSubpath()
    }

    public mutating func addEllipse(in rect: CGRect) {
        addRoundedRect(in: rect, cornerSize: CGSize(width: rect.width / 2, height: rect.height / 2))
    }

    public mutating func addArc(center: CGPoint, radius: CGFloat, startAngle: Angle, endAngle: Angle, clockwise: Bool) {
        addArc(center: center, radius: radius, startAngle: startAngle, endAngle: endAngle, clockwise: clockwise, transform: .identity)
    }

    public mutating func addPath(_ path: Path) { elements.append(contentsOf: path.elements) }

    public var boundingRect: CGRect {
        var points: [CGPoint] = []
        for element in elements {
            switch element {
            case .move(let p), .line(let p): points.append(p)
            case let .quadCurve(p, c): points += [p, c]
            case let .curve(p, c1, c2): points += [p, c1, c2]
            case .closeSubpath: break
            }
        }
        guard let first = points.first else { return .zero }
        var rect = CGRect(origin: first, size: .zero)
        for point in points.dropFirst() { rect = rect.union(CGRect(origin: point, size: .zero)) }
        return rect
    }

    public func applying(_ transform: CGAffineTransform) -> Path {
        func map(_ p: CGPoint) -> CGPoint { p.applying(transform) }
        var copy = Path()
        copy._usesEvenOddFill = _usesEvenOddFill
        copy._isAntialiased = _isAntialiased
        copy.elements = elements.map {
            switch $0 {
            case .move(let p): return .move(to: map(p))
            case .line(let p): return .line(to: map(p))
            case let .quadCurve(p, c): return .quadCurve(to: map(p), control: map(c))
            case let .curve(p, c1, c2): return .curve(to: map(p), control1: map(c1), control2: map(c2))
            case .closeSubpath: return .closeSubpath
            }
        }
        return copy
    }

    /// Polyline approximation (curves subdivided), grouped by subpath.
    func flattened() -> [[CGPoint]] {
        var subpaths: [[CGPoint]] = []
        var current: [CGPoint] = []
        var start = CGPoint.zero
        func last() -> CGPoint { current.last ?? start }
        for element in elements {
            switch element {
            case .move(let p):
                if current.count > 1 { subpaths.append(current) }
                current = [p]
                start = p
            case .line(let p):
                current.append(p)
            case let .quadCurve(p, c):
                let p0 = last()
                for step in 1...12 {
                    let t = CGFloat(step) / 12
                    let x = (1 - t) * (1 - t) * p0.x + 2 * (1 - t) * t * c.x + t * t * p.x
                    let y = (1 - t) * (1 - t) * p0.y + 2 * (1 - t) * t * c.y + t * t * p.y
                    current.append(CGPoint(x: x, y: y))
                }
            case let .curve(p, c1, c2):
                let p0 = last()
                for step in 1...16 {
                    let t = CGFloat(step) / 16
                    let u = 1 - t
                    let x = u * u * u * p0.x + 3 * u * u * t * c1.x + 3 * u * t * t * c2.x + t * t * t * p.x
                    let y = u * u * u * p0.y + 3 * u * u * t * c1.y + 3 * u * t * t * c2.y + t * t * t * p.y
                    current.append(CGPoint(x: x, y: y))
                }
            case .closeSubpath:
                current.append(start)
            }
        }
        if current.count > 1 { subpaths.append(current) }
        return subpaths
    }

    /// The portion of the path between fractions `from` and `to` of its length.
    public func trimmedPath(from: CGFloat, to: CGFloat) -> Path {
        let from = max(0, min(1, from)), to = max(0, min(1, to))
        guard to > from else { return Path() }
        if from == 0, to == 1 { return self }
        let polylines = flattened()
        func length(_ a: CGPoint, _ b: CGPoint) -> CGFloat { ((b.x - a.x) * (b.x - a.x) + (b.y - a.y) * (b.y - a.y)).squareRoot() }
        let total = polylines.reduce(CGFloat(0)) { sum, line in sum + zip(line, line.dropFirst()).reduce(0) { $0 + length($1.0, $1.1) } }
        guard total > 0 else { return Path() }
        let startDistance = from * total, endDistance = to * total
        var result = Path()
        var travelled: CGFloat = 0
        for line in polylines {
            var started = false
            for (a, b) in zip(line, line.dropFirst()) {
                let segment = length(a, b)
                let segStart = travelled, segEnd = travelled + segment
                travelled = segEnd
                guard segEnd >= startDistance, segStart <= endDistance, segment > 0 else { continue }
                let t0 = max(0, (startDistance - segStart) / segment)
                let t1 = min(1, (endDistance - segStart) / segment)
                let p0 = CGPoint(x: a.x + (b.x - a.x) * t0, y: a.y + (b.y - a.y) * t0)
                let p1 = CGPoint(x: a.x + (b.x - a.x) * t1, y: a.y + (b.y - a.y) * t1)
                if !started {
                    result.move(to: p0)
                    started = true
                }
                result.addLine(to: p1)
            }
        }
        return result
    }

    public func offsetBy(dx: CGFloat, dy: CGFloat) -> Path {
        func shift(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x + dx, y: p.y + dy) }
        var copy = Path()
        copy.elements = elements.map {
            switch $0 {
            case .move(let p): return .move(to: shift(p))
            case .line(let p): return .line(to: shift(p))
            case let .quadCurve(p, c): return .quadCurve(to: shift(p), control: shift(c))
            case let .curve(p, c1, c2): return .curve(to: shift(p), control1: shift(c1), control2: shift(c2))
            case .closeSubpath: return .closeSubpath
            }
        }
        return copy
    }
}

// MARK: - Shape

@MainActor @preconcurrency
public protocol Shape: View, Animatable {
    func path(in rect: CGRect) -> Path
    func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize
    var layoutDirectionBehavior: LayoutDirectionBehavior { get }
    nonisolated static var role: ShapeRole { get }
}

/// Shapes that can be inset (needed by `strokeBorder`).
@MainActor @preconcurrency
public protocol InsettableShape: Shape {
    associatedtype InsetShape: InsettableShape
    func inset(by amount: CGFloat) -> InsetShape
}

extension Shape {
    public nonisolated static var role: ShapeRole { .fill }

    public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    public var body: _ShapeView<Self, ForegroundStyle> { _ShapeView(shape: self, style: ForegroundStyle(), stroke: nil) }

    public func fill<S: ShapeStyle>(_ style: S, style fillStyle: FillStyle = FillStyle()) -> _ShapeView<Self, S> {
        _ShapeView(shape: self, style: style, stroke: nil, fillStyle: fillStyle)
    }

    public func fill(style fillStyle: FillStyle = FillStyle()) -> _ShapeView<Self, ForegroundStyle> {
        fill(ForegroundStyle(), style: fillStyle)
    }

    public func stroke<S: ShapeStyle>(_ content: S, lineWidth: CGFloat = 1, antialiased: Bool = true) -> StrokeShapeView<Self, S, EmptyView> {
        stroke(content, style: StrokeStyle(lineWidth: lineWidth), antialiased: antialiased)
    }

    public func stroke<S: ShapeStyle>(_ content: S, style strokeStyle: StrokeStyle, antialiased: Bool = true) -> StrokeShapeView<Self, S, EmptyView> {
        StrokeShapeView(shape: self, style: content, strokeStyle: strokeStyle, isAntialiased: antialiased, background: EmptyView())
    }

    public func stroke(lineWidth: CGFloat = 1) -> _ShapeView<Self, ForegroundStyle> {
        _ShapeView(shape: self, style: ForegroundStyle(), stroke: StrokeStyle(lineWidth: lineWidth))
    }

    public func stroke(style strokeStyle: StrokeStyle) -> _ShapeView<Self, ForegroundStyle> {
        _ShapeView(shape: self, style: ForegroundStyle(), stroke: strokeStyle)
    }

    public func trim(from: CGFloat = 0, to: CGFloat = 1) -> _TrimmedShape<Self> { _TrimmedShape(base: self, from: from, to: to) }
    public func offset(_ offset: CGSize) -> OffsetShape<Self> { OffsetShape(shape: self, offset: offset) }
    public func offset(_ offset: CGPoint) -> OffsetShape<Self> { self.offset(x: offset.x, y: offset.y) }
    public func offset(x: CGFloat = 0, y: CGFloat = 0) -> OffsetShape<Self> { offset(CGSize(width: x, height: y)) }
    public func rotation(_ angle: Angle, anchor: UnitPoint = .center) -> RotatedShape<Self> { RotatedShape(shape: self, angle: angle, anchor: anchor) }
    public func scale(_ scale: CGFloat, anchor: UnitPoint = .center) -> ScaledShape<Self> { self.scale(x: scale, y: scale, anchor: anchor) }
    public func scale(x: CGFloat = 1, y: CGFloat = 1, anchor: UnitPoint = .center) -> ScaledShape<Self> { ScaledShape(shape: self, scale: CGSize(width: x, height: y), anchor: anchor) }
    public func transform(_ transform: CGAffineTransform) -> TransformedShape<Self> { TransformedShape(shape: self, transform: transform) }
}

extension InsettableShape {
    public func strokeBorder<S: ShapeStyle>(_ content: S, lineWidth: CGFloat = 1, antialiased: Bool = true) -> StrokeBorderShapeView<Self, S, EmptyView> {
        strokeBorder(content, style: StrokeStyle(lineWidth: lineWidth), antialiased: antialiased)
    }

    public func strokeBorder(lineWidth: CGFloat = 1, antialiased: Bool = true) -> StrokeBorderShapeView<Self, ForegroundStyle, EmptyView> {
        strokeBorder(ForegroundStyle(), lineWidth: lineWidth, antialiased: antialiased)
    }

    public func strokeBorder<S: ShapeStyle>(_ content: S = .foreground, style strokeStyle: StrokeStyle, antialiased: Bool = true) -> StrokeBorderShapeView<Self, S, EmptyView> {
        StrokeBorderShapeView(shape: self, style: content, strokeStyle: strokeStyle, isAntialiased: antialiased, background: EmptyView())
    }
}

extension Shape {
    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let shapeView = view.project(inputs) { _ShapeView(shape: $0, style: ForegroundStyle(), stroke: nil) }
        return _ShapeView<Self, ForegroundStyle>._makeView(view: shapeView, inputs: inputs)
    }

    public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        .unary(view: view, inputs: inputs)
    }
}

public struct _InsetShape<Base: Shape>: InsettableShape {
    public var layoutDirectionBehavior: LayoutDirectionBehavior { base.layoutDirectionBehavior }
    let base: Base
    let inset: CGFloat
    public func path(in rect: CGRect) -> Path {
        if let rounded = base as? RoundedRectangle {
            return RoundedRectangle(cornerSize: CGSize(width: max(0, rounded.cornerSize.width - inset), height: max(0, rounded.cornerSize.height - inset)), style: rounded.style).path(in: rect.insetBy(dx: inset, dy: inset))
        }
        if var rounded = base as? UnevenRoundedRectangle {
            rounded.cornerRadii = rounded.cornerRadii.inset(by: inset)
            return rounded.path(in: rect.insetBy(dx: inset, dy: inset))
        }
        return base.path(in: rect.insetBy(dx: inset, dy: inset))
    }
    public func inset(by amount: CGFloat) -> _InsetShape<Base> { _InsetShape(base: base, inset: inset + amount) }
}

extension Shape {
    public func inset(by amount: CGFloat) -> _InsetShape<Self> { _InsetShape(base: self, inset: amount) }
}

public struct _TrimmedShape<Base: Shape>: Shape {
    public var layoutDirectionBehavior: LayoutDirectionBehavior { base.layoutDirectionBehavior }
    let base: Base
    var from: CGFloat
    var to: CGFloat
    public func path(in rect: CGRect) -> Path { base.path(in: rect).trimmedPath(from: from, to: to) }
    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(from, to) }
        set { (from, to) = (newValue.first, newValue.second) }
    }
}

/// Type-erased shape.
public struct AnyShape: Shape {
    let make: @MainActor (CGRect) -> Path
    public let layoutDirectionBehavior: LayoutDirectionBehavior
    public init<S: Shape>(_ shape: S) {
        make = { shape.path(in: $0) }
        layoutDirectionBehavior = shape.layoutDirectionBehavior
    }
    public func path(in rect: CGRect) -> Path { make(rect) }
}

extension Path: Shape {
    public func path(in rect: CGRect) -> Path { self }
}

/// Primitive view that renders a shape.
public struct _ShapeView<S: Shape, Style: ShapeStyle>: ShapeView {
    public let shape: S
    let style: Style
    let stroke: StrokeStyle?
    var fillStyle = FillStyle()
    var antialiasingDiagnostic: String?

    public var body: Never { primitiveBody(Self.self) }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let inputs = inputs.with(path: typeName(S.self))
        let environment = inputs.environment
        let geometry = inputs.geometry
        let spaces = inputs.coordinateSpaces
        let backend = inputs.host.renderer.backend
        let supportsCustomPaint = backend.supportsCompositing
        let viewPath = inputs.path
        // Animatable shapes (trim, custom animatableData) interpolate per frame.
        // Layout measures the target shape; drawing uses the animated one (the same attribute when
        // the shape doesn't animate).
        let layoutShape = Attribute<S>(inputs.subgraph) { view.attribute.value.shape }
        let shape = animatedIfNeeded(layoutShape, host: inputs.host, scope: inputs.animationScope, subgraph: inputs.subgraph)
        inputs.makeLeafPlatformNode { () -> RenderContent in
            let shapeView = view.attribute.value
            let size = geometry.value.size
            var env = environment.value
            env._shapeRole = shapeView.stroke == nil ? S.role : .stroke
            let direction = env.layoutDirection
            var path = shape.value.path(in: CGRect(origin: .zero, size: size), layoutDirection: direction)
            if shape.value is ContainerRelativeShape || (shape.value as? _InsetShape<ContainerRelativeShape>) != nil,
               let container = env._containerShape {
                let inset = (shape.value as? _InsetShape<ContainerRelativeShape>)?.inset ?? 0
                path = container.path(CGRect(origin: .zero, size: size).insetBy(dx: inset, dy: inset))
            }
            if let concentric = shape.value as? ConcentricRectangle, concentric.corners.usesContainer {
                if let source = env._containerShape?.roundedGeometry() {
                    let frame = globalLayoutFrame(geometry.value, spaces: spaces)
                    path = concentric.path(in: ViewGeometry(origin: frame.origin, size: frame.size, proposal: geometry.value.proposal),
                                         direction: direction, container: source)
                } else {
                    backend.reportUnsupported("ConcentricRectangle: no rounded container geometry", path: viewPath)
                }
            }
            let style = (shapeView.style as? AnyShapeStyle)?.base ?? shapeView.style
            let material = (style as? Material)
                ?? (style is ForegroundStyle ? env.foregroundStyle?.base as? Material : nil)
                ?? (style is BackgroundStyle ? env.backgroundStyle?.base as? Material : nil)
            let paint: ResolvedPaint
            if let material {
                let appearance = material.surface(in: env)
                if supportsCustomPaint, shapeView.stroke == nil, shapeView.fillStyle.isAntialiased, !shapeView.fillStyle.isEOFilled {
                    return .effect(.glassSurface(ResolvedGlassEffect(path: path, pathSize: size, variant: appearance.variant,
                        containerID: 0, spacing: 0, union: nil, shape: ObjectIdentifier(S.self), transition: .identity,
                        interactive: false, tint: appearance.tint, dark: env.colorScheme == .dark,
                        reduceTransparency: env.accessibilityReduceTransparency)))
                }
                if !env.accessibilityReduceTransparency {
                    backend.reportUnsupported("Material: live backdrop requires an eligible Flutter shape fill", path: viewPath)
                }
                paint = .color(appearance.tint)
            } else {
                paint = shapeView.style._resolvePaint(in: env)
            }
            var gradient: ResolvedGradient?
            var color: Color.Resolved?
            var customPaint: ResolvedPaint?
            switch paint {
            case .color(let c): color = c
            case .gradient(let g): gradient = g
            case .mesh, .shader, .image:
                if supportsCustomPaint { customPaint = paint } else { color = paint.colorValue }
            }
            var shadow = shapeView.style._resolveShadow(in: env)
            let antialiasing = shapeView.antialiasingDiagnostic ?? (shapeView.fillStyle.isAntialiased ? nil : "fill antialiased: false")
            if backend.supportsShapeDrawingOptions {
                path._isAntialiased = antialiasing == nil
                path._usesEvenOddFill = shapeView.stroke == nil && shapeView.fillStyle.isEOFilled
            } else {
                if let antialiasing { backend.reportUnsupported(antialiasing, path: viewPath) }
                if shapeView.fillStyle.isEOFilled {
                    backend.reportUnsupported("FillStyle: even-odd fill requires the Flutter renderer", path: viewPath)
                }
            }
            if shadow?.isInner == true, !supportsCustomPaint {
                UnsupportedNotes.shared.add("ShapeStyle.shadow: inner shadows require the Flutter renderer")
                shadow = nil
            }
            if let stroke = shapeView.stroke {
                return .shape(ResolvedShape(path: path, fill: nil, stroke: color, lineWidth: stroke.lineWidth, gradient: gradient, customPaint: customPaint, strokeStyle: stroke, shadow: shadow, pathSize: size))
            }
            return .shape(ResolvedShape(path: path, fill: color, stroke: nil, lineWidth: 0, gradient: gradient, customPaint: customPaint, shadow: shadow, pathSize: size))
        }
        let tracer = inputs.tracer
        let path = inputs.path
        let layout = inputs.makeLayoutAttribute { ShapeLayoutComputer(shape: layoutShape.value, path: path, tracer: tracer) }
        return _ViewOutputs(layout: layout)
    }
}

final class ShapeLayoutComputer<S: Shape>: LayoutComputer {
    let shape: S
    init(shape: S, path: ViewPath, tracer: UpdateTracer) {
        self.shape = shape
        super.init(path: path, tracer: tracer)
    }

    override func computeSize(_ proposal: ProposedViewSize) -> CGSize { shape.sizeThatFits(proposal) }

    override func isEquivalent(to other: LayoutComputer) -> Bool {
        guard let other = other as? ShapeLayoutComputer<S> else { return false }
        return GraphComparison.isIdentical(other.shape, shape)
    }
}

public struct Rectangle: InsettableShape, Sendable {
    public init() {}
    public func path(in rect: CGRect) -> Path { Path(rect) }
    public func inset(by amount: CGFloat) -> _InsetShape<Rectangle> { _InsetShape(base: self, inset: amount) }
}

public struct RoundedRectangle: InsettableShape, Sendable {
    public var cornerSize: CGSize
    public var style: RoundedCornerStyle
    public init(cornerRadius: CGFloat, style: RoundedCornerStyle = .continuous) {
        cornerSize = CGSize(width: cornerRadius, height: cornerRadius)
        self.style = style
    }
    public init(cornerSize: CGSize, style: RoundedCornerStyle = .continuous) {
        self.cornerSize = cornerSize
        self.style = style
    }
    public func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addRoundedRect(in: rect, cornerSize: cornerSize, style: style)
        return path
    }
    public var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { AnimatablePair(cornerSize.width, cornerSize.height) }
        set { cornerSize = CGSize(width: newValue.first, height: newValue.second) }
    }
    public func inset(by amount: CGFloat) -> _InsetShape<RoundedRectangle> { _InsetShape(base: self, inset: amount) }
}

public struct UnevenRoundedRectangle: InsettableShape, Sendable {
    public var cornerRadii: RectangleCornerRadii
    public var style: RoundedCornerStyle
    public init(cornerRadii: RectangleCornerRadii, style: RoundedCornerStyle = .continuous) {
        self.cornerRadii = cornerRadii
        self.style = style
    }
    public init(topLeadingRadius: CGFloat = 0, bottomLeadingRadius: CGFloat = 0, bottomTrailingRadius: CGFloat = 0, topTrailingRadius: CGFloat = 0, style: RoundedCornerStyle = .continuous) {
        cornerRadii = RectangleCornerRadii(topLeading: topLeadingRadius, bottomLeading: bottomLeadingRadius, bottomTrailing: bottomTrailingRadius, topTrailing: topTrailingRadius)
        self.style = style
    }
    public func path(in rect: CGRect) -> Path {
        let r = cornerRadii
        var path = Path()
        if CornerRule.isApple {
            func round(_ radius: CGFloat) -> CGSize { CGSize(width: radius, height: radius) }
            path.addCorners(of: rect, topLeading: round(r.topLeading), bottomLeading: round(r.bottomLeading),
                            bottomTrailing: round(r.bottomTrailing), topTrailing: round(r.topTrailing), style: style)
            return path
        }
        let k: CGFloat = 0.5523
        path.move(to: CGPoint(x: rect.minX + r.topLeading, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - r.topTrailing, y: rect.minY))
        path.addCurve(to: CGPoint(x: rect.maxX, y: rect.minY + r.topTrailing), control1: CGPoint(x: rect.maxX - r.topTrailing * (1 - k), y: rect.minY), control2: CGPoint(x: rect.maxX, y: rect.minY + r.topTrailing * (1 - k)))
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - r.bottomTrailing))
        path.addCurve(to: CGPoint(x: rect.maxX - r.bottomTrailing, y: rect.maxY), control1: CGPoint(x: rect.maxX, y: rect.maxY - r.bottomTrailing * (1 - k)), control2: CGPoint(x: rect.maxX - r.bottomTrailing * (1 - k), y: rect.maxY))
        path.addLine(to: CGPoint(x: rect.minX + r.bottomLeading, y: rect.maxY))
        path.addCurve(to: CGPoint(x: rect.minX, y: rect.maxY - r.bottomLeading), control1: CGPoint(x: rect.minX + r.bottomLeading * (1 - k), y: rect.maxY), control2: CGPoint(x: rect.minX, y: rect.maxY - r.bottomLeading * (1 - k)))
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + r.topLeading))
        path.addCurve(to: CGPoint(x: rect.minX + r.topLeading, y: rect.minY), control1: CGPoint(x: rect.minX, y: rect.minY + r.topLeading * (1 - k)), control2: CGPoint(x: rect.minX + r.topLeading * (1 - k), y: rect.minY))
        path.closeSubpath()
        return path
    }

    public func inset(by amount: CGFloat) -> _InsetShape<Self> { _InsetShape(base: self, inset: amount) }
}

public struct RectangleCornerRadii: Hashable, Sendable {
    public var topLeading, bottomLeading, bottomTrailing, topTrailing: CGFloat
    public init(topLeading: CGFloat = 0, bottomLeading: CGFloat = 0, bottomTrailing: CGFloat = 0, topTrailing: CGFloat = 0) {
        self.topLeading = topLeading
        self.bottomLeading = bottomLeading
        self.bottomTrailing = bottomTrailing
        self.topTrailing = topTrailing
    }

    func inset(by amount: CGFloat) -> Self {
        RectangleCornerRadii(topLeading: max(0, topLeading - amount), bottomLeading: max(0, bottomLeading - amount),
                             bottomTrailing: max(0, bottomTrailing - amount), topTrailing: max(0, topTrailing - amount))
    }
}

public enum RoundedCornerStyle: Hashable, Sendable { case circular, continuous }

public struct Capsule: InsettableShape, Sendable {
    public var style: RoundedCornerStyle
    public init(style: RoundedCornerStyle = .continuous) { self.style = style }
    public func path(in rect: CGRect) -> Path {
        let radius = min(rect.width, rect.height) / 2
        return Path(roundedRect: rect, cornerRadius: radius, style: style)
    }
    public func inset(by amount: CGFloat) -> _InsetShape<Capsule> { _InsetShape(base: self, inset: amount) }
}

public struct Circle: InsettableShape, Sendable {
    public init() {}
    public func path(in rect: CGRect) -> Path {
        let side = min(rect.width, rect.height)
        return Path(ellipseIn: CGRect(x: rect.midX - side / 2, y: rect.midY - side / 2, width: side, height: side))
    }

    public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize {
        let size = proposal.replacingUnspecifiedDimensions()
        let side = min(size.width, size.height)
        return CGSize(width: side, height: side)
    }
    public func inset(by amount: CGFloat) -> _InsetShape<Circle> { _InsetShape(base: self, inset: amount) }
}

public struct Ellipse: InsettableShape {
    public init() {}
    public func path(in rect: CGRect) -> Path { Path(ellipseIn: rect) }
    public func inset(by amount: CGFloat) -> _InsetShape<Ellipse> { _InsetShape(base: self, inset: amount) }
}

/// The shape of the enclosing container (`containerShape(_:)`), else a rectangle.
public struct ContainerRelativeShape: InsettableShape {
    public init() {}
    public func path(in rect: CGRect) -> Path { Path(rect) }
    public func inset(by amount: CGFloat) -> _InsetShape<ContainerRelativeShape> { _InsetShape(base: self, inset: amount) }
}

extension Edge {
    /// A corner of a rectangle (`ConcentricRectangle`).
    public enum Corner: Int8, CaseIterable, Hashable, Sendable {
        case topLeading, topTrailing, bottomLeading, bottomTrailing

        public struct Style: ExpressibleByFloatLiteral, ExpressibleByIntegerLiteral, Hashable, Sendable {
            var radius: CGFloat
            var usesContainer = false

            init(radius: CGFloat, usesContainer: Bool = false) { (self.radius, self.usesContainer) = (radius, usesContainer) }
            public init(floatLiteral value: Float) { self.init(radius: CGFloat(value)) }
            public init(integerLiteral value: Int) { self.init(radius: CGFloat(value)) }

            public static var concentric: Style { Style(radius: 0, usesContainer: true) }
            public static func concentric(minimum: Style? = nil) -> Style { Style(radius: minimum?.radius ?? 0, usesContainer: true) }
            @_disfavoredOverload public static func concentric(minimum: CGFloat) -> Style { .concentric(minimum: Style.fixed(minimum)) }
            public static func fixed(_ radius: CGFloat) -> Style { Style(radius: radius) }

        }
    }
}

/// A rectangle with fixed corners or corners that follow the nearest rounded container.
public struct ConcentricRectangle: Shape {
    var corners: RoundedRectangularShapeCorners
    private let isUniform: Bool
    private var uniformEdges: Edge.Set = []

    public init() { self.init(corners: .concentric) }

    public init(uniformTopCorners: Edge.Corner.Style, uniformBottomCorners: Edge.Corner.Style) {
        self.init(topLeadingCorner: uniformTopCorners, topTrailingCorner: uniformTopCorners, bottomLeadingCorner: uniformBottomCorners, bottomTrailingCorner: uniformBottomCorners)
        uniformEdges = [.top, .bottom]
    }

    public init(uniformLeadingCorners: Edge.Corner.Style, uniformTrailingCorners: Edge.Corner.Style) {
        self.init(topLeadingCorner: uniformLeadingCorners, topTrailingCorner: uniformTrailingCorners, bottomLeadingCorner: uniformLeadingCorners, bottomTrailingCorner: uniformTrailingCorners)
        uniformEdges = [.leading, .trailing]
    }

    public init(uniformTopCorners: Edge.Corner.Style, bottomLeadingCorner: Edge.Corner.Style, bottomTrailingCorner: Edge.Corner.Style) {
        self.init(topLeadingCorner: uniformTopCorners, topTrailingCorner: uniformTopCorners, bottomLeadingCorner: bottomLeadingCorner, bottomTrailingCorner: bottomTrailingCorner)
        uniformEdges = [.top]
    }

    public init(uniformBottomCorners: Edge.Corner.Style, topLeadingCorner: Edge.Corner.Style, topTrailingCorner: Edge.Corner.Style) {
        self.init(topLeadingCorner: topLeadingCorner, topTrailingCorner: topTrailingCorner, bottomLeadingCorner: uniformBottomCorners, bottomTrailingCorner: uniformBottomCorners)
        uniformEdges = [.bottom]
    }

    public init(uniformLeadingCorners: Edge.Corner.Style, topTrailingCorner: Edge.Corner.Style, bottomTrailingCorner: Edge.Corner.Style) {
        self.init(topLeadingCorner: uniformLeadingCorners, topTrailingCorner: topTrailingCorner, bottomLeadingCorner: uniformLeadingCorners, bottomTrailingCorner: bottomTrailingCorner)
        uniformEdges = [.leading]
    }

    public init(uniformTrailingCorners: Edge.Corner.Style, topLeadingCorner: Edge.Corner.Style, bottomLeadingCorner: Edge.Corner.Style) {
        self.init(topLeadingCorner: topLeadingCorner, topTrailingCorner: uniformTrailingCorners, bottomLeadingCorner: bottomLeadingCorner, bottomTrailingCorner: uniformTrailingCorners)
        uniformEdges = [.trailing]
    }

    public init(corners: Edge.Corner.Style = .concentric, isUniform: Bool = false) {
        self.corners = RoundedRectangularShapeCorners(all: corners)
        self.isUniform = isUniform
    }

    public init(topLeadingCorner: Edge.Corner.Style = .concentric, topTrailingCorner: Edge.Corner.Style = .concentric,
                bottomLeadingCorner: Edge.Corner.Style = .concentric, bottomTrailingCorner: Edge.Corner.Style = .concentric) {
        corners = RoundedRectangularShapeCorners(topLeading: topLeadingCorner, topTrailing: topTrailingCorner,
                                                 bottomLeading: bottomLeadingCorner, bottomTrailing: bottomTrailingCorner)
        isUniform = false
    }

    public func path(in rect: CGRect) -> Path {
        path(in: rect, radii: (corners.topLeading.radius, corners.topTrailing.radius,
                              corners.bottomLeading.radius, corners.bottomTrailing.radius))
    }

    func path(in geometry: ViewGeometry, direction: LayoutDirection, container: RoundedContainerGeometry) -> Path {
        let frame = geometry.frame
        func radius(_ corner: Edge.Corner, distances: (CGFloat, CGFloat)) -> CGFloat {
            let style = corners[corner]
            guard style.usesContainer else { return style.radius }
            let parentCorner = container.direction == direction ? corner : corner.oppositeSide
            return max(style.radius, container.corners[parentCorner].radius - max(0, distances.0, distances.1))
        }
        let left = frame.minX - container.frame.minX, right = container.frame.maxX - frame.maxX
        let top = frame.minY - container.frame.minY, bottom = container.frame.maxY - frame.maxY
        let leading = direction == .rightToLeft ? right : left, trailing = direction == .rightToLeft ? left : right
        var values = (radius(.topLeading, distances: (leading, top)), radius(.topTrailing, distances: (trailing, top)),
                      radius(.bottomLeading, distances: (leading, bottom)), radius(.bottomTrailing, distances: (trailing, bottom)))
        let rect = CGRect(origin: .zero, size: geometry.size)
        if uniformEdges.contains(.top) { values.0 = max(values.0, values.1); values.1 = values.0 }
        if uniformEdges.contains(.bottom) { values.2 = max(values.2, values.3); values.3 = values.2 }
        if uniformEdges.contains(.leading) { values.0 = max(values.0, values.2); values.2 = values.0 }
        if uniformEdges.contains(.trailing) { values.1 = max(values.1, values.3); values.3 = values.1 }
        let path = path(in: rect, radii: values)
        guard direction == .rightToLeft else { return path }
        return path.applying(CGAffineTransform(a: -1, b: 0, c: 0, d: 1, tx: rect.width, ty: 0))
    }

    private func path(in rect: CGRect, radii: (CGFloat, CGFloat, CGFloat, CGFloat)) -> Path {
        let limit = max(0, min(rect.width, rect.height) / 2)
        func bounded(_ radius: CGFloat) -> CGFloat { min(limit, max(0, radius)) }
        if isUniform { return RoundedRectangle(cornerRadius: bounded(max(radii.0, radii.1, radii.2, radii.3))).path(in: rect) }
        return UnevenRoundedRectangle(topLeadingRadius: bounded(radii.0), bottomLeadingRadius: bounded(radii.2),
                                      bottomTrailingRadius: bounded(radii.3), topTrailingRadius: bounded(radii.1)).path(in: rect)
    }

    public var animatableData: RoundedRectangularShapeCorners.AnimatableData {
        get { corners.animatableData }
        set { corners.animatableData = newValue }
    }
}

struct UncheckedSendableBox<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}
