import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Context copies share a drawing destination. The state that subsequent draws use belongs to each copy.
public struct GraphicsContext {

    public enum Shading {
        case color(Color)
        case _style(AnyShapeStyle)
        case _gradient(Gradient, ResolvedGradient.Kind, GradientOptions)
        case _shader(Shader, CGRect)

        public static var foreground: Shading { .style(ForegroundStyle()) }

        public static func meshGradient(_ mesh: MeshGradient) -> Shading { .style(mesh) }

        public static func shader(_ shader: Shader, bounds: CGRect = .zero) -> Shading { ._shader(shader, bounds) }

        public static func style<S: ShapeStyle>(_ style: S) -> Shading {
            if let erased = style as? AnyShapeStyle { return ._style(erased) }
            return ._style(AnyShapeStyle(style))
        }

        public static func color(_ space: Color.RGBColorSpace = .sRGB, red: Double, green: Double, blue: Double, opacity: Double = 1) -> Shading {
            .color(Color(space, red: red, green: green, blue: blue, opacity: opacity))
        }

        public static func color(_ space: Color.RGBColorSpace = .sRGB, white: Double, opacity: Double = 1) -> Shading {
            .color(Color(space, white: white, opacity: opacity))
        }

        public static func linearGradient(_ gradient: Gradient, startPoint: CGPoint, endPoint: CGPoint, options: GradientOptions = []) -> Shading {
            ._gradient(gradient, .linear(start: UnitPoint(x: startPoint.x, y: startPoint.y), end: UnitPoint(x: endPoint.x, y: endPoint.y)), options)
        }

        public static func radialGradient(_ gradient: Gradient, center: CGPoint, startRadius: CGFloat, endRadius: CGFloat, options: GradientOptions = []) -> Shading {
            ._gradient(gradient, .radial(center: UnitPoint(x: center.x, y: center.y), startRadius: startRadius, endRadius: endRadius), options)
        }

        public static func conicGradient(_ gradient: Gradient, center: CGPoint, angle: Angle = .zero, options: GradientOptions = []) -> Shading {
            ._gradient(gradient, .angular(center: UnitPoint(x: center.x, y: center.y), startAngle: angle.degrees, endAngle: angle.degrees + 360), options)
        }

        func resolve(in environment: EnvironmentValues) -> ResolvedPaint {
            switch self {
            case .color(let color): return .color(color.resolve(in: environment))
            case ._style(let style):
                let paint = style._resolvePaint(in: environment)
                guard case .gradient(var gradient) = paint else { return paint }
                gradient.usesPathBounds = true
                return .gradient(gradient)
            case let ._gradient(gradient, kind, options):
                if !options.subtracting([.linearColor, .repeat, .mirror]).isEmpty {
                    UnsupportedNotes.shared.add("GraphicsContext: unknown gradient options")
                }
                let tile: ResolvedGradient.TileMode = options.contains(.mirror) ? .mirror : options.contains(.repeat) ? .repeated : .clamp
                return .gradient(ResolvedGradient(kind: kind, stops: gradient.resolve(in: environment), colorSpace: gradient.space,
                                                  linearColor: options.contains(.linearColor), tileMode: tile, usesPoints: true))
            case let ._shader(shader, bounds):
                return shader._resolvePaint(in: environment, bounds: bounds)
            }
        }
    }

    public struct GradientOptions: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let linearColor = Self(rawValue: 1)
        public static let `repeat` = Self(rawValue: 2)
        public static let mirror = Self(rawValue: 4)
    }

    public struct ClipOptions: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let inverse = Self(rawValue: 1)
    }

    public struct BlurOptions: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let opaque = Self(rawValue: 1)
        public static let dithersResult = Self(rawValue: 2)
    }

    public struct ShadowOptions: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let shadowOnly = Self(rawValue: 1)
        public static let shadowAbove = Self(rawValue: 2)
        public static let invertsAlpha = Self(rawValue: 4)
        public static let disablesGroup = Self(rawValue: 8)
    }

    public struct FilterOptions: OptionSet, Sendable {
        public let rawValue: UInt32
        public init(rawValue: UInt32) { self.rawValue = rawValue }
        public static let linearColor = Self(rawValue: 1)
    }

    public struct Filter: Sendable {
        enum Kind: Sendable {
            case multiply(Color, alphaOnly: Bool)
            case blur(CGFloat, BlurOptions)
            case shadow(Color, CGFloat, CGSize, BlendMode, ShadowOptions)
            case projection(ProjectionTransform)
            case shader(Shader, ResolvedShaderEffect.Kind, CGSize)
            case colorMatrix(ColorMatrix, isPremultiplied: Bool)
        }
        let kind: Kind

        public static func blur(radius: CGFloat, options: BlurOptions = []) -> Filter {
            Filter(kind: .blur(radius, options))
        }

        public static func shadow(color: Color = Color(white: 0, opacity: 0.33), radius: CGFloat, x: CGFloat = 0, y: CGFloat = 0,
                                  blendMode: BlendMode = .normal, options: ShadowOptions = []) -> Filter {
            Filter(kind: .shadow(color, radius, CGSize(width: x, height: y), blendMode, options))
        }

        public static func projectionTransform(_ matrix: ProjectionTransform) -> Filter {
            Filter(kind: .projection(matrix))
        }

        public static func colorMatrix(_ matrix: ColorMatrix) -> Filter {
            colorMatrix(matrix, isPremultiplied: false)
        }

        public static func colorMatrix(_ matrix: ColorMatrix, isPremultiplied: Bool) -> Filter {
            Filter(kind: .colorMatrix(matrix, isPremultiplied: isPremultiplied))
        }

        public static func colorShader(_ shader: Shader) -> Filter { Filter(kind: .shader(shader, .colorShader, .zero)) }

        public static func distortionShader(_ shader: Shader, maxSampleOffset: CGSize) -> Filter {
            Filter(kind: .shader(shader, .distortionShader, maxSampleOffset))
        }

        public static func layerShader(_ shader: Shader, maxSampleOffset: CGSize) -> Filter {
            Filter(kind: .shader(shader, .layerShader, maxSampleOffset))
        }
    }

    private var recorder: DrawingRecorder
    private var state = DrawingState()
    public var environment: EnvironmentValues
    public var transform: CGAffineTransform {
        get { state.transform }
        set { state.transform = newValue }
    }
    public var opacity: Double {
        get { state.opacity }
        set { state.opacity = newValue }
    }
    public var blendMode: BlendMode = .normal {
        didSet { state.blendMode = blendMode.drawingMode }
    }

    init(recorder: DrawingRecorder, environment: EnvironmentValues) {
        self.recorder = recorder
        self.environment = environment
    }

    public mutating func translateBy(x: CGFloat, y: CGFloat) { transform = transform.translatedBy(x: x, y: y) }
    public mutating func scaleBy(x: CGFloat, y: CGFloat) { transform = transform.scaledBy(x: x, y: y) }
    public mutating func rotate(by angle: Angle) { transform = transform.rotated(by: CGFloat(angle.radians)) }
    public mutating func concatenate(_ matrix: CGAffineTransform) { transform = matrix.concatenating(transform) }

    public mutating func clip(to path: Path, style: FillStyle = FillStyle(), options: ClipOptions = []) {
        // The clip stays in canvas coordinates when the user space subsequently changes.
        var clip = path.applying(transform)
        clip._usesEvenOddFill = style.isEOFilled
        state.clips.append(.init(path: clip, inverse: options.contains(.inverse), antialiased: style.isAntialiased))
    }

    public var clipBoundingRect: CGRect {
        let inverse = transform.inverted()
        var bounds = CGRect(origin: .zero, size: recorder.size).applying(inverse)
        for clip in state.clips where !clip.inverse {
            bounds = bounds.intersection(clip.path.applying(inverse).boundingRect)
        }
        return bounds
    }

    public mutating func addFilter(_ filter: Filter, options: FilterOptions = []) {
        switch filter.kind {
        case .colorMatrix, .multiply: break
        default:
            if !options.isEmpty { UnsupportedNotes.shared.add("GraphicsContext: linear color filter") }
        }
        switch filter.kind {
        case let .multiply(color, alphaOnly):
            let c = color.resolve(in: environment)
            var m = ColorMatrix()
            if alphaOnly {
                // Tint the source alpha with the supplied straight RGB.
                (m.r1, m.g2, m.b3) = (0, 0, 0)
                (m.r5, m.g5, m.b5) = (c.red, c.green, c.blue)
            } else {
                (m.r1, m.g2, m.b3) = (c.red, c.green, c.blue)
            }
            m.a4 = c.opacity
            addFilter(.colorMatrix(m), options: options)
        case let .blur(radius, flags):
            if flags.contains(.dithersResult) { UnsupportedNotes.shared.add("GraphicsContext: blur dithering") }
            if radius > 0 { state.filters.append(.blur(radius: radius, opaque: flags.contains(.opaque))) }
        case let .shadow(color, radius, offset, blend, flags):
            if !flags.subtracting([.shadowOnly, .shadowAbove, .invertsAlpha, .disablesGroup]).isEmpty {
                UnsupportedNotes.shared.add("GraphicsContext: unknown shadow options")
            }
            let blendMode: _SwiftUICore.BlendMode = blend == .plusDarker ? .normal : blend.drawingMode
            if blend == .plusDarker { UnsupportedNotes.shared.add("GraphicsContext: plusDarker on a shadow filter") }
            state.filters.append(.shadow(ResolvedShadow(color: color.resolve(in: environment), radius: max(0, radius), offset: offset,
                                                        drawingOptions: flags, drawingBlendMode: blendMode)))
        case .projection(let matrix):
            state.filters.append(.projection(matrix))
        case let .shader(shader, kind, offset):
            if let effect = ResolvedShaderEffect.resolve(shader, kind: kind, offset: offset, in: environment, use: "GraphicsContext.\(kind)") {
                state.filters.append(.shaderEffect([effect]))
            }
        case let .colorMatrix(matrix, isPremultiplied):
            if !options.subtracting(.linearColor).isEmpty { UnsupportedNotes.shared.add("GraphicsContext.colorMatrix: unknown filter options") }
            guard matrix != ColorMatrix() else { return }
            guard matrix._rowMajor.allSatisfy(\.isFinite) else {
                UnsupportedNotes.shared.add("GraphicsContext.colorMatrix: matrix components must be finite")
                return
            }
            state.filters.append(.colorMatrix(matrix, isPremultiplied: isPremultiplied, linear: options.contains(.linearColor)))
        }
    }

    public func drawLayer(content: (inout GraphicsContext) throws -> Void) rethrows {
        var child = self
        child.recorder = DrawingRecorder(size: recorder.size, services: recorder.services)
        child.blendMode = .normal
        child.state = DrawingState(transform: transform)
        try content(&child)
        recorder.append(.layer(child.recorder.commands), state: state)
    }

    public func fill(_ path: Path, with shading: Shading, style: FillStyle = FillStyle()) {
        var path = path
        path._usesEvenOddFill = style.isEOFilled
        path._isAntialiased = style.isAntialiased
        recorder.append(.fill(path, shading.resolve(in: environment)), state: state)
    }

    public func stroke(_ path: Path, with shading: Shading, lineWidth: CGFloat = 1) {
        stroke(path, with: shading, style: StrokeStyle(lineWidth: lineWidth))
    }

    public func stroke(_ path: Path, with shading: Shading, style: StrokeStyle) {
        recorder.append(.stroke(path, shading.resolve(in: environment), style), state: state)
    }

    public struct ResolvedImage {
        fileprivate var image: _SwiftUICore.ResolvedImage
        public let size: CGSize
        public let baseline: CGFloat
        public var shading: Shading?
    }

    @MainActor public func resolve(_ image: Image) -> ResolvedImage {
        var resolved = image.resolve(in: environment)
        // Canvas measures symbol ink, including for a non-resizable point draw.
        // Use the same box here and when the backend paints the recorded image.
        if case .system = resolved.source { resolved.isResizable = true }
        let size = recorder.services.imageSize(resolved)
        let baseline = recorder.services.imageBaseline(resolved)
        return ResolvedImage(image: resolved, size: size, baseline: baseline ?? size.height)
    }

    @MainActor public func draw(_ image: Image, at point: CGPoint, anchor: UnitPoint = .center) {
        draw(resolve(image), at: point, anchor: anchor)
    }

    public func draw(_ image: ResolvedImage, at point: CGPoint, anchor: UnitPoint = .center) {
        let origin = CGPoint(x: point.x - anchor.x * image.size.width, y: point.y - anchor.y * image.size.height)
        draw(image, in: CGRect(origin: origin, size: image.size))
    }

    @MainActor public func draw(_ image: Image, in rect: CGRect, style: FillStyle = FillStyle()) {
        draw(resolve(image), in: rect, style: style)
    }

    public func draw(_ image: ResolvedImage, in rect: CGRect, style: FillStyle = FillStyle()) {
        var resolved = image.image
        if let shading = image.shading {
            let paint = shading.resolve(in: environment)
            if case .gradient = paint { UnsupportedNotes.shared.add("GraphicsContext: gradient image shading") }
            resolved.tint = paint.colorValue
            // An explicit shading replaces the source palette, even for a filled symbol.
            resolved.paletteColors = []
            resolved.renderingMode = .monochrome
            resolved.hasNonColorSymbolStyles = false
        }
        if !style.isAntialiased { UnsupportedNotes.shared.add("GraphicsContext: image without antialiasing") }
        resolved.isResizable = true
        recorder.append(.image(resolved, rect), state: state)
    }

    public struct ResolvedText {
        fileprivate let text: _SwiftUICore.ResolvedText
        fileprivate let services: any PlatformServices
        fileprivate let environment: EnvironmentValues
        public var shading: Shading { didSet { hasExplicitShading = true } }
        fileprivate var hasExplicitShading = false

        @MainActor public func measure(in size: CGSize) -> CGSize {
            services.measureText(text, proposal: ProposedViewSize(size))
        }

        @MainActor public func firstBaseline(in size: CGSize) -> CGFloat {
            services.textBaselines(text, width: size.width)?.first ?? services.firstBaseline(of: text)
        }

        @MainActor public func lastBaseline(in size: CGSize) -> CGFloat {
            services.textBaselines(text, width: size.width)?.last ?? services.firstBaseline(of: text)
        }

        fileprivate var painted: _SwiftUICore.ResolvedText {
            guard hasExplicitShading else { return text }
            var result = text
            let paint = shading.resolve(in: environment)
            result.gradient = nil
            result.customPaint = nil
            switch paint {
            case .gradient(let gradient):
                result.gradient = gradient
                result.color = paint.colorValue
            case .color(let color): result.color = color
            case .shader, .mesh, .image: result.customPaint = paint
            }
            return result
        }
    }

    public func resolve(_ text: Text) -> ResolvedText {
        let resolved = text.resolve(in: environment)
        let shading: Shading = .color(Color(_light: resolved.color, dark: resolved.color))
        return ResolvedText(text: resolved, services: recorder.services, environment: environment, shading: shading)
    }

    public func draw(_ text: Text, at point: CGPoint, anchor: UnitPoint = .center) {
        recorder.append(.text(text.resolve(in: environment), point, anchor), state: state)
    }

    public func draw(_ text: ResolvedText, at point: CGPoint, anchor: UnitPoint = .center) {
        recorder.append(.text(text.painted, point, anchor), state: state)
    }

    public func draw(_ text: Text, in rect: CGRect) {
        recorder.append(.textBox(text.resolve(in: environment), rect), state: state)
    }

    public func draw(_ text: ResolvedText, in rect: CGRect) {
        recorder.append(.textBox(text.painted, rect), state: state)
    }

    func record(_ paragraph: MeasuredTextParagraph, clips: [CGRect]?, options: Text.Layout.DrawingOptions) {
        if !options.isEmpty { UnsupportedNotes.shared.add("Text.Layout.DrawingOptions: Flutter uses fixed glyph positioning precision") }
        recorder.append(.measuredText(paragraph, clips), state: state)
    }
}

/// A change of state replaces the previous state, including when an earlier copy draws again.
/// Consecutive primitives with the same state need only one record.
public struct DrawingState: Equatable, Sendable {
    public struct Clip: Equatable, Sendable {
        public let path: Path
        public let inverse: Bool
        public let antialiased: Bool
    }
    public enum Filter: Equatable, Sendable {
        case blur(radius: CGFloat, opaque: Bool)
        case shadow(ResolvedShadow)
        case projection(ProjectionTransform)
        case shaderEffect([ResolvedShaderEffect])
        case colorMatrix(ColorMatrix, isPremultiplied: Bool, linear: Bool)
    }
    public var transform = CGAffineTransform.identity
    public var opacity: Double = 1
    public var blendMode: BlendMode = .normal
    public var clips: [Clip] = []
    public var filters: [Filter] = []
}

final class DrawingRecorder {
    let size: CGSize
    let services: any PlatformServices
    private var last = DrawingState()
    private(set) var commands: [DrawCommand] = []

    init(size: CGSize, services: any PlatformServices) {
        self.size = size
        self.services = services
    }

    func append(_ command: DrawCommand, state: DrawingState) {
        if state != last {
            commands.append(.state(state))
            last = state
        }
        commands.append(command)
    }
}

public enum DrawCommand: Equatable, Sendable {
    case state(DrawingState)
    case fill(Path, ResolvedPaint)
    case stroke(Path, ResolvedPaint, StrokeStyle)
    case text(ResolvedText, CGPoint, UnitPoint)
    case textBox(ResolvedText, CGRect)
    case measuredText(MeasuredTextParagraph, [CGRect]?)
    case image(ResolvedImage, CGRect)
    case layer([DrawCommand])
}

extension Array where Element == DrawCommand {
    /// The older native backends receive the same pretransformed paths and points as before.
    public var legacyDrawing: [DrawCommand] {
        var state = DrawingState()
        func paint(_ value: ResolvedPaint) -> ResolvedPaint {
            if case .gradient(let gradient) = value, gradient.linearColor || gradient.tileMode != .clamp {
                UnsupportedNotes.shared.add("GraphicsContext: gradient options require the Flutter renderer")
            }
            return value.withOpacity(state.opacity)
        }
        return compactMap { command in
            switch command {
            case .state(let next):
                state = next
                if !state.clips.isEmpty || !state.filters.isEmpty || state.blendMode != .normal {
                    UnsupportedNotes.shared.add("GraphicsContext: clipping, filters or blend mode")
                }
                return nil
            case let .fill(path, color): return .fill(path.applying(state.transform), paint(color))
            case let .stroke(path, color, style): return .stroke(path.applying(state.transform), paint(color), style)
            case let .text(text, point, anchor):
                if text.customPaint != nil || text.runs.contains(where: { $0.customPaint != nil }) {
                    UnsupportedNotes.shared.add("GraphicsContext: mesh, shader and image text paint require the Flutter renderer")
                }
                return .text(text, point.applying(state.transform), anchor)
            case .measuredText:
                UnsupportedNotes.shared.add("TextRenderer: measured text drawing requires Flutter")
                return nil
            case .textBox, .image, .layer:
                UnsupportedNotes.shared.add("GraphicsContext: text rectangle, image or layer")
                return nil
            }
        }
    }
}

public struct Canvas<Symbols: View>: View {
    public let renderer: @MainActor (inout GraphicsContext, CGSize) -> Void
    public let isOpaque: Bool
    public let colorMode: ColorRenderingMode
    public let rendersAsynchronously: Bool

    public var body: Never { primitiveBody(Self.self) }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let inputs = inputs.with(path: "Canvas")
        let geometry = inputs.geometry
        let environment = inputs.environment
        let services = inputs.services
        // Moving an unchanged canvas is a frame update. Only its size is an input to the renderer.
        let size = Attribute<CGSize>(inputs.subgraph, isEqual: { $0 == $1 }) { geometry.value.size }
        let content = makeObservedAttribute(inputs.subgraph, of: RenderContent.self, isEqual: { $0 == $1 }) {
            let canvas = view.attribute.value
            if canvas.isOpaque { UnsupportedNotes.shared.add("Canvas: opaque rendering optimization") }
            if canvas.colorMode != .nonLinear { UnsupportedNotes.shared.add("Canvas: linear color mode") }
            if canvas.rendersAsynchronously { UnsupportedNotes.shared.add("Canvas: asynchronous rendering") }
            let recorder = DrawingRecorder(size: size.value, services: services)
            var context = GraphicsContext(recorder: recorder, environment: environment.value)
            canvas.renderer(&context, size.value)
            return .drawing(recorder.commands)
        }
        inputs.makePlatformNode(content: content)
        let tracer = inputs.tracer
        let path = inputs.path
        return _ViewOutputs(layout: inputs.makeLayoutAttribute { FlexibleLayoutComputer(path: path, tracer: tracer) })
    }
}

extension Canvas where Symbols == EmptyView {
    public init(opaque: Bool = false, colorMode: ColorRenderingMode = .nonLinear, rendersAsynchronously: Bool = false, renderer: @escaping @MainActor (inout GraphicsContext, CGSize) -> Void) {
        self.renderer = renderer
        self.isOpaque = opaque
        self.colorMode = colorMode
        self.rendersAsynchronously = rendersAsynchronously
    }
}

public enum ColorRenderingMode: Sendable { case nonLinear, linear, extendedLinear }
