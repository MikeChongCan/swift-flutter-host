import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Gradients

public struct ResolvedGradient: Hashable, Sendable {
    public enum Kind: Hashable, Sendable {
        case linear(start: UnitPoint, end: UnitPoint)
        case radial(center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat)
        case angular(center: UnitPoint, startAngle: Double, endAngle: Double)
        case elliptical(center: UnitPoint, startFraction: CGFloat, endFraction: CGFloat)
    }

    public struct Stop: Hashable, Sendable {
        public var color: Color.Resolved
        public var location: CGFloat
    }

    public enum TileMode: UInt8, Sendable { case clamp, repeated, mirror }

    public var kind: Kind
    public var stops: [Stop]
    /// Where the colours between the stops are mixed: a backend has to do it.
    public var colorSpace = Gradient.ColorSpace.perceptual
    public var linearColor = false
    public var tileMode = TileMode.clamp
    /// Canvas styles use the drawn path's box. Explicit GraphicsContext gradients use points.
    public var usesPathBounds = false
    /// Explicit drawing gradients define their coordinates in Canvas points.
    public var usesPoints = false

    /// Interpolates matching gradients (same kind and stop count): points, radii, angles and stop
    /// colors/locations; others jump to `b`.
    static func interpolate(_ a: ResolvedGradient, _ b: ResolvedGradient, _ t: Double) -> ResolvedGradient {
        guard a.stops.count == b.stops.count else { return b }
        func mix(_ x: CGFloat, _ y: CGFloat) -> CGFloat { x + (y - x) * CGFloat(t) }
        func point(_ p: UnitPoint, _ q: UnitPoint) -> UnitPoint { UnitPoint(x: mix(p.x, q.x), y: mix(p.y, q.y)) }
        var result = b
        switch (a.kind, b.kind) {
        case let (.linear(s0, e0), .linear(s1, e1)):
            result.kind = .linear(start: point(s0, s1), end: point(e0, e1))
        case let (.radial(c0, r0, R0), .radial(c1, r1, R1)):
            result.kind = .radial(center: point(c0, c1), startRadius: mix(r0, r1), endRadius: mix(R0, R1))
        case let (.angular(c0, s0, e0), .angular(c1, s1, e1)):
            result.kind = .angular(center: point(c0, c1), startAngle: s0 + (s1 - s0) * t, endAngle: e0 + (e1 - e0) * t)
        case let (.elliptical(c0, s0, e0), .elliptical(c1, s1, e1)):
            result.kind = .elliptical(center: point(c0, c1), startFraction: mix(s0, s1), endFraction: mix(e0, e1))
        default:
            return b
        }
        result.stops = zip(a.stops, b.stops).map { Stop(color: .interpolate($0.color, $1.color, t), location: mix($0.location, $1.location)) }
        return result
    }

    /// The average color, used where gradients can't be drawn (text).
    var averageColor: Color.Resolved {
        guard !stops.isEmpty else { return Color.Resolved(red: 0, green: 0, blue: 0, opacity: 0) }
        let count = Float(stops.count)
        return Color.Resolved(
            red: stops.map(\.color.red).reduce(0, +) / count,
            green: stops.map(\.color.green).reduce(0, +) / count,
            blue: stops.map(\.color.blue).reduce(0, +) / count,
            opacity: stops.map(\.color.opacity).reduce(0, +) / count
        )
    }
}

public struct Gradient: Hashable, Sendable {
    public struct Stop: Hashable, Sendable {
        public var color: Color
        public var location: CGFloat
        public init(color: Color, location: CGFloat) {
            self.color = color
            self.location = location
        }
    }

    public var stops: [Stop]
    var space = ColorSpace.perceptual

    public init(stops: [Stop]) { self.stops = stops }

    public init(colors: [Color]) {
        let count = max(colors.count - 1, 1)
        stops = colors.enumerated().map { Stop(color: $1, location: CGFloat($0) / CGFloat(count)) }
    }

    func resolve(in environment: EnvironmentValues) -> [ResolvedGradient.Stop] {
        stops.compactMap { stop -> ResolvedGradient.Stop? in
            guard stop.location.isFinite else {
                UnsupportedNotes.shared.add("Gradient: stop locations must be finite")
                return nil
            }
            return ResolvedGradient.Stop(color: stop.color.resolve(in: environment), location: min(max(stop.location, 0), 1))
        }.sorted { $0.location < $1.location }
    }
}

/// `Color.red.gradient`
public struct AnyGradient: Hashable, Sendable, ShapeStyle {
    private enum Source: Hashable, Sendable { case color(Color), gradient(Gradient) }
    private let source: Source
    private var space: Gradient.ColorSpace

    init(base: Color) {
        source = .color(base)
        space = .perceptual
    }

    public init(_ gradient: Gradient) {
        source = .gradient(gradient)
        space = gradient.space
    }

    public func colorSpace(_ space: Gradient.ColorSpace) -> Self {
        var copy = self
        copy.space = space
        return copy
    }

    public func _resolvePaint(in environment: EnvironmentValues) -> ResolvedPaint {
        let color: Color.Resolved
        switch source {
        case .gradient(let gradient):
            return LinearGradient(gradient: gradient.colorSpace(space), startPoint: .top, endPoint: .bottom)._resolvePaint(in: environment)
        case .color(let base): color = base.resolve(in: environment)
        }
        var lighter = color
        lighter.red = min(1, color.red + 0.12)
        lighter.green = min(1, color.green + 0.12)
        lighter.blue = min(1, color.blue + 0.12)
        var darker = color
        darker.red = max(0, color.red - 0.08)
        darker.green = max(0, color.green - 0.08)
        darker.blue = max(0, color.blue - 0.08)
        return .gradient(ResolvedGradient(kind: .linear(start: .top, end: .bottom), stops: [
            .init(color: lighter, location: 0), .init(color: darker, location: 1),
        ], colorSpace: space))
    }
}

extension Color {
    public var gradient: AnyGradient { AnyGradient(base: self) }
}

public struct LinearGradient: ShapeStyle {
    let gradient: Gradient
    let startPoint: UnitPoint
    let endPoint: UnitPoint

    public init(gradient: Gradient, startPoint: UnitPoint, endPoint: UnitPoint) {
        self.gradient = gradient
        self.startPoint = startPoint
        self.endPoint = endPoint
    }

    public init(colors: [Color], startPoint: UnitPoint, endPoint: UnitPoint) {
        self.init(gradient: Gradient(colors: colors), startPoint: startPoint, endPoint: endPoint)
    }

    public init(stops: [Gradient.Stop], startPoint: UnitPoint, endPoint: UnitPoint) {
        self.init(gradient: Gradient(stops: stops), startPoint: startPoint, endPoint: endPoint)
    }

    public func _resolvePaint(in environment: EnvironmentValues) -> ResolvedPaint {
        .gradient(ResolvedGradient(kind: .linear(start: startPoint, end: endPoint), stops: gradient.resolve(in: environment), colorSpace: gradient.space))
    }
}

public struct RadialGradient: ShapeStyle {
    let gradient: Gradient
    let center: UnitPoint
    let startRadius: CGFloat
    let endRadius: CGFloat

    public init(gradient: Gradient, center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) {
        self.gradient = gradient
        self.center = center
        self.startRadius = startRadius
        self.endRadius = endRadius
    }

    public init(stops: [Gradient.Stop], center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) {
        self.init(gradient: Gradient(stops: stops), center: center, startRadius: startRadius, endRadius: endRadius)
    }

    public init(colors: [Color], center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) {
        self.init(gradient: Gradient(colors: colors), center: center, startRadius: startRadius, endRadius: endRadius)
    }

    public func _resolvePaint(in environment: EnvironmentValues) -> ResolvedPaint {
        .gradient(ResolvedGradient(kind: .radial(center: center, startRadius: startRadius, endRadius: endRadius), stops: gradient.resolve(in: environment), colorSpace: gradient.space))
    }
}

public struct AngularGradient: ShapeStyle {
    let gradient: Gradient
    let center: UnitPoint
    let startAngle: Angle
    let endAngle: Angle

    public init(gradient: Gradient, center: UnitPoint, startAngle: Angle = .zero, endAngle: Angle = .degrees(360)) {
        self.gradient = gradient
        self.center = center
        self.startAngle = startAngle
        self.endAngle = endAngle
    }

    public init(colors: [Color], center: UnitPoint, startAngle: Angle = .zero, endAngle: Angle = .degrees(360)) {
        self.init(gradient: Gradient(colors: colors), center: center, startAngle: startAngle, endAngle: endAngle)
    }

    public init(stops: [Gradient.Stop], center: UnitPoint, startAngle: Angle = .zero, endAngle: Angle = .degrees(360)) {
        self.init(gradient: Gradient(stops: stops), center: center, startAngle: startAngle, endAngle: endAngle)
    }

    public init(gradient: Gradient, center: UnitPoint, angle: Angle = .zero) {
        self.init(gradient: gradient, center: center, startAngle: angle, endAngle: .degrees(angle.degrees + 360))
    }

    public init(colors: [Color], center: UnitPoint, angle: Angle = .zero) {
        self.init(gradient: Gradient(colors: colors), center: center, angle: angle)
    }

    public init(stops: [Gradient.Stop], center: UnitPoint, angle: Angle = .zero) {
        self.init(gradient: Gradient(stops: stops), center: center, angle: angle)
    }

    public func _resolvePaint(in environment: EnvironmentValues) -> ResolvedPaint {
        .gradient(ResolvedGradient(kind: .angular(center: center, startAngle: startAngle.degrees, endAngle: endAngle.degrees), stops: gradient.resolve(in: environment), colorSpace: gradient.space))
    }
}

public struct EllipticalGradient: ShapeStyle {
    let gradient: Gradient
    let center: UnitPoint
    let startRadiusFraction: CGFloat
    let endRadiusFraction: CGFloat

    public init(gradient: Gradient, center: UnitPoint = .center, startRadiusFraction: CGFloat = 0, endRadiusFraction: CGFloat = 0.5) {
        self.gradient = gradient
        self.center = center
        self.startRadiusFraction = startRadiusFraction
        self.endRadiusFraction = endRadiusFraction
    }

    public init(colors: [Color], center: UnitPoint = .center, startRadiusFraction: CGFloat = 0, endRadiusFraction: CGFloat = 0.5) {
        self.init(gradient: Gradient(colors: colors), center: center, startRadiusFraction: startRadiusFraction, endRadiusFraction: endRadiusFraction)
    }

    public init(stops: [Gradient.Stop], center: UnitPoint = .center, startRadiusFraction: CGFloat = 0, endRadiusFraction: CGFloat = 0.5) {
        self.init(gradient: Gradient(stops: stops), center: center, startRadiusFraction: startRadiusFraction, endRadiusFraction: endRadiusFraction)
    }

    public func _resolvePaint(in environment: EnvironmentValues) -> ResolvedPaint {
        .gradient(ResolvedGradient(kind: .elliptical(center: center, startFraction: startRadiusFraction, endFraction: endRadiusFraction), stops: gradient.resolve(in: environment), colorSpace: gradient.space))
    }
}

extension ShapeStyle where Self == EllipticalGradient {
    public static func ellipticalGradient(_ gradient: Gradient, center: UnitPoint = .center, startRadiusFraction: CGFloat = 0,
                                          endRadiusFraction: CGFloat = 0.5) -> EllipticalGradient {
        EllipticalGradient(gradient: gradient, center: center, startRadiusFraction: startRadiusFraction, endRadiusFraction: endRadiusFraction)
    }

    public static func ellipticalGradient(colors: [Color], center: UnitPoint = .center, startRadiusFraction: CGFloat = 0,
                                          endRadiusFraction: CGFloat = 0.5) -> EllipticalGradient {
        EllipticalGradient(colors: colors, center: center, startRadiusFraction: startRadiusFraction, endRadiusFraction: endRadiusFraction)
    }

    public static func ellipticalGradient(stops: [Gradient.Stop], center: UnitPoint = .center, startRadiusFraction: CGFloat = 0,
                                          endRadiusFraction: CGFloat = 0.5) -> EllipticalGradient {
        EllipticalGradient(stops: stops, center: center, startRadiusFraction: startRadiusFraction, endRadiusFraction: endRadiusFraction)
    }
}

/// A translucent surface that can sample the backdrop when drawn as a shape fill.
public struct Material: ShapeStyle, Hashable {
    let opacity: Float
    let thickness: UInt8
    var appearance: MaterialActiveAppearance? = nil

    public static let ultraThin = Material(opacity: 0.35, thickness: 0)
    public static let thin = Material(opacity: 0.5, thickness: 1)
    public static let regular = Material(opacity: 0.7, thickness: 2)
    public static let thick = Material(opacity: 0.85, thickness: 3)
    public static let ultraThick = Material(opacity: 0.95, thickness: 4)
    public static let bar = Material(opacity: 0.8, thickness: 5)
    public static let ultraThinMaterial = ultraThin, thinMaterial = thin, regularMaterial = regular, thickMaterial = thick, ultraThickMaterial = ultraThick

    public func materialActiveAppearance(_ appearance: MaterialActiveAppearance) -> Material {
        var copy = self
        copy.appearance = appearance
        return copy
    }

    public func _resolvePaint(in environment: EnvironmentValues) -> ResolvedPaint {
        if !environment.accessibilityReduceTransparency &&
            (appearance != nil || environment.materialActiveAppearance != .automatic || environment._isWindowMaterial) {
            UnsupportedNotes.shared.add("Material: backdrop blur requires an eligible Flutter shape fill")
        }
        return .color(surface(in: environment).tint)
    }

    func surface(in environment: EnvironmentValues) -> (variant: UInt8, tint: Color.Resolved) {
        let windowActive = environment.appearsActive && environment.scenePhase == .active
        let active = switch appearance ?? environment.materialActiveAppearance {
        case .active: true
        case .inactive: false
        case .matchWindow: windowActive
        case .automatic: thickness == Material.bar.thickness || environment._isWindowMaterial ? windowActive : true
        }
        let dark = environment.colorScheme == .dark
        let alpha = active ? opacity : opacity + (1 - opacity) * 0.65
        let gray: Float = dark ? (active ? 0.17 : 0.22) : (active ? 0.96 : 0.89)
        let tint = Color.Resolved(red: gray, green: gray, blue: min(1, gray + 0.01),
                                  opacity: environment.accessibilityReduceTransparency ? 1 : alpha)
        return (0x80 | thickness | (active ? 0 : 0x40), tint)
    }
}

extension ShapeStyle where Self == Material {
    public static var ultraThinMaterial: Material { .ultraThinMaterial }
    public static var thinMaterial: Material { .thinMaterial }
    public static var regularMaterial: Material { .regularMaterial }
    public static var thickMaterial: Material { .thickMaterial }
    public static var ultraThickMaterial: Material { .ultraThickMaterial }
    public static var bar: Material { .bar }
}

extension ShapeStyle where Self == LinearGradient {
    public static func linearGradient(stops: [Gradient.Stop], startPoint: UnitPoint, endPoint: UnitPoint) -> LinearGradient {
        LinearGradient(stops: stops, startPoint: startPoint, endPoint: endPoint)
    }
    public static func linearGradient(_ gradient: Gradient, startPoint: UnitPoint, endPoint: UnitPoint) -> LinearGradient {
        LinearGradient(gradient: gradient, startPoint: startPoint, endPoint: endPoint)
    }
    public static func linearGradient(colors: [Color], startPoint: UnitPoint, endPoint: UnitPoint) -> LinearGradient {
        LinearGradient(colors: colors, startPoint: startPoint, endPoint: endPoint)
    }
}

extension ShapeStyle where Self == RadialGradient {
    public static func radialGradient(_ gradient: Gradient, center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) -> RadialGradient {
        RadialGradient(gradient: gradient, center: center, startRadius: startRadius, endRadius: endRadius)
    }
    public static func radialGradient(stops: [Gradient.Stop], center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) -> RadialGradient {
        RadialGradient(stops: stops, center: center, startRadius: startRadius, endRadius: endRadius)
    }
    public static func radialGradient(colors: [Color], center: UnitPoint, startRadius: CGFloat, endRadius: CGFloat) -> RadialGradient {
        RadialGradient(colors: colors, center: center, startRadius: startRadius, endRadius: endRadius)
    }
}

extension ShapeStyle where Self == AngularGradient {
    public static func angularGradient(_ gradient: Gradient, center: UnitPoint, startAngle: Angle, endAngle: Angle) -> AngularGradient {
        AngularGradient(gradient: gradient, center: center, startAngle: startAngle, endAngle: endAngle)
    }
    public static func angularGradient(colors: [Color], center: UnitPoint, startAngle: Angle, endAngle: Angle) -> AngularGradient {
        AngularGradient(colors: colors, center: center, startAngle: startAngle, endAngle: endAngle)
    }
    public static func angularGradient(stops: [Gradient.Stop], center: UnitPoint, startAngle: Angle, endAngle: Angle) -> AngularGradient {
        AngularGradient(stops: stops, center: center, startAngle: startAngle, endAngle: endAngle)
    }
    public static func conicGradient(_ gradient: Gradient, center: UnitPoint, angle: Angle = .zero) -> AngularGradient {
        AngularGradient(gradient: gradient, center: center, angle: angle)
    }
    public static func conicGradient(colors: [Color], center: UnitPoint, angle: Angle = .zero) -> AngularGradient {
        AngularGradient(colors: colors, center: center, angle: angle)
    }
    public static func conicGradient(stops: [Gradient.Stop], center: UnitPoint, angle: Angle = .zero) -> AngularGradient {
        AngularGradient(stops: stops, center: center, angle: angle)
    }
}

/// `style.opacity(0.5)` for any shape style.
public struct _OpacityShapeStyle<Base: ShapeStyle>: ShapeStyle {
    let base: Base
    let opacity: Double

    public func _resolvePaint(in environment: EnvironmentValues) -> ResolvedPaint {
        base._resolvePaint(in: environment).withOpacity(opacity)
    }
}

extension ShapeStyle {
    public func opacity(_ opacity: Double) -> _OpacityShapeStyle<Self> { _OpacityShapeStyle(base: self, opacity: opacity) }
}

// Gradients used directly as views fill their frame (like Color).
extension LinearGradient: View {
    public var body: some View { Rectangle().fill(self) }
}

extension RadialGradient: View {
    public var body: some View { Rectangle().fill(self) }
}

extension AngularGradient: View {
    public var body: some View { Rectangle().fill(self) }
}

extension EllipticalGradient: View {
    public var body: some View { Rectangle().fill(self) }
}

// MARK: - Stroke style

public struct StrokeStyle: Hashable, Sendable {
    public var lineWidth: CGFloat
    public var lineCap: LineCap
    public var lineJoin: LineJoin
    public var miterLimit: CGFloat
    public var dash: [CGFloat]
    public var dashPhase: CGFloat

    public enum LineCap: Hashable, Sendable { case butt, round, square }
    public enum LineJoin: Hashable, Sendable { case miter, round, bevel }

    public init(lineWidth: CGFloat = 1, lineCap: LineCap = .butt, lineJoin: LineJoin = .miter, miterLimit: CGFloat = 10, dash: [CGFloat] = [], dashPhase: CGFloat = 0) {
        self.lineWidth = lineWidth
        self.lineCap = lineCap
        self.lineJoin = lineJoin
        self.miterLimit = miterLimit
        self.dash = dash
        self.dashPhase = dashPhase
    }

    /// Apple's spelling: CoreGraphics line caps and joins.
    @_disfavoredOverload
    public init(lineWidth: CGFloat = 1, lineCap: CGLineCap, lineJoin: CGLineJoin = .miter, miterLimit: CGFloat = 10, dash: [CGFloat] = [], dashPhase: CGFloat = 0) {
        let cap: LineCap = switch lineCap { case .round: .round; case .square: .square; default: .butt }
        let join: LineJoin = switch lineJoin { case .round: .round; case .bevel: .bevel; default: .miter }
        self.init(lineWidth: lineWidth, lineCap: cap, lineJoin: join, miterLimit: miterLimit, dash: dash, dashPhase: dashPhase)
    }
}
