import Foundation
import SwiftUISymbols
@_spi(FlutterBackend) @_spi(UIKit) import _SwiftUICore

/// Wire format version 2, little-endian, no padding. A batch is a header and operations; see `Op` and `NodeKind`.
/// Another major version refuses to start; a minor version only adds operations.
enum Wire {
    static let magic: UInt32 = 0x3142_4653 // "SFB1"
    static let major: UInt16 = 2
    static let minor: UInt16 = 15

    /// The byte before a text's spacing. Each feature has its own bit; `_TextFlag` in text.dart has the same list.
    enum TextFlag {
        static let alignment: UInt8 = 0x03
        static let typography: UInt8 = 0x04
        /// Only placeholders follow, never the text itself.
        static let redacted: UInt8 = 0x08
        /// The spacing slot holds the height of each line, including the first.
        static let exactLineHeight: UInt8 = 0x10
        static let styledRuns: UInt8 = 0x20
        static let rightToLeft: UInt8 = 0x40
        static let symbols: UInt8 = 0x80
        static let all = [alignment, typography, redacted, exactLineHeight, styledRuns, rightToLeft, symbols]
    }
    /// The first byte of the optional typography block. See _TypographyFlag in text.dart.
    enum TypographyFlag {
        static let alignmentRTL: UInt8 = 1
        static let selectable: UInt8 = 2
    }
    /// Field line byte. Keep in sync with _FieldFlag in scene.dart.
    enum FieldFlag {
        static let multiline: UInt8 = 1
        static let strike: UInt8 = 2
        static let wraps: UInt8 = 4
        static let center: UInt8 = 8
        static let trailing: UInt8 = 16
        static let rightToLeft: UInt8 = 32
        static let roundedBorder: UInt8 = 64
        static let squareBorder: UInt8 = 128
    }
    /// Font feature byte, shared with WireFont in text.dart.
    enum FontFeature {
        static let tabular: UInt8 = 1
        static let stylisticSetOne: UInt8 = 2
    }
    static let headerLength = 24

    enum Op: UInt8 {
        case create = 1, content, frame, children, destroy, presentation
        /// The name of something that is not supported, once per session. For node 0.
        case report
        /// What accessibility modifiers say about a node, all of it each time; and what a screen reader calls a picture (empty: nothing).
        case accessibility, pictureName
        /// Something that Dart does once (`DartService`). For node 0.
        case service
        /// Image resource ID, then byte count and encoded file. The ID is valid until releaseImage.
        case imageData = 0x70, releaseImage
        /// As content, but with an image resource ID and scale in place of the catalog name.
        case imageReference
        /// Follows bitmap content for tiled or capped images. Each new content resets it.
        case resizeImage
        case scheme = 0x9c, fieldOptions, spokenDetails, keyInterest, focusable, inputTraits, localTransfer
        /// 1/2 capture the last painting before content changes (up/down), 0 samples progress (f32), 3 ends.
        case numericText
        /// A node listening for pointer entry, movement or exit. Help text can change independently.
        case hover = 0xa4, help
        case scrollEdgeEffects = 0xa8
        case spokenTransferPoints = 0xaa
        case fieldTypography = 0xad
        case spokenSpelling = 0xae
        case fieldBorderShape = 0xaf
        /// Optional editor attributes follow text field content. All offsets are UTF-16.
        case fieldStyles = 0xb0
        case clipOptions = 0xb1
        /// Per-symbol motion on a subtree. Zero restores the normal painting.
        case symbolTransition = 0xb2
        /// Physical edges of the node requesting gesture exclusion (top, left, bottom, right).
        case systemGestureExclusion = 0xb3
    }

    /// What Dart can do for a screen reader. It asks for it by the place in the list (Session.Event.accessibilityAction).
    enum AccessibilityAction: UInt8 {
        /// It keeps its place in the list, but Dart does nothing with it. Reported.
        case unsupported = 0
        case activate, escape, named, showMenu, increment, decrement, scrollTop, scrollBottom, scrollLeading, scrollTrailing
    }

    static func blendCode(_ mode: BlendMode) -> UInt8? {
        let modes: [BlendMode] = [.normal, .multiply, .screen, .overlay, .darken, .lighten,
            .colorDodge, .colorBurn, .softLight, .hardLight, .difference, .exclusion,
            .hue, .saturation, .color, .luminosity, .sourceAtop, .destinationOver, .destinationOut, .plusLighter, .plusDarker]
        return modes.firstIndex(of: mode).map(UInt8.init)
    }

    enum ButtonFlags {
        static let enabled: UInt8 = 1
        /// Dart shows it dimmed while it is held (0.20 for default/borderless in light mode).
        static let dims: UInt8 = 2
        /// Swift is told when it is held and let go: the app's own style draws that.
        static let hearsPress: UInt8 = 4
        /// Held opacity for default/borderless in dark mode (0.40).
        static let dimsDark: UInt8 = 8
        /// Held opacity for plain and bordered buttons (0.75), or 0.80 with dimsDark.
        static let dimsPlain: UInt8 = 16
    }

    enum NodeKind: UInt8 {
        case container = 0, text, color, textField, button, shape
        /// Containers: how transparent their children are, and the path that cuts them.
        case opacity, clip
        /// A picture of the asset catalog, by name, and a glyph of the symbol font.
        case image, symbol
        /// Its children are moved by the offset, which belongs to Dart.
        case scroll
        /// `allowsHitTesting(false)`: nothing in it takes a touch.
        case untouchable
        /// A hit path, followed by the even-odd fill flag.
        case contentShape
        /// List, menu and slider gestures. A moving row also supplies the autoscroll band and speed.
        case gesture
        case transform = 0x60, projection, shadow, shadowedShape
        case blur = 0x64, mask, maskSource, compositingGroup, blend
        case shaderEffect = 0x69
        case innerShadowedShape = 0x6a
        case textWithPaint = 0x6b
        case backgroundExtension = 0x6c
        case glassSurface = 0x6d
        case textDrawing = 0x6e
        case drawing = 0x78
        case texture = 0x79
        /// A phone sheet's drag surface, with the distance to its largest detent.
        case sheet = 0x94
        /// The same surface, followed by its backdrop clip radius in scene points.
        case glassSheet = 0x95
        /// Expansion, top radius and bottom radius, in scene points.
        case unevenGlassSheet = 0x96
        case touch = 0x90
        /// Drawn as an error box with the name of what is missing.
        case unsupported = 255
    }

    /// A slider track receives pointer positions local to this node.
    static let sliderDrag: UInt8 = 64
}

struct ByteWriter {
    private(set) var bytes: [UInt8] = []

    var count: Int { bytes.count }

    // Encode directly behind the header. On a mount the payload can be
    // thousands of operations, and the caller needs ownership of the bytes.
    static let batchStart: ByteWriter = {
        var writer = ByteWriter()
        writer.integer(Wire.magic)
        writer.integer(Wire.major)
        writer.integer(Wire.minor)
        writer.bytes.append(contentsOf: repeatElement(0, count: Wire.headerLength - writer.count))
        return writer
    }()

    mutating func finishBatch(count: UInt32, session: Int32, frame: UInt32) -> [UInt8] {
        overwrite(UInt32(bitPattern: session), at: 8)
        overwrite(frame, at: 12)
        overwrite(UInt32(bytes.count), at: 16)
        overwrite(count, at: 20)
        return bytes
    }

    mutating func integer<T: FixedWidthInteger>(_ value: T) {
        withUnsafeBytes(of: value.littleEndian) { bytes.append(contentsOf: $0) }
    }
    mutating func u8(_ value: UInt8) { bytes.append(value) }
    mutating func bool(_ value: Bool) { bytes.append(value ? 1 : 0) }
    mutating func i32(_ value: Int) { integer(Int32(truncatingIfNeeded: value)) }
    mutating func imageData(_ data: Data) {
        i32(data.count)
        bytes.append(contentsOf: data)
    }
    mutating func f32(_ value: CGFloat) { integer(Float(value).bitPattern) }
    mutating func string(_ value: String) {
        var value = value
        value.withUTF8 { utf8 in
            i32(utf8.count)
            bytes.append(contentsOf: utf8)
        }
    }
    mutating func overwrite(_ value: UInt32, at offset: Int) {
        withUnsafeBytes(of: value.littleEndian) { for (index, byte) in $0.enumerated() { bytes[offset + index] = byte } }
    }

    mutating func optional(_ value: String?) {
        bool(value != nil)
        if let value { string(value) }
    }

    mutating func accessibility(_ properties: AccessibilityProperties) {
        u8((properties.isHidden ? 1 : 0) | (properties.isDisabled ? 2 : 0) | (properties.spellsOutCharacters ? 4 : 0))
        for text in [properties.label, properties.value, properties.hint, properties.identifier] { optional(text) }
        i32(properties.addedTraits.rawValue)
        i32(properties.removedTraits.rawValue)
        u8(UInt8(properties.headingLevel?.rawValue ?? 0))
        u8(properties.children.map { $0 == .ignore ? 1 : $0 == .contain ? 2 : 3 } ?? 0)
        u8(properties.isOn.map { $0 ? 2 : 1 } ?? 0)
        f32(properties.sortPriority)
        i32(properties.actions.count)
        for action in properties.actions {
            let kind: Wire.AccessibilityAction, name: String
            (kind, name) = switch action.kind {
            case .standard(.default): (.activate, "")
            case .standard(.escape): (.escape, "")
            case .standard(.showMenu): (.showMenu, "")
            case .standard(.delete): (.named, "Delete")
            case .named(let name): (.named, name)
            case .adjust(.increment): (.increment, "")
            case .adjust(.decrement): (.decrement, "")
            case .scroll(.top): (.scrollTop, "")
            case .scroll(.bottom): (.scrollBottom, "")
            case .scroll(.leading): (.scrollLeading, "")
            case .scroll(.trailing): (.scrollTrailing, "")
            case .standard(.magicTap), .zoom: (.unsupported, "")
            }
            u8(kind.rawValue)
            string(name)
        }
    }

    /// Alpha, red, green, blue, 8 bits each.
    mutating func color(_ color: Color.Resolved) {
        func channel(_ value: Float) -> UInt32 {
            guard !value.isNaN else {
                UnsupportedNotes.shared.add("Color: NaN component")
                return 0
            }
            return UInt32((min(max(value, 0), 1) * 255).rounded())
        }
        integer(channel(color.opacity) << 24 | channel(color.red) << 16 | channel(color.green) << 8 | channel(color.blue))
    }

    mutating func point(_ point: CGPoint) {
        f32(point.x)
        f32(point.y)
    }

    mutating func path(_ path: Path) {
        i32(path.elements.count)
        for element in path.elements {
            switch element {
            case .move(let to): u8(0); point(to)
            case .line(let to): u8(1); point(to)
            case .quadCurve(let to, let control): u8(2); point(control); point(to)
            case .curve(let to, let control1, let control2): u8(3); point(control1); point(control2); point(to)
            case .closeSubpath: u8(4)
            }
        }
    }

    /// Nil: nothing is painted.
    mutating func paint(_ paint: ResolvedPaint?, imageIDs: [ObjectIdentifier: Int32] = [:]) {
        switch paint {
        case nil: u8(0)
        case .color(let value):
            u8(1)
            color(value)
        case .gradient(let gradient):
            u8(2)
            // Points are parts of the node's size. The last two numbers: radii, angles in radians, or parts of the size.
            func geometry(_ kind: UInt8, _ point: UnitPoint, _ a: CGFloat, _ b: CGFloat) {
                // Bit 2 distinguishes path-relative Canvas styles from point gradients.
                u8(kind | (gradient.usesPathBounds ? 4 : 0) | (gradient.tileMode.rawValue << 3) | (gradient.usesPoints ? 32 : 0))
                for value in [point.x, point.y, a, b] { f32(value) }
            }
            switch gradient.kind {
            case .linear(let start, let end): geometry(0, start, end.x, end.y)
            case .radial(let center, let start, let end): geometry(1, center, start, end)
            case .angular(let center, let start, let end): geometry(2, center, CGFloat(start * .pi / 180), CGFloat(end * .pi / 180))
            case .elliptical(let center, let start, let end): geometry(3, center, start, end)
            }
            let stops = gradient.stopsInSRGB
            i32(stops.count)
            for stop in stops {
                f32(stop.location)
                color(stop.color)
            }
        case .mesh(let mesh):
            u8(3)
            i32(mesh.width)
            i32(mesh.height)
            u8((mesh.smoothsColors ? 1 : 0) | (mesh.colorSpace == .perceptual ? 2 : 0))
            color(mesh.background)
            for (vertex, value) in zip(mesh.vertices, mesh.colors) {
                for point in [vertex.position, vertex.leadingControlPoint, vertex.topControlPoint,
                              vertex.trailingControlPoint, vertex.bottomControlPoint] {
                    f32(CGFloat(point.x))
                    f32(CGFloat(point.y))
                }
                if mesh.colorSpace == .perceptual {
                    let lab = OKLab(value)
                    for component in [lab.l, lab.a, lab.b, lab.opacity] { f32(CGFloat(component)) }
                } else {
                    color(value)
                }
            }
        case .shader(let shader):
            u8(4)
            self.shader(shader)
        case .image(let image):
            switch image.source {
            case .named(let name):
                u8(5)
                bool(false)
                string(name)
            case .platform(let platform):
                guard let id = imageIDs[ObjectIdentifier(platform.object)], let file = platform.object as? _EncodedImage else {
                    u8(0)
                    return
                }
                u8(5)
                bool(true)
                integer(id)
                f32(file.scale)
            case .system:
                u8(0)
                return
            }
            let rect = image.sourceRect
            for value in [rect.minX, rect.minY, rect.width, rect.height, image.scale, CGFloat(image.opacity)] { f32(value) }
        }
    }

    mutating func shader(_ shader: ResolvedShader) {
        string(shader.asset)
        f32(CGFloat(shader.opacity))
        bool(shader.bounds != nil)
        if let bounds = shader.bounds {
            point(bounds.origin)
            f32(bounds.width)
            f32(bounds.height)
        }
        i32(shader.uniforms.count)
        for uniform in shader.uniforms {
            switch uniform {
            case .bounds: u8(0)
            case .floats(let values):
                u8(UInt8(values.count))
                for value in values { f32(CGFloat(value)) }
            }
        }
    }

    mutating func shaderEffects(_ effects: [ResolvedShaderEffect]) {
        i32(effects.count)
        for effect in effects {
            u8(effect.kind.rawValue)
            f32(max(0, effect.maxSampleOffset.width))
            f32(max(0, effect.maxSampleOffset.height))
            shader(effect.shader)
        }
    }

    mutating func dropShadow(_ shadow: ResolvedShadow) {
        color(shadow.color)
        f32(max(0, shadow.radius))
        f32(shadow.offset.width)
        f32(shadow.offset.height)
    }

    mutating func shape(_ shape: ResolvedShape, imageIDs: [ObjectIdentifier: Int32] = [:]) {
        path(shape.path)
        f32(shape.pathSize.width)
        f32(shape.pathSize.height)
        // A style paints the line if there is a stroke style, else the inside.
        let style = shape.customPaint ?? shape.gradient.map(ResolvedPaint.gradient)
        paint(style == nil ? shape.fill.map(ResolvedPaint.color) : shape.strokeStyle == nil ? style : nil, imageIDs: imageIDs)
        paint(style == nil ? shape.stroke.map(ResolvedPaint.color) : shape.strokeStyle == nil ? nil : style, imageIDs: imageIDs)
        strokeStyle(shape.strokeStyle ?? StrokeStyle(lineWidth: shape.lineWidth), width: shape.lineWidth,
                    antialiased: shape.path._isAntialiased, evenOdd: shape.path._usesEvenOddFill)
    }

    mutating func strokeStyle(_ style: StrokeStyle, width: CGFloat, antialiased: Bool = true, evenOdd: Bool = false) {
        f32(width)
        var cap: UInt8 = style.lineCap == .butt ? 0 : style.lineCap == .round ? 1 : 2
        if !antialiased { cap |= 0x80 }
        if evenOdd { cap |= 0x40 }
        u8(cap)
        u8(style.lineJoin == .miter ? 0 : style.lineJoin == .round ? 1 : 2)
        f32(style.miterLimit)
        f32(style.dashPhase)
        i32(style.dash.count)
        for length in style.dash { f32(length) }
    }

    mutating func scroll(_ scroll: ResolvedScrollView) {
        let hidden: Set<ScrollIndicatorVisibility> = [.hidden, .never]
        let flags = [
            scroll.axes.contains(.horizontal), scroll.axes.contains(.vertical),
            scroll.showsIndicators && !hidden.contains(scroll.horizontalIndicator), scroll.showsIndicators && !hidden.contains(scroll.verticalIndicator),
            scroll.isScrollEnabled, scroll.clipsContent, scroll.dismissesKeyboard, scroll.indicatorInsets != EdgeInsets(),
        ]
        u8(flags.enumerated().reduce(0) { $0 | ($1.element ? 1 << UInt8($1.offset) : 0) })
        var behavior: UInt8 = 0
        if scroll.horizontalBounce == .basedOnSize { behavior |= 1 }
        if scroll.verticalBounce == .basedOnSize { behavior |= 2 }
        if scroll.canRefresh { behavior |= 4 }
        if scroll.isRefreshing { behavior |= 8 }
        if scroll.snaps { behavior |= 16 }
        if scroll.animatesScrollRequest { behavior |= 32 }
        if scroll.refreshTitleHeight > 0 { behavior |= 64 }
        if scroll.correctsScrollLayout { behavior |= 128 }
        u8(behavior)
        // From the origin of the scroll view: the margins before the content are in it.
        f32(scroll.contentOrigin.x + scroll.contentSize.width)
        f32(scroll.contentOrigin.y + scroll.contentSize.height)
        i32(scroll.scrollRequestID)
        f32(scroll.requestedOffset?.x ?? 0)
        f32(scroll.requestedOffset?.y ?? 0)
        bool(scroll.initialAnchor != nil)
        f32(scroll.initialAnchor?.x ?? 0)
        f32(scroll.initialAnchor?.y ?? 0)
        // The renderer has already mapped leading and trailing to physical edges.
        let insets = scroll.indicatorInsets
        if insets != EdgeInsets() {
            f32(insets.leading)
            f32(insets.top)
            f32(insets.trailing)
            f32(insets.bottom)
        }
        if scroll.refreshTitleHeight > 0 { f32(scroll.refreshTitleHeight) }
    }

    mutating func symbol(_ glyph: SymbolGlyph, of image: ResolvedImage) {
        string(glyph.text)
        // Some filled names have a direct mapping, before the .fill fallback.
        if case .system(let name) = image.source {
            bool(glyph.filled || name.hasSuffix(".fill"))
        } else {
            bool(glyph.filled)
        }
        let metrics = image.symbolMetrics
        let painting = image.symbolPainting.paint
        var weight = image.weight.cssValue
        if metrics != nil { weight |= 0x8000 }
        if painting != nil { weight |= 0x4000 }
        if image.ignoresSymbolTransition { weight |= 0x2000 }
        if image.hidesTransitionSymbol { weight |= 0x1000 }
        integer(weight)
        f32(image.symbolSize)
        bool(image.isResizable)
        color(image.glyphColor ?? Color.Resolved(red: 0, green: 0, blue: 0))
        if let metrics {
            f32(metrics.box.width)
            f32(metrics.box.height)
            f32(metrics.baseline)
            f32(metrics.ink.minX)
            f32(metrics.ink.minY)
            f32(metrics.ink.width)
            f32(metrics.ink.height)
            bool(metrics.mirror)
        }
        if let painting {
            u8(painting.recipe.rawValue)
            u8(painting.flags)
            u8(painting.variant)
            f32(CGFloat(painting.value))
            color(painting.primary)
            color(painting.secondary)
            string(painting.mark)
        }
    }

    mutating func font(_ font: Font.Resolved) {
        f32(font.size)
        let variable = font.name == nil && font.design != .monospaced
        integer(variable ? Font.Weight.variableAxis(font.weight.value) : font.weight.cssValue)
        bool(font.italic)
        var features = font.monospacedDigit ? Wire.FontFeature.tabular : 0
        if font.usesStylisticSetOne { features |= Wire.FontFeature.stylisticSetOne }
        u8(features)
        // Keep the family in bit 0. Bit 1 selects native font metrics. For a system
        // style, send the extra points from type size to baseline distance in bits 2...7.
        var flags: UInt8 = font.design == .monospaced ? 1 : 0
        if font.name != nil {
            flags |= 2
        } else if let style = font.textStyle {
            let metrics = TypeScale.metrics(style)
            let size = font.nominalSize ?? font.size
            let scale = FontScale.forStyle(style)
            let pitch = scale.points.firstIndex(of: size).map { scale.scaled(metrics.pitch, index: $0) }
                ?? size * metrics.pitch / metrics.size
            let extra = (pitch - size).rounded()
            flags |= UInt8(min(63, max(1, extra))) << 2
        }
        u8(flags)
    }

    mutating func text(_ text: ResolvedText) {
        font(text.font)
        color(text.color)
        i32(text.lineLimit ?? 0)
        var flags: UInt8 = text.alignment == .leading ? 0 : text.alignment == .center ? 1 : 2
        if text.exactLineHeight != nil { flags |= Wire.TextFlag.exactLineHeight }
        let nominalSize = text.font.nominalSize ?? 0
        if text.isRedacted {
            // The same writer handles measurement, display and canvas text. Keep
            // approximate word lengths and hard breaks, never send the original runs.
            if nominalSize > 0 { flags |= Wire.TextFlag.typography }
            u8(Wire.TextFlag.redacted | flags | (text.layoutDirection == .rightToLeft ? Wire.TextFlag.rightToLeft : 0))
            f32(text.tracking)
            f32(text.exactLineHeight ?? text.lineSpacing)
            string(String(text.string.map { (character: Character) -> Character in
                character.isNewline ? "\n" : character.isWhitespace ? " " : "•"
            }))
            if nominalSize > 0 {
                u8(text.layoutDirection == .rightToLeft ? Wire.TypographyFlag.alignmentRTL : 0)
                string("")
                f32(nominalSize)
                i32(0)
            }
            return
        }
        let firstImage = text.runs.first { $0.image != nil }?.image
        let writing = text.writingDirection ?? firstImage?.layoutDirection ?? text.layoutDirection
        let alignment = text.alignmentDirection ?? writing
        var start = 0
        let typographyRuns = text.runs.compactMap { run -> (Range<Int>, String?, CGFloat)? in
            let end = start + run.string.utf16.count
            defer { start = end }
            let size = run.font.size == text.font.size ? 0 : run.font.size
            guard start < end, size != 0 || run.typesettingLocale != text.typesettingLocale else { return nil }
            return (start..<end, run.typesettingLocale, size)
        }
        let hasTypography = text.isSelectable || alignment != writing || text.typesettingLocale != nil || !typographyRuns.isEmpty || nominalSize > 0
        let hasStyles = text.strikethrough || text.underline || text.runs.contains {
            $0.needsStyle(over: text.font) || $0.needsTracking(over: text.tracking) || $0.needsForeground(over: text.color)
        }
        if firstImage != nil { flags |= Wire.TextFlag.symbols }
        if writing == .rightToLeft { flags |= Wire.TextFlag.rightToLeft }
        if hasTypography { flags |= Wire.TextFlag.typography }
        if hasStyles { flags |= Wire.TextFlag.styledRuns }
        u8(flags)
        f32(text.tracking)
        f32(text.exactLineHeight ?? text.lineSpacing)
        string(text.string)
        if firstImage != nil { inlineSymbols(text) }
        if hasStyles { decorations(text) }
        if hasTypography {
            var options: UInt8 = alignment == .rightToLeft ? Wire.TypographyFlag.alignmentRTL : 0
            if text.isSelectable { options |= Wire.TypographyFlag.selectable }
            u8(options)
            string(text.typesettingLocale ?? "")
            f32(nominalSize)
            i32(typographyRuns.count)
            for (range, locale, size) in typographyRuns {
                i32(range.lowerBound)
                i32(range.upperBound)
                string(locale ?? "")
                f32(size)
            }
        }
    }

    private mutating func inlineSymbols(_ text: ResolvedText) {
        // Flutter indexes the paragraph in UTF-16, including literal U+FFFC.
        let countOffset = count
        i32(0)
        var offset = 0, written: UInt32 = 0
        for run in text.runs {
            defer { offset += run.string.utf16.count }
            guard let image = run.image, image.redactedColor == nil,
                  case .system(let name) = image.source, let match = SymbolGlyph.find(name) else { continue }
            i32(offset)
            symbol(match.glyph, of: image)
            written += 1
        }
        overwrite(written, at: countOffset)
    }

    /// Fixed-size UTF-16 ranges. After any lines and weight, 0x80 carries
    /// tracking as a float and 0x81 carries the glyph colour as ARGB.
    private mutating func decorations(_ text: ResolvedText) {
        let countOffset = count
        i32(0)
        var offset = 0, written: UInt32 = 0
        for run in text.effectiveRuns {
            let end = offset + run.string.utf16.count
            defer { offset = end }
            if run.needsStyle(over: text.font) {
                i32(offset)
                i32(end)
                // Bits 2...5 hold the weight in hundreds, zero inherits the paragraph.
                let weight = run.font.weight == text.font.weight ? 0 : UInt8(run.font.weight.cssValue / 100)
                u8((run.underline ? 1 : 0) | (run.strikethrough ? 2 : 0) | (weight << 2))
                let style = run.strikethroughStyle ?? run.underlineStyle
                u8(style?.pattern == .dot ? 1 : style?.pattern == .dash ? 2 : 0)
                color(style?.color ?? run.color)
                written += 1
            }
            if run.needsTracking(over: text.tracking) {
                i32(offset)
                i32(end)
                u8(0)
                u8(0x80)
                f32(run.tracking)
                written += 1
            }
            if run.needsForeground(over: text.color) {
                i32(offset)
                i32(end)
                u8(0)
                u8(0x81)
                color(run.color)
                written += 1
            }
        }
        overwrite(written, at: countOffset)
    }
}

/// Reads what Dart writes in the same format.
struct ByteReader {
    let bytes: UnsafeBufferPointer<UInt8>
    private var at = 0

    init(_ bytes: UnsafeBufferPointer<UInt8>) { self.bytes = bytes }

    private mutating func take(_ count: Int) -> Slice<UnsafeBufferPointer<UInt8>> {
        precondition(count >= 0 && at + count <= bytes.count, "a message from Dart ends too early")
        defer { at += count }
        return bytes[at..<(at + count)]
    }
    mutating func bool() -> Bool { take(1).first != 0 }
    mutating func u32() -> UInt32 { take(4).reversed().reduce(0) { $0 << 8 | UInt32($1) } }
    mutating func f32() -> CGFloat { CGFloat(Float(bitPattern: u32())) }
    mutating func string() -> String {
        let count = Int(u32())
        return String(decoding: take(count), as: UTF8.self)
    }
}

/// What Swift knows of a picture in the app's asset catalog.
struct CatalogImage: Equatable, Sendable {
    var size: CGSize
    /// The catalog asks for it to be drawn in the foreground colour.
    var isTemplate = false

    /// Dart's list: a count, then name, width, height and the template mark of each.
    static func read(_ bytes: UnsafeBufferPointer<UInt8>) -> [String: CatalogImage] {
        guard !bytes.isEmpty else { return [:] }
        var reader = ByteReader(bytes), images: [String: CatalogImage] = [:]
        for _ in 0..<reader.u32() {
            let name = reader.string(), width = reader.f32(), height = reader.f32()
            images[name] = CatalogImage(size: CGSize(width: width, height: height), isTemplate: reader.bool())
        }
        return images
    }
}

extension Font.Weight {
    // The bundled sans face has a continuous weight axis. Keep intermediate
    // values between the named weights for both measurement and painting.
    private static let stops = [ultraLight, thin, light, regular, medium, semibold, bold, heavy, black]

    static func variableAxis(_ value: Double) -> UInt16 {
        guard value.isFinite else { return 400 }
        guard let upper = stops.firstIndex(where: { $0.value >= value }) else { return 900 }
        if upper == 0 { return 100 }
        let start = stops[upper - 1].value
        let fraction = (value - start) / (stops[upper].value - start)
        return UInt16(upper * 100) + UInt16((fraction * 100).rounded())
    }

    /// 100 to 900
    var cssValue: UInt16 {
        switch value {
        case ..<(-0.7): 100
        case ..<(-0.5): 200
        case ..<(-0.2): 300
        case ..<0.1: 400
        case ..<0.27: 500
        case ..<0.35: 600
        case ..<0.5: 700
        case ..<0.6: 800
        default: 900
        }
    }
}

private extension ResolvedText.Run {
    var hasLines: Bool { strikethrough || underline }

    func needsTracking(over tracking: CGFloat) -> Bool { image == nil && self.tracking != tracking }

    func needsForeground(over color: Color.Resolved) -> Bool {
        image == nil && gradient == nil && customPaint == nil && self.color != color
    }

    func needsStyle(over font: Font.Resolved) -> Bool {
        hasLines || (image == nil && self.font.weight != font.weight)
    }
}

extension ResolvedText {
    var numericDirection: Bool? {
        guard case .numericText(let down) = contentTransition._kind,
              !isRedacted, !runs.contains(where: { $0.image != nil }),
              !string.contains(where: { $0.isNewline })
        else { return nil }
        return down
    }

    /// What this version of the wire format cannot say. Reported, never dropped in silence.
    var unsupportedParts: [String] { unsupportedParts(standalone: false) }

    var uniformPaint: ResolvedPaint? {
        guard !isRedacted, runs.isEmpty, background == nil, numericDirection == nil,
              underlineStyle?.color == nil, strikethroughStyle?.color == nil else { return nil }
        return customPaint ?? gradient.map(ResolvedPaint.gradient)
    }

    func unsupportedParts(standalone: Bool, paintsForeground: Bool = false) -> [String] {
        var parts: [String] = []
        if hasMixedParagraphDirections { parts.append("different writing directions across paragraphs") }
        let clean = _withoutRendererMetadata()
        let runs = clean.runs
        if !runs.isEmpty {
            // A symbol carries its own size, weight and colour. Other run-level
            // styles still fall back to the paragraph's style.
            var uniform = clean
            uniform.runs = []
            let base = uniform.effectiveRuns[0]
            var styled = false
            for run in runs {
                var expected = base
                expected.string = run.string
                expected.font.weight = run.font.weight
                expected.font.size = run.font.size
                expected.font.nominalSize = run.font.nominalSize
                expected.typesettingLocale = run.typesettingLocale
                if run.image == nil { expected.tracking = run.tracking }
                if run.needsForeground(over: base.color) { expected.color = run.color }
                expected.strikethrough = run.strikethrough
                expected.underline = run.underline
                expected.strikethroughStyle = run.strikethroughStyle
                expected.underlineStyle = run.underlineStyle
                if let image = run.image {
                    expected.image = image
                    expected.font = run.font
                    expected.color = run.color
                    parts += run.font.unsupportedParts + image.unsupportedParts
                    switch image.source {
                    case .system(let name):
                        if let match = SymbolGlyph.find(name) {
                            if !match.isExact { parts.append("image \(name), a simpler one is shown") }
                        } else { parts.append("image \(name)") }
                    case .named(let name): parts.append("image \(name)")
                    case .platform: parts.append("image data")
                    }
                }
                if run != expected { styled = true }
            }
            if styled { parts.append("styled runs") }
        }
        for run in effectiveRuns where run.hasLines {
            if run.image != nil { parts.append("text decoration on inline image") }
            if let strike = run.strikethroughStyle, let underline = run.underlineStyle, strike != underline {
                parts.append("different underline and strikethrough styles, using strikethrough for both")
            }
            let pattern = (run.strikethroughStyle ?? run.underlineStyle)?.pattern
            if pattern == .dashDot || pattern == .dashDotDot {
                parts.append("text decoration pattern, using solid")
            }
        }
        if baselineOffset != 0 { parts.append("baselineOffset") }
        if let exactLineHeight, exactLineHeight != 0 && font.name != nil { parts.append("lineHeight with a custom font") }
        if lineSpacing != 0 { parts.append("lineSpacing") }
        if background != nil { parts.append("text background") }
        if minimumScaleFactor != 1 { parts.append("minimumScaleFactor") }
        if truncationMode != .tail { parts.append("truncationMode") }
        if !paintsForeground {
            if gradient != nil || runs.contains(where: { $0.gradient != nil }) { parts.append("gradient on styled or animated text") }
            if customPaint != nil || runs.contains(where: { $0.customPaint != nil }) { parts.append("custom paint on styled or animated text") }
        }
        if link != nil { parts.append("link") }
        if allowsTightening { parts.append("allowsTightening") }
        if contentTransition != .interpolate && !(standalone && numericDirection != nil) { parts.append("contentTransition") }
        return parts + font.unsupportedParts
    }
}

extension Font.Resolved {
    var unsupportedParts: [String] {
        var parts = name != nil ? ["custom font"] : []
        if design == .serif || design == .rounded { parts.append("font design") }
        if usesStylisticSetOne && (design == .monospaced || name != nil) { parts.append("stylistic alternatives on native fonts") }
        return parts
    }
}

extension ResolvedTextField {
    // Only forward input types with a corresponding Flutter keyboard. Keep reporting
    // unsupported layouts and content types, even when other traits are applied.
    var inputKeyboard: UInt8 {
        switch keyboardType {
        case 3, 4, 5, 7, 8, 10: UInt8(keyboardType)
        default: 0
        }
    }

    var autofillHint: String {
        switch contentType {
        case "URL": "url"
        case "emailAddress": "email"
        case "addressCity", "addressState", "countryName", "name", "givenName", "familyName", "nickname", "organizationName", "jobTitle", "fullStreetAddress",
             "postalCode", "creditCardNumber", "username", "password", "newPassword", "oneTimeCode", "telephoneNumber": contentType ?? ""
        default: ""
        }
    }

    var unsupportedParts: [String] {
        var parts = font.unsupportedParts
        if keyboardType != 0 && inputKeyboard == 0 { parts.append("keyboardType") }
        if contentType != nil && autofillHint.isEmpty { parts.append("textContentType") }
        if styleRuns.contains(where: { $0.preview != nil || $0.shows != .always }) { parts.append("live editor previews") }
        for run in styleRuns { if let font = run.font { parts += font.unsupportedParts } }
        if showsLineNumbers { parts.append("line numbers") }
        if showsFindNavigator { parts.append("findNavigator") }
        if showsFormattingControls { parts.append("formatting controls") }
        return parts
    }
}

extension ResolvedImage {
    var unsupportedParts: [String] { unsupportedParts(standaloneSymbol: false) }

    func unsupportedParts(standaloneSymbol: Bool) -> [String] {
        var parts: [String] = []
        if case .system(let name) = source, !SymbolMetrics.contains(name), SymbolGlyph.find(name)?.isExact == true {
            parts.append("image \(name), using a square because it has no measured bounds")
        }
        parts += symbolPainting.unsupported
        if !symbolEffects.isEmpty { parts.append("symbolEffect") }
        if contentTransition != .interpolate && !(standaloneSymbol && contentTransition == .symbolEffect(.replace)) {
            parts.append("contentTransition")
        }
        return parts
    }
}

extension AccessibilityProperties {
    var unsupportedParts: [String] {
        var parts: [String] = []
        if respondsToUserInteraction != nil { parts.append("accessibilityRespondsToUserInteraction") }
        if textContentType != nil { parts.append("accessibilityTextContentType") }
        if activationPoint != nil || absoluteActivationPoint != nil { parts.append("accessibilityActivationPoint") }
        if linkedGroup != nil { parts.append("accessibilityLinkedGroup") }
        if labeledPair != nil { parts.append("accessibilityLabeledPair") }
        if tracksFocus { parts.append("accessibilityFocused") }
        let traits: [(AccessibilityTraits, String)] = [
            (.isSearchField, "isSearchField"), (.playsSound, "playsSound"), (.isSummaryElement, "isSummaryElement"), (.updatesFrequently, "updatesFrequently"),
            (.startsMediaSession, "startsMediaSession"), (.allowsDirectInteraction, "allowsDirectInteraction"), (.causesPageTurn, "causesPageTurn"), (.isTabBar, "isTabBar"),
        ]
        for (trait, name) in traits where self.traits.contains(trait) { parts.append("accessibility trait \(name)") }
        for action in actions {
            switch action.kind {
            case .standard(.magicTap): parts.append("accessibilityAction magicTap")
            case .zoom(.zoomIn): parts.append("accessibilityZoomAction")
            default: break
            }
        }
        return parts
    }
}

extension ResolvedImage {
    /// An app's own accessible name takes precedence over the system name.
    var spokenName: String {
        if isDecorative { return "" }
        if let accessibilityLabel { return accessibilityLabel }
        switch source {
        case .named(let name): return name
        case .platform: return ""
        case .system(let name):
            return SymbolLabels.name(name, locale: symbolLocale ?? .current)
        }
    }
}

extension RenderActions {
    /// Actions of events that Dart does not send. (`pointer`: see `.tapTarget`.)
    var neverSent: [String] {
        var parts: [String] = []
        if paste != nil { parts.append("onPasteCommand") }
        if !commands.isEmpty { parts.append("onCommand") }
        if platformInput != nil { parts.append("platform input") }
        return parts
    }
}

extension ResolvedScrollView {
    var unsupportedParts: [String] {
        var parts: [String] = []
        if axes == [.horizontal, .vertical] { parts.append("a drag in both directions at once") }
        if flashCount > 0 { parts.append("scrollIndicatorsFlash") }
        return parts
    }
}

extension WindowConfiguration {
    /// A hidden bar is not among them: there is none.
    var unsupportedParts: [String] {
        var parts: [String] = []
        if resizeBehavior != .automatic { parts.append("windowResizeBehavior") }
        if minimizeBehavior != .automatic { parts.append("windowMinimizeBehavior") }
        if dismissBehavior != .automatic { parts.append("windowDismissBehavior") }
        if fullScreenBehavior != .automatic { parts.append("windowFullScreenBehavior") }
        if resizeAnchor != nil { parts.append("windowResizeAnchor") }
        if representedURL != nil { parts.append("navigationDocument") }
        if background != nil { parts.append("containerBackground") }
        if isStatusBarHidden == true { parts.append("statusBarHidden") }
        if areSystemOverlaysHidden == true { parts.append("persistentSystemOverlays") }
        if allowsActivationEvents != nil { parts.append("allowsWindowActivationEvents") }
        if !resizeObservers.isEmpty { parts.append("onInteractiveResizeChange") }
        if closeConfirmation != nil { parts.append("dismissalConfirmationDialog") }
        return parts
    }
}

extension ResolvedButton {
    var unsupportedParts: [String] {
        var parts: [String] = []
        switch style {
        // The phone engine draws the bordered styles as shapes behind the label.
        case .plain, .borderless, .link, .bordered, .borderedProminent: break
        case .automatic:
            parts.append("buttonStyle \(style)")
            if tint != nil { parts.append("tint") }
            if borderShape != .automatic { parts.append("buttonBorderShape") }
        }
        if repeats { parts.append("buttonRepeatBehavior") }
        if isOn { parts.append("selected toggle") }
        return parts
    }
}
