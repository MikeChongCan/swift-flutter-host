import Foundation
import CoreTransferable
import UniformTypeIdentifiers
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public struct ResolvedImage: Hashable, Sendable {
    public enum Source: Hashable, Sendable {
        case system(String)
        case named(String)
        /// A platform image object (NSImage, CGImage, ...) created by a backend initializer.
        case platform(PlatformImage)
    }

    public var source: Source
    public var isResizable: Bool
    public var capInsets = EdgeInsets()
    public var resizingMode: Image.ResizingMode = .stretch
    /// Symbol point size (from the font) for SF Symbols.
    public var pointSize: CGFloat
    public var weight: Font.Weight
    public var tint: Color.Resolved?
    /// Symbol scale (`imageScale`); the point size stays the font's.
    public var scale: Image.Scale = .medium
    public var layoutDirection: LayoutDirection = .leftToRight
    /// Variable-value symbols: layers above the value are drawn dimmed (0...1).
    public var variableValue: Double?
    /// Drawn as a placeholder shape (`redacted(reason:)`), in this color.
    public var redactedColor: Color.Resolved? = nil
    /// Symbol rendering (`symbolRenderingMode`); nil is monochrome in the tint.
    public var renderingMode: SymbolRenderingMode? = nil
    public var symbolColorMode: SymbolColorRenderingMode? = nil
    public var symbolValueMode: SymbolVariableValueMode? = nil
    /// Hierarchical/palette colors (from `foregroundStyle(_:_:)` levels).
    public var paletteColors: [Color.Resolved] = []
    public var hasNonColorSymbolStyles = false
    public var symbolOpacity: Float = 1
    /// Symbol effects to run (`symbolEffect`).
    public var symbolEffects: [_SymbolEffectRequest] = []
    @_spi(FlutterBackend) public var ignoresSymbolTransition = false
    @_spi(FlutterBackend) public var drawsSymbolTransition = false
    @_spi(FlutterBackend) public var separatesSymbolLayers = false
    @_spi(FlutterBackend) public var hidesTransitionSymbol = false
    public var contentTransition = ContentTransition.interpolate
    /// What the app calls the picture for a screen reader (nil: its name says it), and whether it is only decoration.
    public var accessibilityLabel: String?
    public var isDecorative = false
    /// The backend names a symbol in the view's language when the app supplies no label.
    @_spi(FlutterBackend) public fileprivate(set) var symbolLocale: Locale?

    /// The one color a backend draws a symbol in when its symbols are single-color glyphs. With a palette that is the
    /// mark's, except in a filled shape (`checkmark.circle.fill`): its glyph is the shape with the mark cut out, so it
    /// takes the shape's color, the palette's second.
    public var glyphColor: Color.Resolved? {
        guard renderingMode != nil, renderingMode != .monochrome, let first = paletteColors.first else { return tint }
        if renderingMode == .palette, paletteColors.count > 1, case .system(let name) = source {
            let parts = name.split(separator: ".")
            if parts.count > 2, parts.last == "fill" { return paletteColors[1] }
        }
        return first
    }
}

/// An opaque platform image with its intrinsic size (compared by identity).
public struct PlatformImage: Hashable, @unchecked Sendable {
    public let object: AnyObject
    public let size: CGSize

    public init(object: AnyObject, size: CGSize) {
        self.object = object
        self.size = size
    }

    public static func == (lhs: PlatformImage, rhs: PlatformImage) -> Bool { lhs.object === rhs.object }
    public func hash(into hasher: inout Hasher) { hasher.combine(ObjectIdentifier(object)) }
}

/// Sendable as Apple's is: its source never changes, and a platform image's object isn't mutated after it's made.
extension Image: @unchecked Sendable {}

extension Image: Transferable {
    public static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(importedContentType: .png, importing: importedImage)
        DataRepresentation(importedContentType: .jpeg, importing: importedImage)
    }

    private static func importedImage(_ data: Data) async throws -> Image {
        guard let file = _EncodedImage(data: data) else { throw CocoaError(.fileReadCorruptFile) }
        return await MainActor.run {
            let platform = ImageDecoder.backend?.decodeImage(data, scale: 1) ?? PlatformImage(object: file, size: file.size)
            return Image(_platformImage: platform)
        }
    }
}

public struct Image: Equatable {
    public enum Scale: Hashable, Sendable { case small, medium, large }
    public enum Interpolation: Hashable, Sendable { case none, low, medium, high }
    public enum Orientation: UInt8, CaseIterable, Hashable, Sendable { case up, upMirrored, down, downMirrored, left, leftMirrored, right, rightMirrored }

    /// An image from a platform image object (backends provide typed initializers).
    public init(_platformImage image: PlatformImage) {
        source = .platform(image)
        isTemplate = false
    }

    public func interpolation(_ interpolation: Interpolation) -> Image { _noteUnsupported(self, interpolation == .none) }
    public func antialiased(_ isAntialiased: Bool) -> Image { _noteUnsupported(self, !isAntialiased) }

    private var dynamicRange: DynamicRange?
    var source: ResolvedImage.Source
    var isResizable = false
    var capInsets = EdgeInsets()
    var resizingMode: ResizingMode = .stretch
    var isTemplate: Bool
    var variableValue: Double?
    var accessibilityLabel: String?
    var isDecorative = false

    public init(systemName: String) {
        source = .system(systemName)
        isTemplate = true
    }

    public init(systemName: String, variableValue: Double?) {
        self.init(systemName: systemName)
        self.variableValue = variableValue
    }

    public init(_ name: String, variableValue: Double?, bundle: Bundle? = nil) {
        self.init(name)
        self.variableValue = variableValue
    }

    public init(_ name: String) {
        source = .named(name)
        isTemplate = false
    }

    /// An image from the asset catalog / bundle resources (looked up by name).
    public init(_ name: String, bundle: Bundle?) {
        self.init(name)
    }

    public init(_ name: String, bundle: Bundle? = nil, label: Text) {
        self.init(name)
        accessibilityLabel = label.plainString
    }

    /// An image ignored by accessibility.
    public init(decorative name: String, bundle: Bundle? = nil) {
        self.init(name)
        isDecorative = true
    }

    public enum ResizingMode: Hashable, Sendable { case tile, stretch }

    public func resizable(capInsets: EdgeInsets = EdgeInsets(), resizingMode: ResizingMode = .stretch) -> Image {
        var copy = self
        copy.isResizable = true
        copy.capInsets = capInsets
        copy.resizingMode = resizingMode
        return copy
    }

    public enum TemplateRenderingMode: Hashable, Sendable { case template, original }

    public func renderingMode(_ mode: TemplateRenderingMode?) -> Image {
        var copy = self
        copy.isTemplate = mode == .template
        return copy
    }

    func resolve(in environment: EnvironmentValues) -> ResolvedImage {
        if let range = dynamicRange ?? environment.allowedDynamicRange, range != .standard {
            UnsupportedNotes.shared.add("allowedDynamicRange: HDR image output")
        }
        let font = (environment.font ?? .defaultFont).resolve(in: environment)
        var tint: Color.Resolved? = isTemplate ? ForegroundStyle()._resolveColor(in: environment) : nil
        if environment.highlightsPaletteImage && !usesCustomPaletteColor(in: environment) {
            tint = Color.accentColor.resolve(in: environment)
        }
        // Like a text next to it.
        tint?.opacity *= environment.disabledContentOpacity
        var source = self.source
        if case .system(let name) = source, !environment.symbolVariants.names.isEmpty {
            // "wifi" + .slash → "wifi.slash" (backends fall back to the base name if missing).
            let missing = environment.symbolVariants.names.filter { !name.split(separator: ".").contains(Substring($0)) }
            if !missing.isEmpty { source = .system(([name] + missing).joined(separator: ".")) }
        }
        var resolved = ResolvedImage(source: source, isResizable: isResizable, pointSize: font.size, weight: font.weight, tint: tint, scale: environment.imageScale, variableValue: variableValue)
        resolved.accessibilityLabel = accessibilityLabel
        resolved.isDecorative = isDecorative
        resolved.capInsets = capInsets
        resolved.resizingMode = resizingMode
        if environment._isRedacted { resolved.redactedColor = ForegroundStyle()._resolveColor(in: environment) }
        if case .system = source {
            resolved.symbolLocale = environment.locale
            resolved.layoutDirection = environment.layoutDirection
            let levels = environment.foregroundStyles.count > 1 ? environment.foregroundStyles : []
            resolved.renderingMode = environment.symbolRenderingMode ?? (levels.count > 1 ? .palette : nil)
            resolved.symbolColorMode = environment.symbolColorRenderingMode
            resolved.symbolValueMode = environment.symbolVariableValueMode
            resolved.symbolOpacity = environment.disabledContentOpacity
            if resolved.renderingMode == .palette || resolved.renderingMode == .hierarchical {
                if levels.isEmpty {
                    resolved.paletteColors = tint.map { [$0] } ?? []
                } else {
                    let paints = levels.map { $0._resolvePaint(in: environment) }
                    resolved.hasNonColorSymbolStyles = paints.contains { if case .color = $0 { false } else { true } }
                    resolved.paletteColors = paints.map { paint in
                        var color = paint.colorValue
                        color.opacity *= environment.disabledContentOpacity
                        return color
                    }
                }
            }
            resolved.ignoresSymbolTransition = environment._symbolEffectsRemoved
            if !resolved.ignoresSymbolTransition {
                resolved.symbolEffects = environment._symbolEffects
                let scope = environment._symbolTransition
                resolved.drawsSymbolTransition = scope.draws
                resolved.separatesSymbolLayers = scope.separatesLayers
                resolved.hidesTransitionSymbol = scope.hidden
            }
            resolved.contentTransition = environment.contentTransition
        }
        return resolved
    }

    private func usesCustomPaletteColor(in environment: EnvironmentValues) -> Bool {
        !isTemplate || environment.tint != nil || !environment.foregroundStyles.isEmpty || environment.symbolRenderingMode == .multicolor
    }
}

extension Image: View {
    public var body: Never { primitiveBody(Self.self) }

    public static func _makeView(view: _GraphValue<Image>, inputs: _ViewInputs) -> _ViewOutputs {
        let inputs = inputs.with(path: "Image")
        let environment = inputs.environment
        let backend = inputs.host.renderer.backend
        let path = inputs.path
        let resolved = Attribute<ResolvedImage>(inputs.subgraph, isEqual: { $0 == $1 }) {
            let image = view.attribute.value.resolve(in: environment.value)
            if !backend.supportsImageResizing, image.capInsets != EdgeInsets() || image.resizingMode == .tile {
                backend.reportUnsupported("resizable capInsets or tile", path: path)
            }
            if !backend.supportsSymbolPaint, case .system = image.source {
                if image.symbolColorMode == .gradient { backend.reportUnsupported("symbolColorRenderingMode gradient", path: path) }
                if image.variableValue != nil { backend.reportUnsupported("variableValue", path: path) }
            }
            return image
        }
        inputs.makeLeafPlatformNode {
            let image = resolved.value
            return image.hidesTransitionSymbol ? .empty : .image(image)
        }
        let services = inputs.services
        let tracer = inputs.tracer
        let layout = inputs.makeLayoutAttribute {
            ImageLayoutComputer(image: resolved.value, services: services, path: path, tracer: tracer)
        }
        var outputs = _ViewOutputs(layout: layout)
        if inputs.requests(PaletteUsesCustomImageColor.self) {
            outputs.preferences[PaletteUsesCustomImageColor.self] = Attribute(inputs.subgraph, isEqual: { $0 == $1 }) {
                view.value.usesCustomPaletteColor(in: environment.value)
            }
        }
        return outputs
    }
}

final class ImageLayoutComputer: LayoutComputer {
    let image: ResolvedImage
    let intrinsic: CGSize
    let baseline: CGFloat?
    let textSpacing: TextSpacing?

    init(image: ResolvedImage, services: any PlatformServices, path: ViewPath, tracer: UpdateTracer) {
        self.image = image
        self.intrinsic = services.imageSize(image)
        baseline = image.isResizable ? nil : services.imageBaseline(image)
        // Symbol images space like text (no gap to adjacent text), but sit much closer to other
        // views than text does: measured ≈ 0.28 × (height − ¾ point size) above, 1pt more below.
        if case .system = image.source, !image.isResizable {
            let above = max(0.5, ((intrinsic.height - 0.75 * image.pointSize) * 0.28 * 2).rounded() / 2)
            textSpacing = TextSpacing(above: above, below: above + 1, leading: 0)
        } else {
            textSpacing = nil
        }
        super.init(path: path, tracer: tracer)
    }

    override var computedSpacing: ViewSpacing { textSpacing.map(ViewSpacing.text) ?? .default }

    override func explicitAlignment(_ key: AlignmentKey, in size: CGSize) -> CGFloat? {
        guard key == VerticalAlignment.firstTextBaseline.key || key == VerticalAlignment.lastTextBaseline.key else { return nil }
        return baseline
    }

    override func computeSize(_ proposal: ProposedViewSize) -> CGSize {
        image.isResizable ? proposal.replacingUnspecifiedDimensions(by: intrinsic) : intrinsic
    }

    override func isEquivalent(to other: LayoutComputer) -> Bool {
        guard let other = other as? ImageLayoutComputer else { return false }
        return other.intrinsic == intrinsic && other.baseline == baseline && other.image.isResizable == image.isResizable && other.textSpacing == textSpacing
    }
}

#if !canImport(ObjectiveC) && canImport(CoreGraphics)
// Off Apple platforms a `CGImage` is the CoreGraphics stand-in's bitmap; backends turn it into their own image
// the first time they draw it.
extension Image {
    public init(_ cgImage: CGImage, scale: CGFloat, orientation: Image.Orientation = .up, label: Text) {
        let size = CGSize(width: CGFloat(cgImage.width) / scale, height: CGFloat(cgImage.height) / scale)
        self.init(_platformImage: PlatformImage(object: cgImage, size: size))
        accessibilityLabel = label.plainString
    }

    public init(decorative cgImage: CGImage, scale: CGFloat, orientation: Image.Orientation = .up) {
        let size = CGSize(width: CGFloat(cgImage.width) / scale, height: CGFloat(cgImage.height) / scale)
        self.init(_platformImage: PlatformImage(object: cgImage, size: size))
        isDecorative = true
    }
}

/// How `ImageRenderer` rasterizes a view off Apple platforms: installed by a backend that can draw offscreen.
public enum _ImageRendering {
    nonisolated(unsafe) public static var rasterize: (@MainActor (AnyView, ProposedViewSize, CGFloat) -> CGImage?)?
}

/// Renders a view into an image (laid out at `proposedSize`, rasterized at `scale`). `cgImage` is nil where the
/// backend can't draw offscreen.
@MainActor
public final class ImageRenderer<Content: View>: ObservableObject {
    public var content: Content
    public var label: String?
    public var proposedSize: ProposedViewSize = .unspecified
    public var scale: CGFloat = 1
    public var isOpaque = false
    public var colorMode: ColorRenderingMode = .nonLinear

    public init(content view: Content) {
        content = view
    }

    public var cgImage: CGImage? {
        _ImageRendering.rasterize?(AnyView(content), proposedSize, scale)
    }

    /// Draws the rendered image into a context the caller provides.
    public func render(rasterizationScale: CGFloat = 1, renderer: (CGSize, (CGContext) -> Void) -> Void) {
        guard let image = cgImage else { return }
        let size = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        renderer(size) { context in context.draw(image, in: CGRect(origin: .zero, size: size)) }
    }
}
#endif

extension Image {
    public enum DynamicRange: Hashable, Sendable { case standard, constrainedHigh, high }

    public func allowedDynamicRange(_ range: DynamicRange?) -> Image {
        var image = self
        image.dynamicRange = range
        return image
    }

    public init(_ name: String, variableValue: Double?, bundle: Bundle? = nil, label: Text) {
        self.init(name, bundle: bundle, label: label)
        self.variableValue = variableValue
    }

    public init(decorative name: String, variableValue: Double?, bundle: Bundle? = nil) {
        self.init(decorative: name, bundle: bundle)
        self.variableValue = variableValue
    }
}

private enum ImageDynamicRangeKey: EnvironmentKey {
    static let defaultValue: Image.DynamicRange? = nil
}

extension EnvironmentValues {
    public var allowedDynamicRange: Image.DynamicRange? {
        get { self[ImageDynamicRangeKey.self] }
        set { self[ImageDynamicRangeKey.self] = newValue }
    }
}

extension View {
    public func allowedDynamicRange(_ range: Image.DynamicRange?) -> some View {
        environment(\.allowedDynamicRange, range)
    }
}
