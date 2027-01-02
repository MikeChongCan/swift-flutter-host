import CHost
import Foundation
import Testing
import SwiftUIUIKit
@testable import FlutterBackend
@testable import _SwiftUICore

@MainActor final class FixedText: TextMeasuring {
    var count = 0
    var widths: [CGFloat] = []
    var isBroken = false
    var fixedWidth: CGFloat = 100
    var metrics: (([UInt8]) -> TextSize)?
    var measuredLayout: TextLayoutMeasurement?
    func layout(_ text: [UInt8], capacity: Int) -> TextLayoutMeasurement? { measuredLayout }
    func measure(_ text: [UInt8], width: CGFloat) -> TextSize? {
        count += 1
        widths.append(width)
        if isBroken { return nil }
        if let metrics { return metrics(text) }
        return TextSize(width: fixedWidth, height: 20, firstBaseline: 15, lineHeight: 20)
    }
}

/// Reads the operations of a batch as Dart does.
struct Batch {
    var destroyed: Set<Int32> = []
    var inputKinds: [Int32: UInt8] = [:]
    var spatial: Set<Int32> = []
    var transitionBlurs: [Int32: Float] = [:]
    var presentationScale: [Int32: Float] = [:]
    var presentationY: [Int32: Float] = [:]
    var sheetExpansion: [Int32: Float] = [:]
    var sheetBottomRadii: [Int32: Float] = [:]
    var sheetGlassRadii: [Int32: Float] = [:]
    var backgroundExtensions: [Int32: [Float]] = [:]
    var scrollEdgeBands: [Int32: [(style: UInt8, width: Float)]] = [:]
    var glassSurfaces: [(variant: UInt8, container: Int32, spacing: Float, shape: Int32, union: Int32, flags: UInt8)] = []
    var scales: [Int32: CGSize] = [:]
    var scheme: UInt8?
    var editorRuns: [Int32: [(Range<Int>, UInt16)]] = [:]
    var inputTraits: [Int32: (keyboard: UInt8, caps: UInt8, disabled: Bool, hint: String)] = [:]
    var fieldOptions: [Int32: (label: UInt8, dark: Bool)] = [:]
    var inputLabels: [Int32: [String]] = [:]
    var customContent: [Int32: [AccessibilityCustomContentEntry]] = [:]
    var hover: Set<Int32> = []
    var help: [Int32: String] = [:]
    var spelledRanges: [Int32: [Range<Int>]] = [:]
    var systemGestureEdges: [Int32: UInt8] = [:]
    var keyInterest: Bool?
    var focusable: [Int32: Bool] = [:]
    private(set) var batchCount = 0
    var textures: [Int32: (Int32, Bool)] = [:]
    var operations: [Wire.Op] = [], texts: [Int32: String] = [:], fieldCarriesText: [Int32: Bool] = [:], buttons: [Int32] = [], buttonFlags: [Int32: UInt8] = [:], textColors: [String: UInt32] = [:], fields: [Int32] = [], reports: [String] = []
    var kinds: [Int32: Wire.NodeKind] = [:], opacities: [Float] = [], shapes: [Shape] = [], images: [Image] = [], symbols: [Symbol] = [], frames: [Int32: CGSize] = [:], scrolls: [Int32: Scroll] = [:], spoken: [Int32: Spoken] = [:], pictureNames: [String] = [], services: [DartService] = [], gradients: [[(location: Float, color: UInt32)]] = [], gradientGeometry: [(kind: UInt8, x: Float, y: Float, a: Float, b: Float)] = [], colorValues: [Int32: UInt32] = [:], paths: [[UInt8]] = []
    struct Spoken: Equatable {
        var flags: UInt8 = 0, label: String?, value: String?, hint: String?, identifier: String?, added = 0, removed = 0, level: UInt8 = 0, children: UInt8 = 0, isOn: UInt8 = 0
        var priority: Float = 0, actions: [String] = []
    }
    struct Scroll: Equatable { var flags: UInt8, bounce: UInt8 = 0, extent: CGSize, request: Int32 = 0, offset = CGPoint.zero, anchor: CGPoint?, indicatorInsets = EdgeInsets() }
    struct Image: Equatable { var name: String, tint: UInt32? }
    struct ImagePaintPacket: Equatable {
        let name: String?
        let resource: Int32?
        let backingScale: Float?
        let values: [Float]
    }
    var imageData: [Int32: Data] = [:], imageReferences: [Int32: Int32] = [:], imageScales: [Float] = []
    var imagePaints: [ImagePaintPacket] = []
    var imageResizes: [[Float]] = [], releasedImages: [Int32] = []
    var symbolGeometry: [[Float]] = []
    var symbolPaints: [SymbolPaintPacket] = []
    var fieldLines: [Int32: UInt8] = [:]
    var presentations: [[Float]] = []
    var mirrored: [Bool] = []
    var origins: [Int32: CGPoint] = [:]
    var hitShapes: [Int32: Bool] = [:]
    var decorations: [String: [Decoration]] = [:]
    var textFlags: [String: UInt8] = [:]
    var typography: [String: (alignmentRtl: Bool, selectable: Bool, locale: String, nominal: Float, runs: [TypographyRun])] = [:]
    var fieldTypography: [Int32: (alignmentRtl: Bool, affinity: UInt8, locale: String, nominal: Float)] = [:]
    var fieldBorderShapes: [Int32: UInt8] = [:]
    var symbolTransitions: [(id: Int32, motion: UInt8, grouping: UInt8, visibility: Float)] = []
    var ignoredSymbolTransitions: [Bool] = []
    var digitActions: [UInt8] = []
    var digitProgress: [Float] = []
    struct Decoration: Equatable {
        let start, end: Int32
        let lines, pattern: UInt8
        let color: UInt32
    }
    var transfers: [Int32: UInt8] = [:]
    var dragPoints: [Int32: (CGPoint, String)] = [:], dropPoints: [Int32: (CGPoint, String)] = [:]
    var gestures: [Int32: UInt8] = [:]
    var children: [Int32: [Int32]] = [:]
    var shapeFills: [Int32: UInt32] = [:]
    var drawingTags: [UInt8] = []
    var drawingMatrices: [(flags: UInt8, values: [Float])] = []
    var fillRules: [UInt8] = []
    var shapeFlags: [UInt8] = []
    var clipOptions: [UInt8] = []
    var measuredParagraphs: [(id: Int32, isNew: Bool, clips: Int32)] = []
    var textDrawingInsets: [Float] = []
    var shaderAssets: [String] = []
    var shaderKinds: [UInt8] = []
    var drawingImageRects: [[Float]] = []
    struct Symbol: Equatable { var glyph: String, isFilled = false, weight: UInt16 = 400, size: Float, isResizable = false, color: UInt32 }
    struct SymbolPaintPacket: Equatable {
        let recipe, flags, variant: UInt8
        let value: Float
        let primary, secondary: UInt32
        let mark: String
    }
    struct TypographyRun: Equatable {
        let start, end: Int32
        let locale: String
        let size: Float
    }
    struct Shape: Equatable { var elements: Int, size: CGSize, fill: UInt32?, stroke: UInt32?, gradientStops: Int, lineWidth: Float, dashes: [Float] }
    init(_ bytes: [UInt8]) {
        var at = 0
        func integer<T: FixedWidthInteger>(_: T.Type) -> T {
            defer { at += MemoryLayout<T>.size }
            return bytes[at..<(at + MemoryLayout<T>.size)].reversed().reduce(0) { $0 << 8 | T(truncatingIfNeeded: $1) }
        }
        func string() -> String {
            let count = Int(integer(Int32.self))
            defer { at += count }
            return String(decoding: bytes[at..<(at + count)], as: UTF8.self)
        }
        func float() -> Float { Float(bitPattern: integer(UInt32.self)) }
        func readSymbol() {
            let glyph = string(), filled = integer(UInt8.self) == 1, weight = integer(UInt16.self)
            ignoredSymbolTransitions.append(weight & 0x2000 != 0)
            symbols.append(Symbol(glyph: glyph, isFilled: filled, weight: weight & 0x0FFF,
                                  size: float(), isResizable: integer(UInt8.self) == 1, color: integer(UInt32.self)))
            if weight & 0x8000 != 0 {
                symbolGeometry.append((0..<7).map { _ in float() })
                mirrored.append(integer(UInt8.self) == 1)
            }
            if weight & 0x4000 != 0 {
                symbolPaints.append(SymbolPaintPacket(recipe: integer(UInt8.self), flags: integer(UInt8.self),
                    variant: integer(UInt8.self), value: float(), primary: integer(UInt32.self),
                    secondary: integer(UInt32.self), mark: string()))
            }
        }
        func path() -> Int {
            let start = at
            let count = Int(integer(Int32.self))
            for _ in 0..<count { at += [8, 8, 16, 24, 0][Int(integer(UInt8.self))] }
            paths.append(Array(bytes[start..<at]))
            return count
        }
        /// A colour, or the number of a gradient's stops.
        func paint() -> (color: UInt32?, stops: Int) {
            switch integer(UInt8.self) {
            case 0: return (nil, 0)
            case 1: return (integer(UInt32.self), 0)
            case 2:
                gradientGeometry.append((integer(UInt8.self), float(), float(), float(), float()))
                gradients.append((0..<integer(Int32.self)).map { _ in (float(), integer(UInt32.self)) })
                return (nil, gradients.last!.count)
            case 3:
                let width = Int(integer(Int32.self)), height = Int(integer(Int32.self)), flags = integer(UInt8.self)
                at += 4 + width * height * (flags & 2 != 0 ? 56 : 44)
                return (nil, 0)
            case 4:
                shader()
                return (nil, 0)
            case 5:
                let encoded = integer(UInt8.self) != 0
                let name = encoded ? nil : string()
                let resource = encoded ? integer(Int32.self) : nil
                let backingScale = encoded ? float() : nil
                imagePaints.append(ImagePaintPacket(name: name, resource: resource, backingScale: backingScale, values: (0..<6).map { _ in float() }))
                return (nil, 0)
            default:
                Issue.record("unknown paint")
                return (nil, 0)
            }
        }
        func shader() {
            shaderAssets.append(string())
            at += 4
            if integer(UInt8.self) != 0 { at += 16 }
            for _ in 0..<integer(Int32.self) { at += 4 * Int(integer(UInt8.self)) }
        }
        func shaderEffects() {
            for _ in 0..<integer(Int32.self) {
                shaderKinds.append(integer(UInt8.self))
                at += 8
                shader()
            }
        }
        func readText(_ id: Int32) {
            at += 9
            let color = integer(UInt32.self)
            at += 4
            let flags = integer(UInt8.self)
            at += 8
            let label = string()
            texts[id] = label
            textColors[label] = color
            textFlags[label] = flags
            if flags & 0x80 != 0 {
                for _ in 0..<integer(Int32.self) { at += 4; readSymbol() }
            }
            if flags & 0x20 != 0 {
                decorations[label] = (0..<integer(Int32.self)).map { _ in
                    Decoration(start: integer(Int32.self), end: integer(Int32.self),
                               lines: integer(UInt8.self), pattern: integer(UInt8.self), color: integer(UInt32.self))
                }
            }
            if flags & 4 != 0 {
                let options = integer(UInt8.self), locale = string(), size = float()
                typography[label] = (options & 1 != 0, options & 2 != 0, locale, size, (0..<integer(Int32.self)).map { _ in
                    TypographyRun(start: integer(Int32.self), end: integer(Int32.self), locale: string(), size: float())
                })
            }
        }
        func drawing(_ id: Int32) {
            for _ in 0..<integer(Int32.self) {
                let tag = integer(UInt8.self)
                drawingTags.append(tag)
                switch tag {
                case 0:
                    at += 29
                    for _ in 0..<integer(Int32.self) { _ = path(); at += 3 }
                    for _ in 0..<integer(Int32.self) {
                        let filter = integer(UInt8.self)
                        if filter == 4 {
                            shaderEffects()
                        } else if filter == 6 {
                            drawingMatrices.append((integer(UInt8.self), (0..<20).map { _ in float() }))
                        } else {
                            at += [5, 16, 36, 0, 0, 18][Int(filter)]
                        }
                    }
                case 1:
                    _ = path(); _ = paint(); fillRules.append(integer(UInt8.self))
                case 2:
                    _ = path(); _ = paint(); at += 14
                    let count = integer(Int32.self)
                    at += 4 * Int(count)
                case 3, 4, 7, 8:
                    at += 16
                    readText(id)
                    if tag >= 7 { _ = paint() }
                case 5:
                    drawingImageRects.append((0..<4).map { _ in float() })
                    let kind = integer(UInt8.self)
                    if kind == 0 { readSymbol() }
                    if kind == 1 || kind == 2 {
                        let name = kind == 1 ? string() : ""
                        if kind == 2 { imageReferences[id] = integer(Int32.self); imageScales.append(float()) }
                        images.append(Image(name: name, tint: integer(UInt8.self) == 1 ? integer(UInt32.self) : nil))
                        at += 17
                    }
                case 6: drawing(id)
                case 9:
                    let paragraph = integer(Int32.self), isNew = integer(UInt8.self) != 0
                    if isNew {
                        at += 8
                        let hasPaint = integer(UInt8.self) != 0
                        readText(id)
                        if hasPaint { _ = paint() }
                    }
                    let clips = integer(Int32.self)
                    measuredParagraphs.append((paragraph, isNew, clips))
                    at += 16 * Int(clips)
                default: Issue.record("unknown drawing command")
                }
            }
        }
        while at < bytes.count {
            batchCount += 1
            #expect(integer(UInt32.self) == Wire.magic)
            #expect(integer(UInt16.self) == Wire.major)
            at += 10
            let end = at - 16 + Int(integer(UInt32.self)), count = integer(UInt32.self)
            for _ in 0..<count {
                let op = Wire.Op(rawValue: integer(UInt8.self))!, id = integer(Int32.self)
                operations.append(op)
                switch op {
                case .scheme: scheme = integer(UInt8.self)
                case .inputTraits:
                    inputTraits[id] = (integer(UInt8.self), integer(UInt8.self), integer(UInt8.self) == 1, string())
                case .fieldStyles:
                    at += 8
                    editorRuns[id] = (0..<integer(Int32.self)).map { _ in
                        let start = Int(integer(Int32.self)), end = Int(integer(Int32.self))
                        let flags = integer(UInt16.self)
                        if flags & 1 != 0 { at += 4 }
                        if flags & 2 != 0 { at += 4 }
                        if flags & 128 != 0 { at += 9 }
                        if flags & 256 != 0 { at += 4 }
                        if flags & 512 != 0 { at += 4 }
                        return (start..<end, flags)
                    }
                case .fieldOptions: fieldOptions[id] = (integer(UInt8.self), integer(UInt8.self) == 1)
                case .fieldTypography: fieldTypography[id] = (integer(UInt8.self) == 1, integer(UInt8.self), string(), float())
                case .fieldBorderShape: fieldBorderShapes[id] = integer(UInt8.self)
                case .spokenDetails:
                    inputLabels[id] = (0..<integer(Int32.self)).map { _ in string() }
                    customContent[id] = (0..<integer(Int32.self)).map { _ in
                        AccessibilityCustomContentEntry(label: string(), value: string(), isImportant: integer(UInt8.self) == 1)
                    }
                case .hover: hover.insert(id)
                case .help: help[id] = string()
                case .numericText:
                    let action = integer(UInt8.self)
                    if action == 0 { digitProgress.append(float()) }
                    else { digitActions.append(action) }
                case .localTransfer: transfers[id] = integer(UInt8.self)
                case .spokenTransferPoints:
                    func point() -> (CGPoint, String)? {
                        guard integer(UInt8.self) == 1 else { return nil }
                        return (CGPoint(x: CGFloat(float()), y: CGFloat(float())), string())
                    }
                    dragPoints[id] = point()
                    dropPoints[id] = point()
                case .scrollEdgeEffects:
                    at += 4
                    scrollEdgeBands[id] = (0..<4).map { _ in (integer(UInt8.self), float()) }
                case .keyInterest: keyInterest = integer(UInt8.self) == 1
                case .focusable: focusable[id] = integer(UInt8.self) == 1
                case .create: break
                case .destroy: destroyed.insert(id)
                case .report: reports.append(string())
                case .pictureName: pictureNames.append(string())
                case .imageData:
                    let length = Int(integer(Int32.self))
                    imageData[id] = Data(bytes[at..<(at + length)])
                    at += length
                case .releaseImage: releasedImages.append(id)
                case .resizeImage: imageResizes.append([Float(integer(UInt8.self)), float(), float(), float(), float()])
                case .service:
                    switch integer(UInt8.self) {
                    case 0: services.append(.haptic(DartService.Haptic(rawValue: integer(UInt8.self))!))
                    case 1: services.append(.announcement(string()))
                    case 2: services.append(.dragOffer(string()))
                    case 3: services.append(.screen(string(), final: false))
                    case 4: services.append(.screen(string(), final: true))
                    default: preconditionFailure("Unknown service")
                    }
                case .accessibility:
                    func text() -> String? { integer(UInt8.self) == 1 ? string() : nil }
                    var it = Spoken(flags: integer(UInt8.self))
                    it.label = text(); it.value = text(); it.hint = text(); it.identifier = text()
                    it.added = Int(integer(Int32.self)); it.removed = Int(integer(Int32.self))
                    it.level = integer(UInt8.self); it.children = integer(UInt8.self); it.isOn = integer(UInt8.self)
                    it.priority = float()
                    for _ in 0..<integer(Int32.self) { it.actions.append("\(Wire.AccessibilityAction(rawValue: integer(UInt8.self))!) \(string())") }
                    spoken[id] = it
                case .spokenSpelling:
                    spelledRanges[id] = (0..<integer(Int32.self)).map { _ in
                        let start = Int(integer(Int32.self))
                        return start..<Int(integer(Int32.self))
                    }
                case .frame:
                    origins[id] = CGPoint(x: CGFloat(float()), y: CGFloat(float()))
                    frames[id] = CGSize(width: CGFloat(float()), height: CGFloat(float()))
                case .clipOptions: clipOptions.append(integer(UInt8.self))
                case .systemGestureExclusion: systemGestureEdges[id] = integer(UInt8.self)
                case .symbolTransition:
                    let motion = integer(UInt8.self)
                    symbolTransitions.append((id, motion, motion == 0 ? 0 : integer(UInt8.self), motion == 0 ? 1 : float()))
                case .presentation:
                    let values = (0..<8).map { _ in float() }
                    presentationScale[id] = values[1]
                    presentationY[id] = values[6]
                    presentations.append(values)
                case .children: children[id] = (0..<integer(Int32.self)).map { _ in integer(Int32.self) }
                case .content, .imageReference:
                    let kind = Wire.NodeKind(rawValue: integer(UInt8.self))!
                    kinds[id] = kind
                    switch kind {
                    case .container, .untouchable: break
                    case .sheet, .glassSheet, .unevenGlassSheet:
                        sheetExpansion[id] = float()
                        sheetGlassRadii[id] = kind == .sheet ? nil : float()
                        sheetBottomRadii[id] = kind == .unevenGlassSheet ? float() : nil
                    case .touch:
                        let flags = integer(UInt8.self)
                        at += 12
                        if flags & 32 != 0 {
                            let count = Int(integer(UInt8.self))
                            at += 8 * count
                        }
                        if flags & 64 != 0 { spatial.insert(id) }
                        if flags & 128 != 0 { inputKinds[id] = integer(UInt8.self) }
                    case .gesture:
                        let flags = integer(UInt8.self)
                        gestures[id] = flags
                        if flags & 2 != 0 { at += 8 }
                    case .transform:
                        at += 8
                        scales[id] = CGSize(width: CGFloat(float()), height: CGFloat(float()))
                        at += 12
                    case .projection: at += 36
                    case .opacity: opacities.append(float())
                    case .image:
                        if op == .imageReference {
                            imageReferences[id] = integer(Int32.self)
                            imageScales.append(float())
                            if integer(UInt8.self) == 1 { at += 4 }
                        } else {
                            images.append(Image(name: string(), tint: integer(UInt8.self) == 1 ? integer(UInt32.self) : nil))
                        }
                    case .symbol: readSymbol()
                    case .clip: _ = path()
                    case .contentShape:
                        _ = path()
                        hitShapes[id] = integer(UInt8.self) == 1
                    case .scroll:
                        func point() -> CGPoint { CGPoint(x: CGFloat(float()), y: CGFloat(float())) }
                        let flags = integer(UInt8.self), bounce = integer(UInt8.self), extent = point(), request = integer(Int32.self), offset = point()
                        let hasAnchor = integer(UInt8.self) == 1, anchor = point()
                        var insets = EdgeInsets()
                        if flags & 128 != 0 {
                            insets.leading = CGFloat(float()); insets.top = CGFloat(float())
                            insets.trailing = CGFloat(float()); insets.bottom = CGFloat(float())
                        }
                        if bounce & 64 != 0 { _ = float() }
                        scrolls[id] = Scroll(flags: flags, bounce: bounce, extent: CGSize(width: extent.x, height: extent.y), request: request, offset: offset, anchor: hasAnchor ? anchor : nil, indicatorInsets: insets)
                    case .mask, .maskSource, .compositingGroup: break
                    case .blur: transitionBlurs[id] = float(); at += 1
                    case .blend: at += 1
                    case .shaderEffect: shaderEffects()
                    case .backgroundExtension: backgroundExtensions[id] = (0..<4).map { _ in float() }
                    case .glassSurface:
                        _ = path()
                        at += 8
                        glassSurfaces.append((integer(UInt8.self), integer(Int32.self), float(), integer(Int32.self), integer(Int32.self), integer(UInt8.self)))
                        at += 4
                    case .shadow: at += 16
                    case .shape, .shadowedShape, .innerShadowedShape:
                        if kind != .shape { at += 16 }
                        let elements = path(), size = CGSize(width: CGFloat(float()), height: CGFloat(float())), fill = paint(), stroke = paint(), width = float()
                        shapeFlags.append(integer(UInt8.self))
                        at += 9
                        let dashes = (0..<Int(integer(Int32.self))).map { _ in float() }
                        shapeFills[id] = fill.color
                        shapes.append(Shape(elements: elements, size: size, fill: fill.color, stroke: stroke.color, gradientStops: fill.stops + stroke.stops, lineWidth: width, dashes: dashes))
                    case .color: colorValues[id] = integer(UInt32.self)
                    case .button: buttonFlags[id] = integer(UInt8.self); buttons.append(id)
                    case .unsupported: _ = string()
                    case .text, .textWithPaint:
                        readText(id)
                        if kind == .textWithPaint { _ = paint() }
                    case .textDrawing:
                        readText(id)
                        textDrawingInsets = (0..<4).map { _ in float() }
                        drawing(id)
                    case .drawing: drawing(id)
                    case .texture: textures[id] = (integer(Int32.self), integer(UInt8.self) != 0)
                    case .textField:
                        fieldCarriesText[id] = integer(UInt8.self) == 1
                        texts[id] = string(); at += 8; _ = string(); at += 9 + 4 + 2
                        fieldLines[id] = integer(UInt8.self)
                        at += 1
                        fields.append(id)
                    }
                }
            }
            #expect(at == end)
        }
    }
}

@Suite(.serialized) @MainActor struct SessionTests {
    private let text = FixedText()
    func session<V: View>(_ view: V, images: [String: CatalogImage] = [:], time: Double = 100) -> Session {
        Session(id: 7, measurer: text, images: images, size: CGSize(width: 300, height: 600), pixelRatio: 2, time: time, phase: .active) {
            ViewGraph(rootView: view, backend: $0)
        }
    }
    func frame(_ session: Session, _ time: Double) -> Batch {
        session.frame(time: time, size: CGSize(width: 300, height: 600), pixelRatio: 2)
        session.observeField()
        return Batch(session.takeBatch() ?? [])
    }

    @Test func fontsChangedRemeasuresMountedText() throws {
        text.fixedWidth = 42
        let host = session(HStack(spacing: 0) { Text("Late"); Spacer() })
        defer { host.tearDown() }
        let initial = frame(host, 100)
        let id = try #require(initial.texts.first { $0.value == "Late" }?.key)
        #expect(initial.frames[id]?.width == 42)
        let count = text.count
        text.fixedWidth = 91
        host.handle(.fontsChanged, node: 0, a: 0)
        #expect(host.requestFrame())
        let updated = frame(host, 101)
        #expect(text.count > count)
        #expect(updated.frames[id]?.width == 91)
        #expect(!updated.destroyed.contains(id))
    }

    @Test func aSecondSessionAcceptsItsFirstEditAndKeyboardInset() throws {
        struct Entry: View {
            @State private var value = ""
            var body: some View {
                VStack {
                    SecureField("Entry", text: $value)
                    Button("Next") {}.disabled(value.isEmpty)
                }
            }
        }
        defer { Session.current = nil }
        for id: Int32 in [1, 2] {
            let host = Session(id: id, measurer: text, size: CGSize(width: 300, height: 600), pixelRatio: 2, time: 100, phase: .active) {
                ViewGraph(rootView: Entry(), backend: $0)
            }
            Session.current = host
            let tag = id == 1 ? "fr-CA" : "de-AT"
            host.setLocale(tag)
            host.followTimeZone()
            let first = frame(host, 100)
            #expect(host.graph._environment.locale == Locale(identifier: tag))
            #expect(host.graph._environment.calendar.locale == Locale(identifier: tag))
            let field = try #require(first.fields.first), button = try #require(first.buttons.first)
            let y = try #require(host.backend.node(field)?.frame.minY)
            #expect(first.buttonFlags[button].map { $0 & 1 } == 0)
            if id == 2 {
                let stale = Calls.run(session: 1) { Issue.record("Retired session reached the new graph") }
                #expect(stale.pointee.session == 2)
                sf_detach(1)
            }
            _ = Calls.run(session: id) { host.handle(.focusGained, node: field, a: 0) }
            _ = Calls.run(session: id) { host.edit(.init(text: "x", selection: 1..<1), node: field, sequence: 1) }
            #expect(host.field?.observed.text == "x")
            #expect(host.stats.order_errors == 0)
            var metrics = sf_view_metrics()
            metrics.font_scale = 1
            metrics.keyboard.bottom = 180
            host.setMetrics(metrics)
            let changed = frame(host, 101)
            #expect(changed.buttonFlags[button].map { $0 & 1 } == 1)
            #expect(try #require(host.backend.node(field)?.frame.minY) < y)
            sf_detach(id)
        }
    }

    @Test func closingSessionReleasesWindow() {
        weak var graph: ViewGraph?
        do {
            let host = session(NavigationStack {
                ScrollView { TextField("Field", text: .constant("")) }
                    .sheet(isPresented: .constant(false)) { Text("Sheet") }
            })
            graph = host.graph
            _ = frame(host, 100)
            host.tearDown()
        }
        #expect(graph == nil)
    }

    private struct Form: View {
        var limit = 100
        @State private var text = "hello"
        @State private var sent = 0
        var body: some View {
            VStack {
                TextField("field", text: Binding(get: { text }, set: { text = String($0.prefix(limit)) }))
                Button("send") { text = ""; sent += 1 }
                Text("sent \(sent)")
            }
        }
    }
    private func edit(_ session: Session, _ field: Int32, _ number: Int64, _ text: String, composing: Bool = false) -> FocusedField.Answer? {
        let end = text.utf16.count
        session.edit(.init(text: text, selection: end..<end, isComposing: composing), node: field, sequence: number)
        session.observeField()
        return session.takeAnswer()?.answer
    }

    @Test(arguments: [Edge.Set.leading, .bottom])
    func sectionMarginsKeepMarkedText(edge: Edge.Set) throws {
        struct Notes: View {
            let edge: Edge.Set
            @State private var title = ""
            var body: some View {
                _SwiftUICore.Form {
                    Section {
                        TextField("Title", text: $title)
                    }.listSectionMargins(edge, title.isEmpty ? nil : 42)
                }
            }
        }
        let host = session(Notes(edge: edge))
        defer { host.tearDown() }
        let field = try #require(frame(host, 100).fields.first)
        host.handle(.focusGained, node: field, a: 0)
        _ = host.takeAnswer()
        #expect(edit(host, field, 1, "ni", composing: true) == nil)
        let adjusted = frame(host, 100.016)
        #expect(!adjusted.destroyed.contains(field))
        #expect(host.field?.id == field)
        #expect(edit(host, field, 2, "你") == nil)
        #expect(host.field?.observed.text == "你")
        #expect(edit(host, field, 3, "") == nil)
        _ = frame(host, 100.032)
        #expect(host.field?.id == field)
        #expect(host.stats.refused_edits == 0 && host.stats.order_errors == 0)
    }

    @Test func aClearIsAnsweredBeforeTheNextKey() throws {
        let session = session(Form()), first = frame(session, 100)
        let field = try #require(first.fields.first), send = try #require(first.buttons.first)
        #expect(first.texts[field] == "hello")
        session.handle(.focusGained, node: field, a: 0)
        _ = session.takeAnswer()
        session.handle(.primary, node: send, a: 0)
        session.observeField()
        #expect(session.takeAnswer()?.answer == .write(TextFieldValue(text: "")), "with the tap, not with the next frame")
        #expect(edit(session, field, 1, "x") == nil)
        let next = frame(session, 100.016)
        #expect(next.fieldCarriesText[field] == false, "a frame does not carry the focused field's text")
        #expect(next.texts.values.contains("sent 1"))
        #expect(session.takeAnswer() == nil)
        #expect(session.stats.refused_edits == 0 && session.stats.order_errors == 0)
    }

    @Test func aLimitDoesNotDisturbAComposition() throws {
        let session = session(Form(limit: 5)), field = try #require(frame(session, 100).fields.first)
        session.handle(.focusGained, node: field, a: 0)
        _ = session.takeAnswer()
        #expect(edit(session, field, 1, "你好世jie", composing: true) == nil)
        #expect(session.stats.suppressed_transforms == 1)
        // Neither a frame nor another call brings the suppressed value back.
        for step in 1...3 {
            _ = frame(session, 100 + Double(step) / 60)
            #expect(session.takeAnswer() == nil)
        }
        #expect(edit(session, field, 2, "你好世jiem", composing: true) == nil)
        // The commit gets a fresh answer.
        #expect(edit(session, field, 3, "你好世界面") == nil)
        #expect(edit(session, field, 4, "你好世界面a") == .transform(TextFieldValue(text: "你好世界面")))
        #expect(edit(session, field, 5, "你好世界面b") == .transform(TextFieldValue(text: "你好世界面")), "also when the binding did not change")
    }

    @Test func anAppWriteEndsAComposition() throws {
        let session = session(Form()), first = frame(session, 100)
        let field = try #require(first.fields.first), send = try #require(first.buttons.first)
        session.handle(.focusGained, node: field, a: 0)
        _ = session.takeAnswer()
        #expect(edit(session, field, 1, "helloni", composing: true) == nil)
        session.handle(.primary, node: send, a: 0)
        session.observeField()
        #expect(session.takeAnswer()?.answer == .write(TextFieldValue(text: "")))
    }

    @Test func orderErrorsAreCountedAndOldEditsIgnored() throws {
        let session = session(Form()), field = try #require(frame(session, 100).fields.first)
        session.handle(.focusGained, node: field, a: 0)
        _ = edit(session, field, 1, "a")
        _ = edit(session, field, 3, "b")
        #expect(session.stats.order_errors == 1)
        _ = edit(session, field, 2, "old")
        #expect(session.stats.order_errors == 2)
        #expect(session.field?.observed.text == "b")
        _ = edit(session, field, 4, "c")
        #expect(session.stats.order_errors == 2)
    }

    @Test func aSuppressedChangeIsShownWhenTheFieldLosesFocus() throws {
        let session = session(Form(limit: 5)), field = try #require(frame(session, 100).fields.first)
        session.handle(.focusGained, node: field, a: 0)
        _ = session.takeAnswer()
        #expect(edit(session, field, 1, "你好世jie", composing: true) == nil)
        _ = frame(session, 100.1)
        session.handle(.focusLost, node: field, a: 0)
        #expect(session.takeAnswer()?.answer == .write(TextFieldValue(text: "你好世ji")))
    }

    private struct Composed: View {
        @State private var text = ""
        var body: some View {
            TextField("field", text: Binding(get: { text }, set: { text = $0.precomposedStringWithCanonicalMapping }))
        }
    }

    @Test func aTextWithOtherCodeUnitsIsAnotherText() throws {
        let session = session(Composed()), field = try #require(frame(session, 100).fields.first)
        session.handle(.focusGained, node: field, a: 0)
        _ = session.takeAnswer()
        let answer = edit(session, field, 1, "e\u{301}")
        #expect(answer == .transform(TextFieldValue(text: "\u{E9}")))
        #expect(answer != .transform(TextFieldValue(text: "e\u{301}")))
    }

    private struct Choice: View {
        @State private var items = ["first", "second"]
        @State private var selected = 0
        var body: some View {
            VStack {
                TextField("field", text: $items[selected])
                Button("next") { selected = 1 }
                Text(items.joined(separator: ","))
            }
        }
    }

    @Test func anEditOfTheOldBindingDoesNotReachTheNewOne() throws {
        let session = session(Choice()), first = frame(session, 100)
        let field = try #require(first.fields.first), next = try #require(first.buttons.first)
        session.handle(.focusGained, node: field, a: 0)
        _ = session.takeAnswer()
        session.handle(.primary, node: next, a: 0)
        #expect(edit(session, field, 1, "firstx") == nil)
        let shown = Batch({ session.frame(time: 100.1, size: CGSize(width: 300, height: 600), pixelRatio: 2); return session.takeBatch() ?? [] }())
        #expect(shown.texts.values.contains("firstx,second"))
        session.observeField()
        #expect(session.takeAnswer()?.answer == .write(TextFieldValue(text: "second")))
    }

    private struct Selecting: View {
        @State private var text = "hello"
        @State private var selection: TextSelection?
        var body: some View {
            VStack {
                TextEditor(text: $text, selection: $selection)
                Button("clear") { text = "" }
            }
        }
    }

    @Test func aSelectionPastTheEndOfAShorterTextIsItsEnd() throws {
        let session = session(Selecting()), first = frame(session, 100)
        let field = try #require(first.fields.first), clear = try #require(first.buttons.first)
        session.handle(.focusGained, node: field, a: 0)
        _ = session.takeAnswer()
        // Equal text, another selection
        session.edit(.init(text: "hello", selection: 1..<5), node: field, sequence: 1)
        #expect(session.takeAnswer() == nil)
        #expect(session.field?.observed.selection == 1..<5)
        // The selected part is replaced.
        #expect(edit(session, field, 2, "hx") == nil)
        #expect(session.field?.observed == TextFieldValue(text: "hx", selection: 2..<2))
        session.handle(.primary, node: clear, a: 0)
        session.observeField()
        #expect(session.takeAnswer()?.answer == .write(TextFieldValue(text: "", selection: 0..<0)))
        #expect(edit(session, field, 3, "x") == nil)
    }

    private struct Replacing: View {
        @State private var text = "a\u{E9}b"
        @State private var selection: TextSelection?
        var body: some View {
            TextEditor(text: Binding(get: { text }, set: { text = $0.replacingOccurrences(of: "!", with: "") }), selection: $selection)
        }
    }

    /// The old selection has other offsets in the new text, because its indices count bytes. The setter did not touch it.
    @Test func anotherTextDoesNotLookLikeAMovedSelection() throws {
        let session = session(Replacing()), field = try #require(frame(session, 100).fields.first)
        session.handle(.focusGained, node: field, a: 0)
        _ = session.takeAnswer()
        session.edit(.init(text: "a\u{E9}b", selection: 1..<2), node: field, sequence: 1)
        #expect(session.takeAnswer() == nil)
        session.edit(.init(text: "axyb", selection: 1..<1), node: field, sequence: 2)
        #expect(session.takeAnswer() == nil)
        #expect(session.field?.observed == TextFieldValue(text: "axyb", selection: 1..<1))
    }

    private struct Unselecting: View {
        @State private var text = "one"
        @State private var selection: TextSelection?
        var body: some View { TextEditor(text: Binding(get: { text }, set: { text = $0; selection = nil }), selection: $selection) }
    }

    @Test func aSetterThatTakesTheSelectionAwayIsRespected() throws {
        let session = session(Unselecting()), field = try #require(frame(session, 100).fields.first)
        session.handle(.focusGained, node: field, a: 0)
        _ = session.takeAnswer()
        session.edit(.init(text: "one", selection: 1..<2), node: field, sequence: 1)
        session.edit(.init(text: "oxe", selection: 2..<2), node: field, sequence: 2)
        #expect(session.field?.observed == TextFieldValue(text: "oxe"))
    }

    private struct Vanishing: View {
        @State private var isShown = true
        var body: some View {
            VStack {
                if isShown { TextField("field", text: .constant("x")) }
                Text("hide").onTapGesture { isShown = false }
            }
        }
    }

    /// Also: a view with a tap gesture is something to tap, not a silent container.
    @Test func aFieldThatIsRemovedIsNotFocusedAnyMore() throws {
        let session = session(Vanishing()), first = frame(session, 100)
        let field = try #require(first.fields.first), hide = try #require(first.buttons.first)
        session.handle(.focusGained, node: field, a: 0)
        #expect(session.field != nil)
        session.handle(.primary, node: hide, a: 0)
        _ = frame(session, 100.1)
        #expect(session.field == nil && session.backend.focusedField == nil)
    }

    @Test func aSceneThatStartsInactiveIsInactive() {
        struct Phase: View {
            @Environment(\.scenePhase) private var phase
            var body: some View { Text("\(phase)") }
        }
        let session = Session(id: 7, measurer: text, size: CGSize(width: 300, height: 600), pixelRatio: 2, time: 0, phase: .inactive) {
            ViewGraph(rootView: Phase(), backend: $0)
        }
        #expect(frame(session, 1).texts.values.contains("inactive"))
    }

    @Test func aCallForAnotherSessionDoesNothing() throws {
        let session = session(Form()), first = frame(session, 100), send = try #require(first.buttons.first)
        Session.current = session
        defer { Session.current = nil }
        let refused = Calls.run(session: 6) { session.handle(.primary, node: send, a: 0) }
        #expect(refused.pointee.session == 7 && refused.pointee.flags == 0 && refused.pointee.batch_length == 0)
        let done = Calls.run(session: 7) { session.handle(.primary, node: send, a: 0) }
        #expect(done.pointee.flags & UInt32(SF_WANTS_FRAME) != 0)
    }

    @Test func staleClientCannotAttach() {
        var old = sf_attach_info()
        old.abi_version = 4
        #expect(SF_ABI_VERSION == 5)
        #expect(sf_attach(&old) == nil)
    }

    @Test func metricsReachFirstLayoutAndChangeTogether() {
        let session = session(Text("body"))
        var metrics = sf_view_metrics()
        metrics.container = sf_insets(top: 30, left: 5, bottom: 20, right: 10)
        metrics.keyboard = sf_insets(top: 0, left: 0, bottom: 180, right: 0)
        metrics.is_dark = 1
        metrics.is_rtl = 1
        metrics.font_scale = 28.0 / 17
        session.setMetrics(metrics)
        let first = frame(session, 100)
        #expect(first.textColors["body"] == 0xFFFF_FFFF)
        #expect(session.graph._environment.dynamicTypeSize == .accessibility1)
        #expect(session.graph._environment.layoutDirection == .rightToLeft)
        #expect(session.graph._environment.colorScheme == .dark)
        metrics.is_rtl = 0
        metrics.is_dark = 0
        metrics.font_scale = 1
        metrics.keyboard = sf_insets()
        session.setMetrics(metrics)
        let second = frame(session, 101)
        #expect(second.textColors["body"] == 0xFF00_0000)
        #expect(session.graph._environment.dynamicTypeSize == .large)
        #expect(session.graph._environment.layoutDirection == .leftToRight)
        #expect(session.graph._environment.colorScheme == .light)
    }

    @Test func phonePagesChooseTheirOwnBackgroundAfterAGroupedList() throws {
        for scheme in [ColorScheme.light, .dark] {
            let grouped: UInt32 = scheme == .light ? 0xfff2f2f7 : 0xff000000
            let plain: UInt32 = scheme == .light ? 0xffffffff : 0xff000000
            for detail in [AnyView(VStack { Text("Detail") }), AnyView(ScrollView { Text("Detail") }),
                           AnyView(List { Text("Detail") }.listStyle(.plain))] {
                let host = session(NavigationStack {
                    List { NavigationLink("Open") { detail.navigationTitle("Page") } }
                        .listStyle(.insetGrouped)
                        .navigationTitle("Root")
                }.environment(\.colorScheme, scheme))
                let root = frame(host, 100)
                #expect(root.shapes.contains { $0.size.width == 300 && $0.size.height > 300 && $0.fill == grouped })
                host.handle(.primary, node: try #require(root.buttons.first), a: 0)
                let pushed = frame(host, 101)
                #expect(pushed.texts.values.contains("Detail"))
                let surfaces = pushed.shapes.filter { $0.size.width == 300 && $0.size.height >= 44 }
                #expect(surfaces.contains { $0.size.height == 600 && $0.fill == plain })
                #expect(surfaces.contains { $0.size.height < 200 && $0.fill == plain })
                #expect(surfaces.allSatisfy { $0.fill == plain })
            }
        }
    }

    @Test func backIsSessionScopedAndReportedOnlyOnce() {
        let session = session(NavigationStack {
            NavigationLink("Go", value: 1).navigationDestination(for: Int.self) { Text("Detail \($0)") }
        })
        Session.current = session
        defer { Session.current = nil }
        let initial = frame(session, 100)
        #expect(sf_back(7).pointee.flags & UInt32(SF_HANDLED_BACK) == 0)
        session.handle(.primary, node: initial.buttons[0], a: 0)
        _ = frame(session, 101)
        #expect(Calls.run(session: 7) {}.pointee.flags & UInt32(SF_CAN_GO_BACK) != 0)
        #expect(sf_back(6).pointee.flags == 0)
        #expect(session.graph.canGoBack)
        #expect(sf_back(7).pointee.flags & UInt32(SF_HANDLED_BACK) != 0)
        _ = frame(session, 102)
        let root = Calls.run(session: 7) {}.pointee.flags
        #expect(root & UInt32(SF_CAN_GO_BACK | SF_HANDLED_BACK) == 0)
    }

    private struct Scale: View {
        @Environment(\.displayScale) private var scale
        var body: some View { Text("scale \(Int(scale))") }
    }

    @Test func theFirstFrameKnowsTheDisplayScale() {
        let session = Session(id: 7, measurer: text, size: CGSize(width: 300, height: 600), pixelRatio: 3, time: 0, phase: .active) {
            ViewGraph(rootView: Scale(), backend: $0)
        }
        session.frame(time: 0, size: CGSize(width: 300, height: 600), pixelRatio: 3)
        #expect(Batch(session.takeBatch() ?? []).texts.values.contains("scale 3"))
    }

    // A divider occupies one display pixel on iOS, including in the stack’s ideal size.
    @Test func dividersTakeOnePixelInStackLayoutWhenTheScaleChanges() {
        let rows = session(VStack(spacing: 0) {
            ForEach(0..<6) { _ in Divider().frame(width: 100) }
        })
        let columns = session(HStack(spacing: 0) { Divider().frame(height: 90) })
        let measurements: [(scale: CGFloat, height: CGFloat, width: CGFloat)] = [
            (2, 3, 0.5), (3, 2, 1.0 / 3), (2.5, 2.4, 0.4), (1, 6, 1),
        ]
        for (index, sample) in measurements.enumerated() {
            for session in [rows, columns] {
                session.frame(time: 100 + Double(index), size: CGSize(width: 300, height: 600), pixelRatio: sample.scale)
            }
            let rowSize = rows.graph.sizeThatFits(.unspecified)
            let columnSize = columns.graph.sizeThatFits(.unspecified)
            #expect(rowSize.width == 100)
            #expect(abs(rowSize.height - sample.height) < 0.00001)
            #expect(columnSize.height == 90)
            #expect(abs(columnSize.width - sample.width) < 0.00001)
        }
    }

    private struct Phases: View {
        @Environment(\.scenePhase) private var phase
        @State private var note = "shown"
        @State private var wide = false
        let saved: @MainActor (String) -> Void
        var body: some View {
            VStack {
                Text(note)
                Color.red.frame(width: wide ? 200 : 100, height: 10)
                Button("go") { withAnimation(.linear(duration: 1)) { wide.toggle() } }
            }
            .onChange(of: phase) { _, phase in
                note = "\(phase)"
                saved("\(phase)")
            }
        }
    }

    @Test func leavingTheScreenUpdatesOnceAndKeepsTheChanges() {
        var saved: [String] = []
        let session = session(Phases { saved.append($0) })
        _ = frame(session, 100)
        session.setPhase(.inactive)
        #expect(saved.isEmpty, "a frame follows")
        session.setPhase(.background)
        #expect(saved == ["inactive", "background"], "without a frame between them the app still sees both")
        #expect(!session.requestFrame())
        #expect(Batch(session.takeBatch() ?? []).texts.values.contains("background"), "Dart gets the change now and paints it later")
        session.setPhase(.inactive)
        #expect(saved.count == 2, "the normal frame does it")
        #expect(session.requestFrame())
        #expect(frame(session, 130).texts.values.contains("inactive"))
        session.setPhase(.active)
        #expect(frame(session, 131).texts.values.contains("active"))
        #expect(saved == ["inactive", "background", "inactive", "active"])
    }

    @Test func changesOfAHiddenStepAreNotLost() {
        let session = session(Phases { _ in })
        _ = frame(session, 100)
        session.setPhase(.background)
        // Nobody took the batch; the next one comes after it.
        session.setPhase(.active)
        let batch = frame(session, 130)
        #expect(batch.texts.values.contains("active"))
        #expect(batch.operations.count > 1)
    }

    @Test func numericTransitionUsesItsTransactionAndComparesValues() throws {
        struct Counter: View {
            @State var small = false
            var body: some View {
                VStack {
                    Text(small ? "9" : "10")
                        .contentTransition(.numericText(value: small ? 9 : 10))
                    Button("Change") { withAnimation(.linear(duration: 1).delay(0.25)) { small.toggle() } }
                }
            }
        }
        let host = session(Counter())
        let first = frame(host, 100)
        let button = try #require(first.buttons.first)
        #expect(first.digitActions.isEmpty)
        #expect(!first.reports.contains("Text: contentTransition"))
        host.handle(.primary, node: button, a: 0)
        let start = frame(host, 102)
        #expect(start.digitActions == [2])
        #expect(start.texts.values.contains("9"))
        #expect(frame(host, 102.125).digitProgress == [0])
        #expect(frame(host, 102.575).digitProgress == [0.5])
        #expect(frame(host, 102.95).digitActions == [3])
        host.handle(.primary, node: button, a: 0)
        #expect(frame(host, 103).digitActions == [1])
        #expect(frame(host, 104.5).digitActions == [3])
        #expect(frame(host, 105).digitProgress.isEmpty)
    }

    @Test func numericTransitionNeedsAnAnimationAndOneLine() throws {
        struct Counter: View {
            @State var changed = false
            var body: some View {
                Button { changed.toggle() } label: {
                    Text(changed ? "8" : "7").contentTransition(.numericText())
                }
            }
        }
        let host = session(Counter())
        let button = try #require(frame(host, 100).buttons.first)
        host.handle(.primary, node: button, a: 0)
        let next = frame(host, 101)
        #expect(next.texts.values.contains("8"))
        #expect(next.digitActions.isEmpty)
        let multiline = session(Text("1\n2").contentTransition(.numericText()))
        #expect(frame(multiline, 100).reports.contains("Text: contentTransition"))
    }

    @Test func anAnimationAfterIdleStartsAtItsBeginning() throws {
        let session = session(Phases { _ in }), button = try #require(frame(session, 100).buttons.first)
        #expect(!session.requestFrame())
        session.handle(.primary, node: button, a: 0)
        #expect(session.requestFrame())
        _ = frame(session, 120)
        #expect(session.graph.hasActiveAnimations, "20 idle seconds are not part of the animation")
        _ = frame(session, 120.5)
        #expect(session.requestFrame())
        _ = frame(session, 121.1)
        _ = frame(session, 121.2)
        #expect(!session.requestFrame())
    }

    // The bridge sends the first line's unrounded metrics and the distance to the next baseline.
    private func useBodyMetrics(lines: Int = 1) {
        text.metrics = { bytes in
            let limit = Int(bytes[13]) // small line limits after the font and colour
            let count = limit == 0 ? lines : min(lines, limit)
            return TextSize(width: 40, height: 17 * 2444.0 / 2048 + CGFloat(count - 1) * 22,
                            firstBaseline: 17 * 1950.0 / 2048, lineHeight: 22)
        }
    }

    @Test func theWireDistinguishesStyleLeadingFromFixedFonts() {
        let styles: [(Font.TextStyle, CGFloat)] = [
            (.largeTitle, 41), (.title, 34), (.title2, 28), (.title3, 25), (.headline, 22),
            (.subheadline, 20), (.body, 22), (.callout, 21), (.footnote, 18), (.caption, 16), (.caption2, 13),
        ]
        let sample = session(Text("A"))
        _ = frame(sample, 100)
        for (style, pitch) in styles {
            let font = Font.system(style, design: .monospaced).resolve()
            var writer = ByteWriter()
            writer.font(font)
            #expect(writer.bytes[8] & 3 == 1)
            #expect(CGFloat(writer.bytes[8] >> 2) + font.size == pitch)
        }
        var writer = ByteWriter()
        writer.font(Font.system(size: 17).resolve())
        #expect(writer.bytes[8] == 0)
    }

    @Test func systemTextRemeasuresOnThePixelGrid() throws {
        useBodyMetrics()
        let sample = session(Text("A"))
        let id = try #require(frame(sample, 100).texts.keys.first)
        guard case .text(var resolved)? = sample.backend.node(id)?.content else { Issue.record("no text"); return }
        #expect(resolved.font.textStyle == .body)
        let measurements: [(scale: CGFloat, height: CGFloat, baseline: CGFloat)] = [
            (2, 20.5, 16), (3, 61.0 / 3, 49.0 / 3), (2.5, 20.4, 16), (1, 21, 16),
        ]
        for (index, expected) in measurements.enumerated() {
            sample.frame(time: 101 + Double(index), size: CGSize(width: 300, height: 600), pixelRatio: expected.scale)
            let size = sample.graph.sizeThatFits(.unspecified)
            #expect(size.width == 40)
            #expect(abs(size.height - expected.height) < 0.00001)
            #expect(abs(sample.backend.firstBaseline(of: resolved) - expected.baseline) < 0.00001)
        }
        resolved.font.name = "Named"
        #expect(sample.backend.firstBaseline(of: resolved) == 17 * 1950.0 / 2048)
        #expect(sample.backend.textLineMetrics(resolved) == nil)
        var writer = ByteWriter()
        writer.font(resolved.font)
        #expect(writer.bytes.last == 2)
        #expect(resolved.unsupportedParts.contains("custom font"))
    }

    @Test func extraLinesTakeTheDistanceBetweenBaselines() {
        useBodyMetrics(lines: 3)
        let sample = session(Text("A\nB\nC"))
        _ = frame(sample, 100)
        #expect(sample.graph.sizeThatFits(.unspecified).height == 64.5)
        #expect(sample.graph.sizeThatFits(.init(width: nil, height: 41)).height == 20.5)
        #expect(sample.graph.sizeThatFits(.init(width: nil, height: 42.5)).height == 42.5)
        let aligned = session(HStack(alignment: .lastTextBaseline) {
            Text("A\nB\nC")
            Color.red.frame(width: 10, height: 70)
        })
        _ = frame(aligned, 100)
        #expect(aligned.graph.sizeThatFits(.unspecified).height == 74.5)
        useBodyMetrics()
        let reserved = session(Text("A").lineLimit(3, reservesSpace: true))
        _ = frame(reserved, 100)
        #expect(reserved.graph.sizeThatFits(.unspecified).height == 64.5)
    }

    @Test func hardBreaksSurviveTheUnboundedStackProbe() throws {
        // The same two strings and Dart measureText results as in measure_test.dart (Ahem).
        text.metrics = { bytes in
            let centred = bytes[17] == 1
            let size: CGFloat = centred ? 17 : 13
            let pitch = size + 5
            let second: CGFloat = bytes[13] == 1 ? 0 : pitch
            return TextSize(width: size * 5, height: size * 2444 / 2048 + second, firstBaseline: size * 1950 / 2048, lineHeight: pitch)
        }
        let sample = session(VStack(spacing: 12) {
            Text(verbatim: "North\nSouth").multilineTextAlignment(.center)
            Text(verbatim: "West\nEast!").font(.footnote).multilineTextAlignment(.trailing).lineLimit(3)
        })
        sample.frame(time: 100, size: CGSize(width: 300, height: 240), pixelRatio: 3)
        let bytes = try #require(sample.takeBatch())
        let batch = Batch(bytes)
        let expected: [(String, CGFloat, CGFloat)] = [("North\nSouth", 85, 127.0 / 3), ("West\nEast!", 65, 101.0 / 3)]
        for (label, width, height) in expected {
            let id = try #require(batch.texts.first(where: { $0.value == label })?.key)
            let frame = try #require(batch.frames[id])
            #expect(frame.width == width)
            #expect(abs(frame.height - height) < 0.0001)
        }
    }

    @Test func aKnownTextIsMeasuredOnceUntilItsSurroundingsChange() throws {
        let session = session(Text("same")), id = try #require(frame(session, 100).texts.keys.first)
        guard case .text(let same)? = session.backend.node(id)?.content else { Issue.record("no text"); return }
        _ = session.backend.measureText(same, proposal: .unspecified)
        let measured = text.count
        _ = session.backend.measureText(same, proposal: .unspecified)
        #expect(text.count == measured)
        session.backend.textEnvironment.fontGeneration += 1
        _ = session.backend.measureText(same, proposal: .unspecified)
        #expect(text.count == measured + 1)
        var oneLine = same
        oneLine.lineLimit = 1
        _ = session.backend.measureText(oneLine, proposal: .unspecified)
        #expect(text.count == measured + 1, "no line to cut without a width")
        // Two texts that differ in one layout input are two entries.
        var other = same
        other.string = "same\nand more"
        other.lineLimit = 1
        _ = session.backend.measureText(other, proposal: .unspecified)
        other.tracking = 2
        _ = session.backend.measureText(other, proposal: .unspecified)
        #expect(text.count == measured + 3)
    }

    @Test func aWiderPlaceNeedsNoNewMeasure() {
        let session = session(HStack { ForEach(0..<3) { Text("text \($0)").frame(maxWidth: 280) } })
        _ = frame(session, 100)
        #expect(text.widths.filter { $0 < 0 }.count == 3, "each text once without a limit")
        #expect(text.widths.allSatisfy { $0 < 100 }, "FixedText is 100 wide: \(text.widths)")
    }

    @Test func aRowMeasuresEachTextOnce() {
        text.fixedWidth = 80.2
        let session = session(HStack { ForEach(0..<3) { Text("text \($0)").padding(2).layoutPriority(0) } })
        _ = frame(session, 100)
        #expect(text.widths == [-1, -1, -1], "not for an offer of nothing, not for its own width in pixels: \(text.widths)")
    }

    @Test func negativeTrackingIsMeasuredForEachWidth() throws {
        let session = session(Text("WWW ii").tracking(-10)), id = try #require(frame(session, 100).texts.keys.first)
        guard case .text(let narrow)? = session.backend.node(id)?.content else { Issue.record("no text"); return }
        text.widths = []
        _ = session.backend.measureText(narrow, proposal: .init(width: 150, height: nil))
        #expect(text.widths == [150], "its start can be wider than all of it")
    }

    @Test func systemFontWeightInterpolatesBetweenNamedStops() {
        let weights: [Font.Weight] = [.ultraLight, .thin, .light, .regular, .medium, .semibold, .bold, .heavy, .black]
        for (index, weight) in weights.enumerated() {
            #expect(Font.Weight.variableAxis(weight.value) == UInt16((index + 1) * 100))
        }
        #expect(Font.Weight.variableAxis(0.35) == 650)
        #expect(Font.Weight.variableAxis(-0.2) == 350)
        #expect(Font.Weight.variableAxis(.nan) == 400)
    }

    @Test func trackingOnARangeSurvivesMeasurementAndDisplay() throws {
        let label = Text("😀ab").tracking(-2.5).underline() + Text("c")
        let host = session(label)
        let batch = frame(host, 100)
        let id = try #require(batch.texts.keys.first)
        let styles = try #require(batch.decorations["😀abc"])
        #expect(styles.first?.lines == 1)
        #expect(styles.last == .init(start: 0, end: 4, lines: 0, pattern: 0x80, color: Float(-2.5).bitPattern))
        #expect(!batch.reports.contains("Text: styled runs"))
        guard case .text(let resolved)? = host.backend.node(id)?.content else { Issue.record("no text"); return }
        text.widths = []
        _ = host.backend.measureText(resolved, proposal: .init(width: 150, height: nil))
        #expect(text.widths == [150])
    }

    @Test func aFailedMeasureIsNotTriedTwice() throws {
        let session = session(Text("text")), id = try #require(frame(session, 100).texts.keys.first)
        guard case .text(var other)? = session.backend.node(id)?.content else { Issue.record("no text"); return }
        other.string = "another"
        text.isBroken = true
        let count = text.count
        #expect(session.backend.measureText(other, proposal: .init(width: 50, height: nil)) == .zero)
        #expect(text.count == count + 1)
    }

    @Test func aDragGestureDoesNotTakeTheTapsOfItsButton() {
        let session = session(Button { } label: { Color.red.gesture(DragGesture()) })
        let first = frame(session, 100)
        #expect(first.buttons.count == 1)
        #expect(first.kinds.values.contains(.touch))
        #expect(!first.reports.contains("gesture"))
    }

    /// As on iOS: tinted text without a bezel, as large as its label.
    @Test func anAutomaticButtonIsItsTintedLabel() throws {
        let green = Color(.sRGB, red: 0, green: 1, blue: 0), black = Color(.sRGB, red: 0, green: 0, blue: 0)
        let batch = frame(session(VStack {
            Text("accent").foregroundStyle(Color.accentColor)
            Text("red").foregroundStyle(Color.red)
            Button("automatic") {}
            Button("named") {}.buttonStyle(.automatic)
            Button("tinted") {}.tint(green)
            Button("own colour") {}.foregroundStyle(black)
            Button("destructive", role: .destructive) {}
            Button("plain") {}.buttonStyle(.plain)
            Text("text")
        }), 100)
        let colors = batch.textColors
        #expect(colors["accent"] != colors["text"])
        #expect(colors["automatic"] == colors["accent"] && colors["named"] == colors["accent"])
        #expect(colors["tinted"] == 0xFF00FF00 && colors["own colour"] == 0xFF000000)
        #expect(colors["destructive"] == colors["red"] && colors["plain"] == colors["text"])
        #expect(batch.reports.isEmpty)
        #expect(batch.buttons.count == 6 && batch.buttons.allSatisfy { batch.frames[$0] == CGSize(width: 100, height: 20) })
        // First 5 buttons are borderless (flags = 3), last is plain (flags = 19).
        #expect(batch.buttons.map { batch.buttonFlags[$0] } == [3, 3, 3, 3, 3, 19])
    }

    /// As on iOS: only the label, without the arrow of a pull-down button.
    @Test func anAutomaticMenuIsItsTintedLabel() {
        let batch = frame(session(VStack { Menu("menu") { Button("item") {} }; Text("accent").foregroundStyle(Color.accentColor) }), 100)
        #expect(batch.textColors["menu"] == batch.textColors["accent"])
        #expect(batch.symbols.isEmpty && batch.reports.isEmpty)
        #expect(batch.buttons.count == 1 && batch.buttons.allSatisfy { batch.frames[$0] == CGSize(width: 100, height: 20) })
    }

    @Test func borderedButtonsUsePhoneFacesAndPressOpacity() throws {
        let buttons = VStack {
            Button("normal", role: .destructive) {}.buttonStyle(.bordered).tint(.green)
            Button("prominent", role: .destructive) {}.buttonStyle(.borderedProminent).tint(.green)
            Button("disabled") {}.buttonStyle(.borderedProminent).tint(.green).disabled(true)
            Button("borderless") {}.buttonStyle(.borderless)
        }
        let light = frame(session(buttons), 100)
        #expect(light.reports.isEmpty)
        #expect(light.buttons.map { light.buttonFlags[$0] } == [19, 19, 18, 3])
        #expect(light.buttons.map { light.frames[$0] } == [
            CGSize(width: 124, height: 34), CGSize(width: 124, height: 34),
            CGSize(width: 124, height: 34), CGSize(width: 100, height: 20)
        ])
        #expect(light.textColors["normal"] == 0xFFFF383C)
        #expect(light.textColors["prominent"] == 0xFFFFFFFF)
        func faces(_ batch: Batch) -> [UInt32] {
            batch.buttons.flatMap { button in
                (batch.children[button] ?? []).compactMap { batch.shapeFills[$0] }
            }
        }
        #expect(faces(light) == [0x2E34C759, 0xFFFF383C, 0x29787880])
        let dark = frame(session(buttons.environment(\.colorScheme, .dark)), 100)
        #expect(dark.buttons.map { dark.buttonFlags[$0] } == [27, 27, 26, 11])
        #expect(faces(dark) == [0x4030D158, 0xFFFF4245, 0x52767680])
    }

    private struct ShowsPress: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View { Text(configuration.isPressed ? "held" : "free") }
    }

    @Test func aStyleOfTheAppSeesThatItsButtonIsHeld() throws {
        let session = session(Button("a") {}.buttonStyle(ShowsPress())), first = frame(session, 100)
        let button = try #require(first.buttons.first)
        #expect(first.buttonFlags[button] == 5 && Array(first.texts.values) == ["free"])
        session.handle(.pressed, node: button, a: 1)
        #expect(Array(frame(session, 101).texts.values) == ["held"])
        session.handle(.pressed, node: button, a: 0)
        #expect(Array(frame(session, 102).texts.values) == ["free"])
    }

    @Test func aDisabledButtonIsNeverHeld() throws {
        let session = session(Button("a") {}.buttonStyle(ShowsPress()).disabled(true)), button = try #require(frame(session, 100).buttons.first)
        session.handle(.pressed, node: button, a: 1)
        #expect(frame(session, 101).texts.isEmpty)
    }

    @Test func whatCannotBeDrawnIsReported() {
        let log = HostLog.write
        defer { HostLog.write = log }
        nonisolated(unsafe) var lines: [String] = []
        HostLog.write = { lines.append($0) }
        let session = session(VStack { ColorPicker("Color", selection: .constant(.red)); Text("a").baselineOffset(2).redacted(reason: .placeholder)
            Button("b") {}.buttonStyle(.bordered).buttonRepeatBehavior(.enabled) })
        _ = frame(session, 100)
        #expect(session.stats.unsupported >= 2)
        #expect(lines.contains { $0.contains("colorWell") } && lines.contains { $0.contains("baselineOffset") })
        #expect(lines.contains { $0.contains("Button: buttonRepeatBehavior") })
        session.backend.share(["a"])
        #expect(lines.contains { $0.contains("share") })
    }

    @Test func redactedContentLeavesOnlyPlaceholders() throws {
        var measured: [[UInt8]] = []
        text.metrics = { measured.append($0); return TextSize(width: 40, height: 20, firstBaseline: 15, lineHeight: 20) }
        let host = session(VStack {
            (Text(verbatim: "Hidden ") + Text(verbatim: "word").bold()).redacted(reason: .placeholder)
            Image(systemName: "star").redacted(reason: .placeholder)
        })
        host.frame(time: 100, size: CGSize(width: 300, height: 600), pixelRatio: 2)
        let bytes = try #require(host.takeBatch())
        #expect(!measured.isEmpty)
        #expect(!(measured + [bytes]).contains { String(decoding: $0, as: UTF8.self).contains("Hidden") })
        let batch = Batch(bytes)
        #expect(batch.textFlags["•••••• ••••"] == Wire.TextFlag.redacted)
        #expect(batch.symbols.isEmpty && !batch.colorValues.isEmpty)
    }

    @Test func partialLayerSupportIsReported() {
        let host = session(TextField("a", text: .constant("")).blur(radius: 2).blendMode(.plusDarker))
        let reports = frame(host, 100).reports
        #expect(reports.contains("blur on TextField"))
        #expect(reports.contains("blendMode on TextField"))
        #expect(!reports.contains("blendMode plusDarker"))
    }

    @Test func maskedScrollThumbUsesTheSceneButAnEditorStillReports() {
        let host = session(ScrollView {
            TextField("field", text: .constant(""))
            Color.blue.frame(height: 1000)
        }.mask(Color.white))
        let reports = frame(host, 100).reports
        #expect(!reports.contains("mask on scroll indicators"))
        #expect(reports.contains("mask on TextField"))
    }

    @Test func changingAncestorEffectsReportsExistingEmbeddedViews() throws {
        struct Changing: View {
            @State private var active = false
            var body: some View {
                VStack {
                    Button("toggle") { active.toggle() }
                    ScrollView { TextField("field", text: .constant("")) }
                        .blur(radius: active ? 5 : 0)
                        .shadow(color: active ? .black : .clear, radius: 3)
                        .blendMode(active ? .multiply : .normal)
                }
            }
        }
        let host = session(Changing())
        let initial = frame(host, 100)
        #expect(initial.reports.isEmpty)
        host.handle(.primary, node: try #require(initial.buttons.first), a: 0)
        let changed = frame(host, 101)
        #expect(changed.fields.isEmpty)
        #expect(changed.reports.sorted() == [
            "blendMode on TextField", "blendMode on scroll indicators",
            "blur on TextField", "blur on scroll indicators",
            "shadow on TextField", "shadow on scroll indicators"
        ])
    }

    @Test func layersAndAlignedMasks() {
        let host = session(Color.red.frame(width: 80, height: 40)
            .mask(alignment: .trailing) { Color.white.frame(width: 20) }
            .shadow(radius: 8).blur(radius: 4, opaque: true).drawingGroup().blendMode(.multiply))
        let batch = frame(host, 100)
        #expect(batch.reports.isEmpty)
        for kind: Wire.NodeKind in [.mask, .maskSource, .blur, .shadow, .compositingGroup, .blend] {
            #expect(batch.kinds.values.contains(kind))
        }
        #expect(frame(host, 101).kinds.isEmpty)
    }

    @Test func canvasReportsUnrepresentableImageBoundsAndKeepsFollowingCommands() {
        let batch = frame(session(Canvas { context, _ in
            context.draw(Image(systemName: "minus"), in: CGRect(x: 0, y: 0, width: CGFloat.infinity, height: 10))
            context.draw(Text("After"), at: .zero)
        }), 100)
        #expect(batch.reports.contains("GraphicsContext: non-finite image bounds"))
        #expect(batch.symbols.isEmpty)
        #expect(batch.texts.values.contains("After"))
    }

    @Test func canvasOutlineOverImage() throws {
        // One opaque grey pixel, stretched to the whole drawing.
        let data = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAIAAACQd1PeAAAADElEQVR4nGM4cOAAAASEAkHhja8nAAAAAElFTkSuQmCC")!
        let image = Image(uiImage: try #require(UIImage(data: data)))
        for angle in [0, 90] {
            let view = image.resizable().frame(width: 100, height: 100).overlay {
                Canvas { context, size in
                    context.blendMode = .multiply
                    var path = Path()
                    path.addLines([CGPoint(x: 20, y: 30), CGPoint(x: size.width - 20, y: 30),
                                   CGPoint(x: size.width - 20, y: size.height - 30), CGPoint(x: 20, y: size.height - 30)])
                    path.closeSubpath()
                    let color = Color(red: 1, green: 0.5, blue: 0.25)
                    context.fill(path, with: .color(color))
                    context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: 8, lineJoin: .round))
                }.blendMode(.multiply)
            }.rotationEffect(.degrees(Double(angle)))
            let host = session(view)
            defer { host.tearDown() }
            host.frame(time: 100, size: CGSize(width: 100, height: 100), pixelRatio: 2)
            let bytes = try #require(host.takeBatch())
            if let directory = ProcessInfo.processInfo.environment["CANVAS_TRACE"] {
                try Data(bytes).write(to: URL(fileURLWithPath: directory).appendingPathComponent("outline-\(angle).bin"))
            }
            let batch = Batch(bytes)
            #expect(batch.drawingTags == [0, 1, 2])
            #expect(batch.reports.isEmpty)
        }
    }

    @Test func canvasCommandsAndNestedLayersSurviveTheBatch() {
        let view = Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.blue))
            var copy = context
            copy.translateBy(x: 20, y: 30)
            copy.clip(to: Path(CGRect(x: 0, y: 0, width: 50, height: 30)))
            copy.addFilter(.blur(radius: 2))
            copy.stroke(Path(CGRect(origin: .zero, size: size)), with: .color(.red), style: StrokeStyle(lineWidth: 2, dash: [4, 2]))
            context.drawLayer { layer in
                layer.draw(Text("Caption"), at: .zero)
                layer.draw(Image(systemName: "heart.fill"), in: CGRect(x: 2, y: 4, width: 18, height: 20))
            }
        }
        let session = session(view)
        let first = frame(session, 100)
        #expect(first.kinds.values.contains(.drawing))
        #expect(first.drawingTags == [1, 0, 2, 0, 6, 3, 5])
        #expect(first.texts.values.contains("Caption"))
        #expect(first.symbols.count == 1)
        #expect(first.reports.isEmpty)
        #expect(frame(session, 101).drawingTags.isEmpty)
    }

    @Test func canvasColorMatricesPreserveComponentsAndOptions() {
        let batch = frame(session(Canvas { context, _ in
            let path = Path(CGRect(x: 2, y: 4, width: 20, height: 10))
            context.addFilter(.colorMatrix(ColorMatrix()))
            context.fill(path, with: .color(.red))
            var matrix = ColorMatrix()
            matrix.r2 = 0.5
            matrix.g5 = -0.25
            matrix.b1 = 0.75
            matrix.a3 = 0.25
            matrix.a4 = 0.5
            var copy = context
            copy.addFilter(.colorMatrix(matrix))
            copy.fill(path, with: .color(.red))
            context.addFilter(.colorMatrix(matrix, isPremultiplied: true), options: .linearColor)
            context.stroke(path, with: .color(.blue))
        }), 100)
        let expected: [Float] = [1, 0.5, 0, 0, 0, 0, 1, 0, 0, -0.25, 0.75, 0, 1, 0, 0, 0, 0, 0.25, 0.5, 0]
        #expect(batch.drawingTags == [1, 0, 1, 0, 2])
        #expect(batch.drawingMatrices.map(\.flags) == [0, 3])
        #expect(batch.drawingMatrices.map(\.values) == [expected, expected])
        #expect(batch.reports.isEmpty)
    }

    @Test func canvasColorMatrixReportsNonFiniteCoefficients() {
        let batch = frame(session(Canvas { context, _ in
            var invalid = ColorMatrix()
            invalid.g4 = .infinity
            context.addFilter(.colorMatrix(invalid))
            context.fill(Path(CGRect(x: 2, y: 4, width: 20, height: 10)), with: .color(.red))
        }), 100)
        #expect(batch.drawingTags == [1])
        #expect(batch.drawingMatrices.isEmpty)
        #expect(batch.reports.contains("GraphicsContext.colorMatrix: matrix components must be finite"))
    }

    @Test func canvasStyleGradientsUsePathCoordinates() {
        let gradient = Gradient(colors: [.red, .blue])
        let style = LinearGradient(gradient: gradient, startPoint: .top, endPoint: .bottom)
        let batch = frame(session(Canvas { context, _ in
            let path = Path(CGRect(x: 20, y: 30, width: 80, height: 60))
            context.fill(path, with: .style(style))
            context.stroke(path, with: .foreground, lineWidth: 8)
            context.fill(path, with: .linearGradient(gradient, startPoint: CGPoint(x: 0.5, y: 0), endPoint: CGPoint(x: 0.5, y: 1)))
        }.foregroundStyle(style)), 100)
        #expect(batch.gradientGeometry.map(\.kind) == [4, 4, 32])
    }

    @Test func canvasPointSymbolsMeasureAndDrawTheSameInkBox() {
        let batch = frame(session(Canvas { context, _ in
            let minus = context.resolve(Image(systemName: "minus"))
            context.draw(minus, at: .zero)
            context.draw(minus, in: CGRect(x: 0, y: 0, width: 40, height: 60))
            context.draw(Image(systemName: "minus").resizable(), at: .zero)
        }), 100)
        #expect(batch.drawingImageRects.count == 3)
        let boxes = batch.symbolGeometry
        #expect(boxes.count == 3)
        guard boxes.count == 3, batch.drawingImageRects.count == 3 else { return }
        for i in [0, 2] {
            #expect(batch.drawingImageRects[i].suffix(2) == boxes[i].prefix(2))
            #expect(boxes[i][1] == boxes[i][6])
            #expect(boxes[i][0] > 3 * boxes[i][1])
        }
        #expect(Array(batch.drawingImageRects[1].suffix(2)) == [40, 60])
    }

    @Test func canvasSymbolResizeLimitationsAreReported() {
        let batch = frame(session(Canvas { context, _ in
            context.draw(Image(systemName: "star").resizable(capInsets: EdgeInsets(top: 2)), at: .zero)
            context.draw(Image(systemName: "star").resizable(resizingMode: .tile), in: CGRect(x: 0, y: 0, width: 40, height: 60))
        }), 100)
        #expect(batch.reports.contains("resizable capInsets or tile"))
    }

    @Test func canvasSymbolShadingOverridesPaletteAndHierarchy() {
        let green = Color(.sRGB, red: 0, green: 1, blue: 0)
        for mode in [SymbolRenderingMode.palette, .hierarchical] {
            let batch = frame(session(Canvas { context, _ in
                var symbol = context.resolve(Image(systemName: "checkmark.circle.fill"))
                context.draw(symbol, at: .zero)
                symbol.shading = .color(green)
                context.draw(symbol, at: .zero)
            }.foregroundStyle(Color.red, Color.blue).symbolRenderingMode(mode)), 100)
            #expect(batch.symbols.count == 2)
            #expect(batch.symbols.first?.color != 0xff00ff00)
            #expect(batch.symbols.last?.color == 0xff00ff00)
            #expect(batch.symbolPaints.map(\.recipe) == [1])
            #expect(batch.symbolPaints.map(\.mark) == ["check"])
            #expect(batch.reports.isEmpty)
        }
    }

    @Test func symbolPaintModesReachStandaloneAndInlinePictures() {
        let batch = frame(session(VStack {
            Image(systemName: "wifi", variableValue: 0.45)
                .symbolVariableValueMode(.draw)
            Text("Battery \(Image(systemName: "battery.50percent", variableValue: 0.5))")
                .symbolVariableValueMode(.color)
            Image(systemName: "star").symbolColorRenderingMode(.gradient)
            Image(systemName: "star", variableValue: 0.7).symbolVariableValueMode(.draw)
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color(.sRGB, red: 1, green: 0, blue: 0), Color(.sRGB, red: 0, green: 0, blue: 1))
                .symbolRenderingMode(.palette)
        }), 100)
        #expect(batch.symbolPaints.map(\.recipe) == [3, 4, 0, 1])
        #expect(batch.symbolPaints.map(\.flags) == [2, 0, 1, 4])
        #expect(batch.symbolPaints.map(\.value) == [0.45, 0.5, 1, 1])
        #expect(batch.symbolPaints.last?.primary == 0xffff0000)
        #expect(batch.symbolPaints.last?.secondary == 0xff0000ff)
        #expect(batch.reports.contains("Image: variableValue"))
        #expect(batch.reports.contains("Image: symbolVariableValueMode draw"))
    }

    @Test func textTypographySeparatesParagraphDirectionAndAlignmentAndCarriesRunLocales() {
        let arabic = "مرحبا"
        let batch = frame(session(VStack {
            Text(verbatim: arabic).writingDirection(strategy: .contentBased)
                .multilineTextAlignment(strategy: .layoutBased)
                .typesettingLanguage(Locale.Language(identifier: "ar"))
            Text(verbatim: "עברית").writingDirection(strategy: .layoutBased)
            (Text(verbatim: "first").typesettingLanguage(Locale.Language(identifier: "th")).textScale(.secondary)
                + Text(verbatim: "second").typesettingLanguage(Locale.Language(identifier: "en"), isEnabled: false))
                .font(.system(size: 30))
            TextField("Entry", text: .constant(arabic))
                .multilineTextAlignment(strategy: .layoutBased)
                .typesettingLanguage(Locale.Language(identifier: "ar"))
                .textSelectionAffinity(.upstream)
                .textScale(.secondary)
        }.environment(\.layoutDirection, .leftToRight)), 100)
        #expect(batch.textFlags[arabic].map { $0 & 0x44 } == 0x44)
        #expect(batch.textFlags["עברית"].map { $0 & 0x40 } == 0)
        #expect(batch.typography[arabic]?.selectable == false)
        #expect(batch.typography[arabic]?.alignmentRtl == false)
        #expect(batch.typography[arabic]?.locale == "ar")
        let first = batch.typography["firstsecond"]?.runs.first
        #expect(first?.start == 0 && first?.end == 5 && first?.locale == "th")
        #expect(first.map { $0.size > 21 && $0.size < 23 } == true)
        #expect(batch.typography["firstsecond"]?.runs.count == 1)
        #expect(batch.fieldTypography.values.first?.affinity == 1)
        #expect(batch.fieldTypography.values.first?.locale == "ar")
        #expect(batch.fieldTypography.values.first?.alignmentRtl == false)
        #expect(batch.fieldTypography.values.first?.nominal == 17)
    }

    @Test func explicitLayoutDirectionMirroringUsesTheChosenEnvironmentDirection() {
        let batch = frame(session(VStack {
            Color.red.frame(width: 30, height: 20).flipsForRightToLeftLayoutDirection(true)
                .environment(\.layoutDirection, .rightToLeft)
            Color.green.frame(width: 30, height: 20).layoutDirectionBehavior(.mirrors(in: .leftToRight))
                .environment(\.layoutDirection, .leftToRight)
            Color.blue.frame(width: 30, height: 20).flipsForRightToLeftLayoutDirection(false)
                .environment(\.layoutDirection, .rightToLeft)
        }), 100)
        #expect(batch.scales.values.filter { $0.width == -1 && $0.height == 1 }.count == 2)
    }

    @Test func drawingTransformsSurviveTheBatch() {
        let host = session(Color.red.frame(width: 80, height: 40)
            .scaleEffect(x: 1.5, y: 2, anchor: .topLeading)
            .rotationEffect(.degrees(90), anchor: .topLeading)
            .transformEffect(CGAffineTransform(a: 1, b: 0, c: 0.5, d: 1, tx: 5, ty: 0))
            .rotation3DEffect(.degrees(45), axis: (0, 1, 0)))
        let batch = frame(host, 100)
        #expect(batch.reports.isEmpty)
        #expect(batch.kinds.values.filter { $0 == .transform }.count == 2)
        #expect(batch.kinds.values.filter { $0 == .projection }.count == 2)
        #expect(frame(host, 101).kinds.isEmpty)
    }

    /// The log and Dart's banner get each name once, the counter every use. A report never lands inside another operation.
    @Test func aModifierWithoutEffectIsReportedOnce() {
        let log = HostLog.write
        defer { HostLog.write = log }
        nonisolated(unsafe) var lines: [String] = []
        HostLog.write = { lines.append($0) }
        let session = session(VStack { Text("a").baselineOffset(1).blur(radius: 2); Text("b").baselineOffset(1).blur(radius: 2) })
        let batch = frame(session, 100)
        #expect(batch.kinds.values.filter { $0 == .blur }.count == 2)
        #expect(batch.reports == ["Text: baselineOffset"])
        #expect(Set(batch.texts.values) == ["a", "b"])
        #expect(lines.filter { $0.hasPrefix("unsupported Text: baselineOffset at ") }.count == 1)
        #expect(session.stats.unsupported >= 2)
        #expect(frame(session, 101).reports.isEmpty)
    }

    @Test func phoneSearchKeepsItsFieldAndStopsRequestingFrames() throws {
        struct Page: View {
            @State var query = ""
            @State var submitted = ""
            var body: some View {
                NavigationStack {
                    List {
                        Text("Query=\(query)")
                        Text("Sent=\(submitted)")
                    }
                    .navigationTitle("Tasks")
                    .searchable(text: $query, prompt: "Search titles and notes")
                    .onSubmit(of: .search) { submitted = query }
                }
            }
        }
        let host = session(Page())
        let start = frame(host, 100)
        let id = try #require(start.fields.first)
        #expect(start.spoken[id]?.label == "Search titles and notes")
        #expect(start.spoken[id]?.added == AccessibilityTraits.isSearchField.rawValue)
        #expect(!start.reports.contains("searchable"))
        #expect(!start.reports.contains("accessibility trait isSearchField"))
        #expect(!host.requestFrame() && !host.mustWake)
        host.handle(.focusGained, node: id, a: 0)
        let focus = frame(host, 101)
        let cancel = try #require(focus.spoken.first { $0.value.label == "Cancel" }?.key)
        #expect(!host.requestFrame() && !host.mustWake)
        host.edit(.init(text: "Bake", selection: 4..<4), node: id, sequence: 1)
        let typed = frame(host, 102)
        let clear = try #require(typed.spoken.first { $0.value.label == "Clear" }?.key)
        #expect(typed.texts.values.contains("Query=Bake"))
        #expect(host.field?.id == id)
        #expect(!host.requestFrame() && !host.mustWake)
        host.handle(.submit, node: id, a: 0)
        #expect(frame(host, 103).texts.values.contains("Sent=Bake"))
        #expect(!host.requestFrame() && !host.mustWake)
        host.handle(.primary, node: clear, a: 0)
        #expect(frame(host, 104).texts.values.contains("Query="))
        #expect(!host.requestFrame() && !host.mustWake)
        host.handle(.primary, node: cancel, a: 0)
        _ = frame(host, 105)
        #expect(!host.requestFrame() && !host.mustWake)
    }

    @Test func disabledGestureTargetsStillReceiveCancellation() throws {
        var editing: [Bool] = []
        let host = session(VStack {
            Slider(value: .constant(0.5), onEditingChanged: { editing.append($0) })
            List {
                ForEach(["Row"], id: \.self) { Text($0) }.onDelete { _ in }
            }
        })
        let first = frame(host, 100)
        let slider = try #require(first.gestures.first { $0.value == 64 }?.key)
        let row = try #require(first.gestures.first { $0.value & 32 != 0 }?.key)
        host.handle(.accessibilityAction, node: slider, a: -10, b: 150, c: 22)
        host.handle(.accessibilityAction, node: slider, a: -11, b: 120, c: 22)
        host.handle(.accessibilityAction, node: row, a: -1)
        host.handle(.accessibilityAction, node: row, a: -2, b: -80)
        let revealed = frame(host, 101)
        let action = try #require(revealed.texts.first { $0.value == "Delete" }?.key)
        // Isolate the host gate from the controls' own onChange cleanup.
        for id in [slider, row] {
            let node = try #require(host.backend.node(id))
            var properties = node.accessibility ?? AccessibilityProperties()
            properties.isDisabled = true
            node.accessibility = properties
        }
        host.handle(.accessibilityAction, node: slider, a: -12)
        #expect(editing == [true])
        host.handle(.accessibilityAction, node: slider, a: -13)
        host.handle(.accessibilityAction, node: row, a: -7)
        #expect(editing == [true, false])
        _ = frame(host, 102)
        #expect(host.backend.node(action) == nil)
    }

    @Test func sliderDragUsesLocalCoordinatesAndReturnsToIdle() throws {
        struct Screen: View {
            @State var level = 0.5
            let editing: (Bool) -> Void
            var body: some View {
                Slider(value: $level, step: 0.25) { Text("Volume") } onEditingChanged: { editing($0) }
                    .frame(width: 200)
                    .environment(\.layoutDirection, .rightToLeft)
            }
        }
        var editing: [Bool] = []
        let host = session(Screen { editing.append($0) })
        let first = frame(host, 100)
        let id = try #require(first.gestures.first { $0.value == 64 }?.key)
        let spoken = try #require(first.spoken.first { $0.value.label == "Volume" }?.key)
        #expect(first.reports.isEmpty)
        #expect(first.frames[id] == CGSize(width: 200, height: 44))
        #expect(first.spoken[spoken]?.actions == ["increment ", "decrement "])
        #expect(!host.requestFrame())

        host.handle(.accessibilityAction, node: id, a: -10, b: 100, c: 22)
        host.handle(.accessibilityAction, node: id, a: -11, b: 60, c: 22)
        #expect(editing == [true])
        #expect(host.requestFrame())
        #expect(frame(host, 101).spoken[spoken]?.value == 0.75.formatted(.percent))
        #expect(!host.requestFrame())
        host.handle(.accessibilityAction, node: id, a: -12, b: -10, c: 22)
        let last = frame(host, 102)
        #expect(last.spoken[spoken]?.value == 1.0.formatted(.percent))
        #expect(last.spoken[spoken]?.actions == ["decrement "])
        #expect(editing == [true, false])
        #expect(!host.requestFrame() && !host.mustWake)

        host.handle(.accessibilityAction, node: spoken, a: 0)
        #expect(frame(host, 103).spoken[spoken]?.value == 0.75.formatted(.percent))
        #expect(editing == [true, false, true, false])
        #expect(!host.requestFrame() && !host.mustWake)

        // A drag shorter than a frame still brackets the binding write once.
        host.handle(.accessibilityAction, node: id, a: -10, b: 60, c: 22)
        host.handle(.accessibilityAction, node: id, a: -11, b: 100, c: 22)
        host.handle(.accessibilityAction, node: id, a: -13, b: 0, c: 22)
        #expect(editing == [true, false, true, false, true, false])
        #expect(frame(host, 104).spoken[spoken]?.value == 0.5.formatted(.percent))
        #expect(!host.requestFrame() && !host.mustWake)
    }

    @Test func listSwipeUsesOneStableNodeAndCommitsOnlyOnce() throws {
        var deletes: [IndexSet] = []
        let host = session(List {
            ForEach(["Row"], id: \.self) { Text($0) }
                .onDelete { deletes.append($0) }
                .onMove { _, _ in }
        })
        let first = frame(host, 100)
        let id = try #require(first.gestures.first { $0.value == 34 }?.key)
        #expect(first.spoken[id]?.actions == ["named Delete"])
        host.handle(.accessibilityAction, node: id, a: -1)
        host.handle(.accessibilityAction, node: id, a: -3, b: -80)
        let open = frame(host, 101)
        #expect(open.gestures[id] == 42)
        #expect(open.texts.values.contains("Delete"))
        #expect(deletes.isEmpty)
        host.handle(.accessibilityAction, node: id, a: -9)
        #expect(frame(host, 102).gestures[id] == 34)
        host.handle(.accessibilityAction, node: id, a: -1)
        host.handle(.accessibilityAction, node: id, a: -3, b: -300)
        host.handle(.accessibilityAction, node: id, a: -3, b: -300)
        #expect(deletes == [IndexSet(integer: 0)])
    }

    @Test func menuOpensFromHoldOrSpokenAction() throws {
        for event in [-8.0, 0.0] {
            let host = session(Text("Row").contextMenu { Button("Mark") {} }.accessibilityLabel("Item"))
            let batch = frame(host, 100)
            let id = try #require(batch.kinds.first { $0.value == .gesture }?.key)
            #expect(batch.spoken[id]?.label == "Item")
            #expect(batch.spoken[id]?.actions == ["showMenu "])
            host.handle(.accessibilityAction, node: id, a: event)
            #expect(frame(host, 101).texts.values.contains("Mark"))
        }
    }

    @Test func disabledMenuIgnoresHold() throws {
        let host = session(Text("Row").contextMenu { Button("Mark") {} }.disabled(true))
        let batch = frame(host, 100)
        let id = try #require(batch.kinds.first { $0.value == .gesture }?.key)
        #expect(batch.spoken[id]?.flags == 2)
        #expect(batch.spoken[id]?.actions == [])
        host.handle(.accessibilityAction, node: id, a: -8)
        #expect(!frame(host, 101).texts.values.contains("Mark"))
    }

    @Test func localDropPassesProviderAndTargetCoordinates() throws {
        let item = NSItemProvider(object: "Example" as NSString)
        var received: CGPoint?
        let host = session(VStack {
            Text("Source").onDrag { item }
            Text("Destination").onDrop(of: [.plainText, .utf8PlainText], isTargeted: nil) { providers, point in
                guard providers.first === item else { return false }
                received = point
                return true
            }
        })
        let batch = frame(host, 100)
        let source = try #require(batch.transfers.first { $0.value == 1 }?.key)
        let target = try #require(batch.transfers.first { $0.value == 2 }?.key)
        // A host from before drag events can send just the source and target at release.
        host.handle(.localDrop, node: target, a: -1, b: 10, c: 15)
        #expect(received == nil)
        host.handle(.localDrop, node: target, a: Double(source), b: 10, c: 15)
        #expect(received == CGPoint(x: 10, y: 15))
    }

    @Test func dragTokensCannotCommitAnotherGestureOrReuseAnOldDrop() throws {
        var loads = 0, drops = 0, targeted = false
        let host = session(VStack {
            Text("Source").onDrag {
                loads += 1
                return NSItemProvider(object: "Value" as NSString)
            }
            Text("Destination").onDrop(of: [.plainText], isTargeted: Binding(get: { targeted }, set: { targeted = $0 })) { items, position in
                #expect(items.count == 1)
                #expect(position == CGPoint(x: 12, y: 4))
                drops += 1
                return true
            }
        })
        let batch = frame(host, 100)
        let source = try #require(batch.transfers.first { $0.value == 1 }?.key)
        let target = try #require(batch.transfers.first { $0.value == 2 }?.key)
        func event(_ token: String, _ phase: Double) -> Bool {
            host.transfer.event(session: host, node: phase == 0 ? source : target, phase: phase, x: 12, y: 4, text: token)
            return host.transfer.takeAnswer()
        }
        #expect(event("first", 0))
        #expect(event("first", 1))
        #expect(targeted)
        #expect(event("second", 0))
        #expect(!targeted)
        #expect(!event("first", 2))
        #expect(!event("first", 3))
        #expect(event("second", 2))
        #expect(!event("second", 2))
        #expect(!targeted && loads == 2 && drops == 1)
    }

    @Test func externalDropsReplaceTheOfferAndValidateAllItemsBeforeDelivery() throws {
        var received = 0
        let host = session(Text("Destination").onDrop(of: [.plainText], isTargeted: nil) { items, _ in
            received += items.count
            return true
        })
        let target = try #require(frame(host, 100).transfers.first { $0.value == 2 }?.key)
        func event(_ phase: Double, _ json: String) -> Bool {
            host.transfer.event(session: host, node: target, phase: phase, x: 4, y: 9, text: json)
            return host.transfer.takeAnswer()
        }
        let offer = #"{"token":"foreign","items":[{"mime":"text/plain"}]}"#
        let pair = #"{"token":"foreign","items":[{"mime":"text/plain","text":"A"},{"mime":"text/plain","text":"B"}]}"#
        #expect(event(5, offer))
        #expect(event(1, "foreign"))
        #expect(!event(6, #"{"token":"foreign","items":[{"mime":"text/plain","text":"A"},{"mime":"text/uri-list","link":"file:///not-a-grant"}]}"#))
        #expect(!event(6, pair))
        #expect(received == 0)
        #expect(event(5, offer))
        #expect(event(6, pair))
        #expect(received == 2)
    }

    @Test func sharesWaitForTheFirstFrameAndPreferTheMatchingActivity() {
        var messages: [[String]] = []
        var urls: [URL] = []
        let host = session(Text("Share here")
            .onContinueUserActivity("dev.swift_host.share") { activity in
                #expect(activity.title == "Subject")
                #expect((activity.userInfo?["items"] as? [NSItemProvider])?.count == 2)
                #expect(activity.webpageURL?.absoluteString == "https://example.org/test")
                messages.append(activity.userInfo?["text"] as? [String] ?? [])
            }
            .onOpenURL { urls.append($0) })
        defer { host.tearDown() }
        let message = #"{"token":"share","subject":"Subject","items":[{"mime":"text/plain","text":"Hello"},{"mime":"text/plain","text":"https://example.org/test"}]}"#
        func share() {
            host.transfer.event(session: host, node: 0, phase: 8, x: 0, y: 0, text: message)
            #expect(host.transfer.takeAnswer())
        }
        share()
        #expect(messages.isEmpty)
        #expect(frame(host, 101).reports.isEmpty)
        _ = frame(host, 102)
        #expect(messages == [["Hello", "https://example.org/test"]])
        share()
        _ = frame(host, 103)
        #expect(messages.count == 2)
        #expect(urls.isEmpty)
    }

    @Test func incomingWebLinksFallBackToExistingOpenURLHandlers() {
        var urls: [URL] = []
        let host = session(Text("Share here").onOpenURL { urls.append($0) })
        defer { host.tearDown() }
        _ = frame(host, 101)
        let message = #"{"token":"link","items":[{"mime":"text/plain","text":"file:///ignored"},{"mime":"text/plain","text":"https://example.org/item"}]}"#
        host.transfer.event(session: host, node: 0, phase: 8, x: 0, y: 0, text: message)
        _ = frame(host, 102)
        #expect(urls.map(\.absoluteString) == ["https://example.org/item"])
    }

    @Test func whatWaitsForAnEventThatDartDoesNotSendIsReported() {
        let batch = frame(session(VStack {
            Text("a").contextMenu { Button("b") {} }.onHover { _ in }.help("c").onKeyPress(.return) { .handled }
            Text("d").onDrag { NSItemProvider() }.dropDestination(for: String.self) { _, _ in true }
            Button("e") {}.keyboardShortcut("e")
            Button("no shortcut") {}
        }.onOpenURL { _ in }.onContinueUserActivity("other") { _ in }.refreshable {}), 100)
        #expect(Set(batch.reports) == ["onContinueUserActivity"])
        #expect(batch.hover.count == 1 && batch.help.values.first == "c")
        #expect(batch.keyInterest == true)
    }

    @Test func phoneNavigationConsumesTheTitleAndToolbarAndSendsTheWindowScheme() {
        let batch = frame(session(NavigationStack { Text("a").navigationTitle("b").toolbar { Button("c") {} } }.preferredColorScheme(.dark)), 100)
        #expect(batch.reports.isEmpty)
        #expect(batch.scheme == 2)
        #expect(batch.texts.values.contains("b") && batch.texts.values.contains("c"))
        #expect(frame(session(NavigationStack { Text("a") }), 100).reports.isEmpty)
    }

    /// Typing selects a row where there is a keyboard. An app that shows a list has not asked for it.
    @Test func aListDoesNotReportItsTypeSelect() {
        #expect(!frame(session(List { Text("a") }), 100).reports.contains("onKeyPress"))
    }

    @Test func aLinkWaitsForTheFirstFrameThenEachLinkGoesToTheLiveHandlerOnce() {
        var received: [String] = []
        let host = session(Text("Links").onOpenURL { received.append($0.absoluteString) })
        defer { host.tearDown() }
        host.openLink("demo://one?a=1#two")
        #expect(received.isEmpty)
        _ = frame(host, 100)
        host.openLink("demo://three")
        #expect(received == ["demo://one?a=1#two", "demo://three"])
        #expect(!host.requestFrame())
    }

    @Test func hardwareKeysFollowTheFocusedViewAndShortcutsOnlyFireOnDown() throws {
        var log: [String] = []
        let host = session(VStack {
            Text("Keys").focusable().onKeyPress(phases: .all) { press in
                log.append("\(press.characters) \(press.phase.rawValue)")
                return .handled
            }
            Text("Sibling").onKeyPress { _ in log.append("sibling"); return .handled }
            Button("Open") { log.append("open") }.keyboardShortcut("k")
        })
        let batch = frame(host, 100)
        let focus = try #require(batch.focusable.keys.first)
        host.handle(.focusGained, node: focus, a: 0)
        #expect(host.field == nil)
        for phase in [1.0, 2, 4] {
            host.key(node: focus, scalar: 97, modifiers: 0, phase: phase, characters: "a")
            #expect(host.takeKeyAnswer())
        }
        host.key(node: 0, scalar: 107, modifiers: 8, phase: 1, characters: "k")
        #expect(host.takeKeyAnswer())
        host.key(node: 0, scalar: 107, modifiers: 8, phase: 4, characters: "")
        #expect(!host.takeKeyAnswer())
        #expect(log == ["a 1", "a 2", "a 4", "open"])
    }

    @Test func everyFeatureHasNumbersOfItsOwn() {
        // Two features with the same bit or operation pass their own tests and break each other on the phone.
        #expect(Wire.TextFlag.all.reduce(0) { $0 + Int($1) } == Int(Wire.TextFlag.all.reduce(0, |)))
    }

    @Test func readOnlyTextSelectionIsInheritedAndRedactionKeepsItOff() throws {
        var value = AttributedString("Styled copy")
        let emphasized = try #require(value.range(of: "copy"))
        value[emphasized].inlinePresentationIntent = .stronglyEmphasized
        let host = session(VStack {
            Text("Plain copy")
            Text(value)
            Text("Localized copy").typesettingLanguage(Locale.Language(identifier: "fr"))
                .environment(\.layoutDirection, .rightToLeft)
            Text("Nested opt out").textSelection(.disabled)
            Text("Secret").redacted(reason: .placeholder)
        }.textSelection(.enabled))
        defer { host.tearDown() }
        let batch = frame(host, 100)
        #expect(batch.textFlags["Plain copy"] == Wire.TextFlag.typography)
        #expect(batch.typography["Plain copy"]?.selectable == true)
        #expect(batch.textFlags["Styled copy"] == Wire.TextFlag.typography | Wire.TextFlag.styledRuns)
        #expect(batch.typography["Styled copy"]?.selectable == true)
        #expect(batch.typography["Localized copy"]?.selectable == true)
        #expect(batch.typography["Localized copy"]?.alignmentRtl == true)
        #expect(batch.typography["Localized copy"]?.locale == "fr")
        #expect(batch.textFlags["Nested opt out"] == 0)
        #expect(batch.textFlags["••••••"] == Wire.TextFlag.redacted)
        #expect(batch.reports.isEmpty)
    }

    @Test func readOnlyUIKitTextViewUpdatesItsSelectionPolicy() {
        struct ReadOnlyView: UIViewRepresentable {
            let editor: UITextView
            func makeUIView(context: Context) -> UITextView { editor }
            func updateUIView(_ uiView: UITextView, context: Context) {}
        }
        let editor = UITextView()
        editor.text = "Read-only UIKit"
        editor.isEditable = false
        let host = session(ReadOnlyView(editor: editor)
            .frame(width: 180, height: 80)
            .textSelection(.enabled))
        defer { host.tearDown() }
        let initial = frame(host, 100)
        #expect(initial.typography["Read-only UIKit"]?.selectable == true)
        #expect(initial.fields.isEmpty)

        editor.isSelectable = false
        let update = frame(host, 101)
        #expect(update.textFlags["Read-only UIKit"] == 0)
        #expect(update.fields.isEmpty)
    }

    @Test func specialLineHeightsDoNotReportOrInherit() {
        let host = session(VStack {
            Text("Zero").lineHeight(.exact(points: 0))
            Text("Negative").lineHeight(.exact(points: -5))
            Text("Not a number").lineHeight(.exact(points: .nan)).frame(height: 100)
            Text("Infinite").lineHeight(.exact(points: .infinity)).frame(height: 100)
        }.lineHeight(.exact(points: 40)))
        defer { host.tearDown() }
        let batch = frame(host, 100)
        #expect(batch.reports.isEmpty)
        #expect(batch.textFlags["Not a number"] == 0)
        for name in ["Zero", "Negative", "Infinite"] {
            #expect(batch.textFlags[name] == Wire.TextFlag.exactLineHeight)
        }
        #expect(batch.frames.values.allSatisfy { $0.width.isFinite && $0.height.isFinite })
    }

    @Test func exactLineHeightSelectsTheHeightSlotOnlyInItsSubtree() {
        let batch = frame(session(VStack {
            Text("Fixed").lineHeight(.exact(points: 32))
            Text("Natural")
            Text("Hidden").redacted(reason: .placeholder).lineHeight(.exact(points: 32))
        }), 200)
        #expect(batch.textFlags["Fixed"] == Wire.TextFlag.exactLineHeight)
        #expect(batch.textFlags["Natural"] == 0)
        #expect(batch.textFlags["••••••"] == Wire.TextFlag.redacted | Wire.TextFlag.exactLineHeight)
    }

    @Test func keyboardTraitsPreserveFallbackDiagnostics() throws {
        var field = ResolvedTextField(text: "", placeholder: "", isEnabled: true, font: Font.body.resolve())
        field.keyboardType = 8
        field.autocapitalization = 2
        field.contentType = "emailAddress"
        #expect(field.inputKeyboard == 8)
        #expect(field.autofillHint == "email")
        #expect(field.unsupportedParts.isEmpty)
        field.keyboardType = 6
        field.contentType = "unsupported"
        #expect(field.unsupportedParts == ["keyboardType", "textContentType"])
        let host = session(TextField("Field", text: .constant("")).autocorrectionDisabled())
        let batch = frame(host, 100)
        let id = try #require(batch.fields.first)
        #expect(batch.inputTraits[id]?.disabled == true)
    }

    @Test func emphasizedSubstringHasUTF16WeightRange() throws {
        var value = AttributedString("😀abc字")
        let range = try #require(value.range(of: "abc"))
        value[range].inlinePresentationIntent = .stronglyEmphasized
        let batch = frame(session(Text(value)), 100)
        let run = try #require(batch.decorations["😀abc字"]?.first)
        #expect(run.start == 2 && run.end == 5)
        #expect(run.lines == 7 << 2)
        #expect(!batch.reports.contains("Text: styled runs"))
    }

    @Test func borderedFieldsCarryTheirStyleAlongsideAlignment() {
        let host = session(VStack {
            TextField("Name", text: .constant("")).textFieldStyle(.roundedBorder)
            SecureField("Key", text: .constant("")).textFieldStyle(.roundedBorder).multilineTextAlignment(.trailing)
            TextField("City", text: .constant("")).textFieldStyle(.squareBorder)
            SecureField("Code", text: .constant("")).textFieldStyle(.squareBorder)
            TextField("Plain", text: .constant("")).textFieldStyle(.plain)
        })
        defer { host.tearDown() }
        let batch = frame(host, 100)
        let rounded = Wire.FieldFlag.roundedBorder, square = Wire.FieldFlag.squareBorder
        #expect(batch.fields.compactMap { batch.fieldLines[$0] } == [
            rounded, rounded | Wire.FieldFlag.trailing, square, square, 0
        ])
        #expect(batch.fields.compactMap { batch.frames[$0]?.height } == [34, 34, 28, 28, 20])
        #expect(batch.reports.isEmpty)
    }

    @Test func roundedFieldsFollowLargeTextMetrics() {
        text.metrics = { _ in TextSize(width: 80, height: 63.25, firstBaseline: 50, lineHeight: 62) }
        let host = session(VStack {
            TextField("Name", text: .constant("Hello"))
            TextField("City", text: .constant(""))
            SecureField("Key", text: .constant("abc"))
        }.textFieldStyle(.roundedBorder).dynamicTypeSize(.accessibility5))
        defer { host.tearDown() }
        let batch = frame(host, 100)
        // Native frames are 73 and 71 2/3 pt at 3x. The host rounds to 2x.
        #expect(batch.fields.compactMap { batch.frames[$0]?.height } == [73, 71.5, 71.5])
    }

    @Test func fieldAlignmentSharesTheLineByteWithoutChangingInputTraits() throws {
        let host = session(VStack {
            TextField("First", text: .constant("one"))
            TextField("Second", text: .constant("two")).multilineTextAlignment(.trailing)
                .frame(minWidth: 80, maxWidth: 140, minHeight: 44)
            TextField("Third", text: .constant("three"), axis: .vertical)
                .strikethrough().multilineTextAlignment(.center)
            TextEditor(text: .constant("four")).multilineTextAlignment(.trailing)
                .writingDirection(strategy: .layoutBased)
                .environment(\.layoutDirection, .rightToLeft)
        })
        defer { host.tearDown() }
        let batch = frame(host, 100)
        func flags(_ value: String) throws -> UInt8 {
            let id = try #require(batch.fields.first { batch.texts[$0] == value })
            return try #require(batch.fieldLines[id])
        }
        #expect(try flags("one") == 0)
        #expect(try flags("two") == Wire.FieldFlag.trailing)
        let wrapped = Wire.FieldFlag.multiline | Wire.FieldFlag.wraps | Wire.FieldFlag.strike
        #expect(try flags("three") == wrapped | Wire.FieldFlag.center)
        let rtl = Wire.FieldFlag.rightToLeft | Wire.FieldFlag.multiline | Wire.FieldFlag.trailing
        #expect(try flags("four") == rtl)
        #expect(!batch.reports.contains("TextField: multilineTextAlignment"))
    }

    @Test func verticalFieldsCarryStrikeAndActionWithoutChangingEditors() throws {
        let host = session(VStack {
            TextField("Caption", text: .constant("Some words"), axis: .vertical).strikethrough().submitLabel(.done)
            TextEditor(text: .constant("Notes"))
        })
        let batch = frame(host, 100)
        let field = try #require(batch.fields.first { batch.texts[$0] == "Some words" })
        let editor = try #require(batch.fields.first { batch.texts[$0] == "Notes" })
        #expect(batch.fieldLines[field] == 7)
        #expect(batch.fieldOptions[field]?.label == 1)
        #expect(batch.fieldLines[editor] == 1)
        #expect(!batch.reports.contains("submitLabel: multiline"))
    }

    @Test func keyboardAppearanceAndSubmitLabelComeFromTheFieldEnvironment() throws {
        let host = session(TextField("Field", text: .constant("")).submitLabel(.search).preferredColorScheme(.dark))
        let batch = frame(host, 100)
        let id = try #require(batch.fields.first)
        #expect(batch.fieldOptions[id]?.label == 6)
        #expect(batch.fieldOptions[id]?.dark == true)
    }

    /// The colours of iOS 27.3: grey without a colour of its own, half in a plain button, else as it is.
    @Test func aDisabledLabelLooksAsOnIOSAndItsSymbolLikeItsText() {
        let grey = frame(session(Text("a").foregroundStyle(Color(.sRGB, red: 60 / 255, green: 60 / 255, blue: 67 / 255, opacity: 0.3))), 100).textColors["a"]!
        func expect(_ color: UInt32, _ name: Comment, _ view: some View) {
            let batch = frame(session(view.disabled(true)), 100)
            #expect(batch.textColors["a"] == color && batch.symbols.map(\.color) == [color], name)
        }
        let label = Label("a", systemImage: "star")
        expect(grey, "automatic", Button {} label: { label })
        expect(grey, "tinted", Button {} label: { label }.tint(red))
        expect(grey, "destructive", Button(role: .destructive) {} label: { label })
        expect(0xFFFF_0000, "its own colour", Button {} label: { label }.foregroundStyle(red))
        expect(0xFFFF_0000, "no button", label.foregroundStyle(red))
        expect(0x80FF_0000, "plain", Button {} label: { label }.buttonStyle(.plain).foregroundStyle(red))
    }

    @Test func dartHearsWhatAScreenReaderSays() throws {
        var log: [String] = []
        let session = session(VStack {
            Text("5").accessibilityLabel("Count").accessibilityValue("five").accessibilityHint("Items").accessibilityIdentifier("n")
                .accessibilityAddTraits(.isSelected).accessibilityRemoveTraits(.isImage).accessibilityHeading(.h2).accessibilitySortPriority(2)
                .accessibilityAction(named: "Bump") { log.append("bump") }.accessibilityAdjustableAction { log.append("\($0)") }
            HStack { Text("a"); Text("b") }.accessibilityElement(children: .combine)
            Text("secret").accessibilityHidden(true)
        })
        let batch = frame(session, 100)
        let (node, count) = try #require(batch.spoken.first { $0.value.label == "Count" })
        #expect(count == .init(
            label: "Count", value: "five", hint: "Items", identifier: "n", added: 0b110, removed: 0b10_0000, level: 2, priority: 2,
            actions: ["increment ", "decrement ", "named Bump"]), "the engine begins with the outer modifier")
        #expect(batch.spoken.values.contains { $0.children == 3 } && batch.spoken.values.contains { $0.flags == 1 })
        #expect(batch.reports.isEmpty)
        for index in [0.0, 2, 3, -1] { session.handle(.accessibilityAction, node: node, a: index) }
        #expect(log == ["increment", "bump"])
    }

    @Test func symbolsSpeakInTheViewsLanguage() {
        let batch = frame(session(VStack {
            HStack {
                Image(systemName: "rectangle.stack")
                Image(systemName: "chevron.down")
                Image(systemName: "checkmark.circle.fill")
                Image(systemName: "star")
            }.environment(\.locale, Locale(identifier: "en_US"))
            Image(systemName: "chevron.down").environment(\.locale, Locale(identifier: "fr_CA"))
            Image(systemName: "star.fill").environment(\.locale, Locale(identifier: "zh_Hans"))
        }), 100)
        #expect(batch.pictureNames.sorted() == [
            "Stack Of Rectangles", "Go Down", "Selected", "Favorite", "Descendre", "收藏"
        ].sorted())
        #expect(batch.reports.isEmpty)
    }

    @Test func commonSymbolVariantsPreserveMeaning() {
        let english = Locale(identifier: "en")
        #expect(SymbolLabels.name("rectangle.stack.fill", locale: english) == "Album")
        #expect(SymbolLabels.name("chevron.down.circle.fill", locale: english) == "Go Down")
        #expect(SymbolLabels.name("chevron.forward", locale: english) == "Forward")
        #expect(SymbolLabels.name("chevron.backward", locale: english) == "Back")
        #expect(SymbolLabels.name("square.and.arrow.up", locale: Locale(identifier: "es")) == "Compartir")
        #expect(SymbolLabels.name("square.and.pencil", locale: Locale(identifier: "de")) == "Verfassen")
        #expect(SymbolLabels.name("gear", locale: Locale(identifier: "ja")) == "設定")
        #expect(SymbolLabels.name("gear", locale: Locale(identifier: "zh_Hant")) == "設定")
        #expect(SymbolLabels.name("plus.circle.fill", locale: Locale(identifier: "it")) == "Add")
        #expect(SymbolLabels.name("cloud.rain.fill", locale: english) == "cloud rain")
    }

    @Test func aPictureHasAName() {
        let batch = frame(session(VStack {
            Image(systemName: "star.fill")
            Image("flag")
            Image(decorative: "flag")
            Image("flag", label: Text("Our flag"))
            Label("Delete", systemImage: "trash")
        }.environment(\.locale, Locale(identifier: "en")), images: ["flag": CatalogImage(size: CGSize(width: 6, height: 4))]), 100)
        #expect(batch.pictureNames.sorted() == ["", "Favorite", "Our flag", "Trash", "flag"])
        #expect(batch.spoken.values.map(\.flags) == [1], "the title says what the icon shows")
    }

    @Test func aScreenReaderCanCloseAPopover() throws {
        var isShown = true
        let session = session(Text("page").popover(isPresented: Binding(get: { isShown }, set: { isShown = $0 })) { Text("content") })
        var batch = frame(session, 100)
        for time in [100.5, 101] where batch.spoken.values.allSatisfy({ $0.label != "Dismiss" }) { batch = frame(session, time) }
        let (area, _) = try #require(batch.spoken.first { $0.value.label == "Dismiss" })
        #expect(batch.buttons.contains(area) && batch.spoken.values.contains { $0.actions == ["escape "] })
        session.handle(.primary, node: area, a: 0)
        #expect(!isShown)
    }

    @Test func theEnginesOwnSymbolsSayWhatTheyDo() throws {
        var count = 0
        let session = session(Stepper("Count", onIncrement: { count += 1 }, onDecrement: { count -= 1 }))
        let batch = frame(session, 100)
        let group = try #require(batch.spoken.values.first { $0.label == "Count" })
        #expect(group.children == 2 && group.actions == ["increment ", "decrement "])
        let increment = try #require(batch.spoken.first { $0.value.label == "Count, Increment" }?.key)
        let decrement = try #require(batch.spoken.first { $0.value.label == "Count, Decrement" }?.key)
        session.handle(.primary, node: increment, a: 0)
        #expect(count == 1)
        session.handle(.primary, node: decrement, a: 0)
        #expect(count == 0)
    }

    @Test func whatAScreenReaderCannotDoIsReported() {
        let batch = frame(session(VStack {
            Text("a").accessibilityInputLabels(["b"]).accessibilityCustomContent("c", Text("d")).accessibilityAddTraits(.playsSound)
            Text("e").accessibilityAction(.magicTap) {}.accessibilityZoomAction { _ in }.accessibilityActivationPoint(.center)
        }), 100)
        #expect(batch.reports.sorted() == [
            "accessibility trait playsSound", "accessibilityAction magicTap", "accessibilityActivationPoint",
            "accessibilityZoomAction",
        ])
        #expect(batch.inputLabels.values.first == ["b"])
        #expect(batch.customContent.values.first?.first?.value == "d")
    }

    @Test func dartHearsWhatTakesNoTouch() {
        let batch = frame(session(ZStack { Button("a") {}; Color.red.allowsHitTesting(false) }), 100)
        #expect(batch.kinds.values.contains(.untouchable) && batch.reports.isEmpty)
    }

    @Test func contentShapeCarriesTheHitPathAndKeepsTheTapAction() throws {
        let host = session(Color.clear.frame(width: 60, height: 60)
            .contentShape(.interaction, Circle(), eoFill: true)
            .onTapGesture {}.accessibilityLabel("Open"))
        let batch = frame(host, 100)
        let id = try #require(batch.kinds.first { $0.value == .contentShape }?.key)
        #expect(batch.hitShapes[id] == true)
        #expect(batch.paths.count == 1 && batch.paths[0].count > 4)
        #expect(batch.buttons.count == 1 && batch.spoken.values.contains { $0.label == "Open" })
        #expect(batch.reports.isEmpty)
    }

    @Test func textDecorationsUseUTF16AndFollowTheEnvironment() {
        let ink = Color(light: .black, dark: .white)
        let mixed = Text("😀") + Text("AB").underline(pattern: .dot, color: ink) + Text("C").strikethrough()
        let batch = frame(session(VStack {
            mixed.environment(\.layoutDirection, .rightToLeft).environment(\.colorScheme, .dark)
                .dynamicTypeSize(.accessibility2)
            Text("both").underline().strikethrough().foregroundStyle(Color.black)
            Text("off").underline(false).strikethrough(false)
        }), 100)
        // The Latin text writes left-to-right, aligned within an RTL layout.
        #expect(batch.textFlags["😀ABC"] == Wire.TextFlag.styledRuns | Wire.TextFlag.typography)
        #expect(batch.typography["😀ABC"]?.alignmentRtl == true)
        #expect(batch.decorations["😀ABC"] == [
            .init(start: 2, end: 4, lines: 1, pattern: 1, color: 0xFFFF_FFFF),
            .init(start: 4, end: 5, lines: 2, pattern: 0, color: batch.textColors["😀ABC"]!)
        ])
        #expect(batch.decorations["both"] == [.init(start: 0, end: 4, lines: 3, pattern: 0, color: 0xFF00_0000)])
        #expect(batch.decorations["off"] == nil)
        #expect(batch.reports.isEmpty)
    }

    /// Rows of 20 points without a space between them.
    private struct Rows: View {
        var id: Int?
        var body: some View {
            ScrollViewReader { proxy in
                Button("jump") { proxy.scrollTo(500, anchor: .top) }.frame(height: 20)
                Button("lost") { proxy.scrollTo("nowhere") }.frame(height: 20)
                ScrollView { LazyVStack(spacing: 0) { ForEach(0..<1000) { Text("row \($0)").frame(height: 20) } } }
            }
        }
    }

    @Test func aScrollViewShowsTheRowsOfTheOffsetThatDartSends() throws {
        let session = session(Rows()), first = frame(session, 100), (node, scroll) = try #require(first.scrolls.first)
        // vertical, both indicators, enabled, clips
        #expect(scroll.flags == 0b0111110 && scroll.extent.height == 20_000 && scroll.request == 0 && scroll.anchor == nil)
        #expect(first.texts.values.contains("row 0") && !first.texts.values.contains("row 100"))
        #expect(first.reports.isEmpty)
        session.handle(.scrolled, node: node, a: 0, b: 2000)
        #expect(session.requestFrame())
        let second = frame(session, 101)
        #expect(second.texts.values.contains("row 100") && !second.texts.values.contains("row 90"))
        #expect(second.operations.contains(.destroy), "the rows that have gone are given back")
    }

    @Test func aFlingDoesNotUndoAScrollRequest() throws {
        let session = session(Rows()), first = frame(session, 100), node = try #require(first.scrolls.keys.first)
        session.handle(.primary, node: first.buttons[0], a: 0)
        // Dart does not know of the request yet.
        session.handle(.scrolled, node: node, a: 0, b: 40)
        let second = frame(session, 101), scroll = try #require(second.scrolls[node])
        #expect(scroll.request == 1 && scroll.offset == CGPoint(x: 0, y: 10_000))
        #expect(second.texts.values.contains("row 500") && !second.texts.values.contains("row 3"))
        // Now it does, and the finger moves on from there.
        session.handle(.scrolled, node: node, a: 0, b: 10_400, c: 1)
        #expect(frame(session, 102).texts.values.contains("row 545"))
    }

    @Test func aScrollRequestForNothingIsReported() {
        let session = session(Rows()), first = frame(session, 100)
        session.handle(.primary, node: first.buttons[1], a: 0)
        #expect(frame(session, 101).reports == ["scrollTo: no scroll view here knows the id"])
    }

    @Test func whatAScrollViewAsksForIsSent() throws {
        let batch = frame(session(ScrollView(.horizontal, showsIndicators: false) { Color.red.frame(width: 900, height: 50) }
            .contentMargins(.horizontal, 10).scrollBounceBehavior(.basedOnSize, axes: .horizontal).scrollDisabled(true).defaultScrollAnchor(.trailing)), 100)
        let scroll = try #require(batch.scrolls.values.first)
        #expect(scroll == .init(flags: 0b0100001, bounce: 1, extent: CGSize(width: 920, height: scroll.extent.height), anchor: CGPoint(x: 1, y: 0.5)))
        #expect(batch.reports.isEmpty)
        let other = frame(session(ScrollView([.horizontal, .vertical]) { Text("a") }.scrollTargetBehavior(.paging)), 100)
        #expect(other.reports.sorted() == ["ScrollView: a drag in both directions at once"])
    }

    @Test func refreshAndSnapAreOptInAndUseTheScrollNode() throws {
        let session = session(ScrollView {
            VStack(spacing: 0) {
                ForEach(0..<20) { _ in Color.red.frame(height: 100) }
            }.scrollTargetLayout()
        }.refreshable {}.scrollTargetBehavior(.viewAligned))
        let first = frame(session, 100)
        let id = try #require(first.scrolls.keys.first)
        #expect(first.scrolls[id]?.bounce == 20)
        #expect(first.reports.isEmpty)
        session.handle(.accessibilityAction, node: id, a: -61, b: 249, c: 200)
        let snapped = try #require(frame(session, 101).scrolls[id])
        #expect(snapped.request == 1 && snapped.offset.y == 200 && snapped.bounce == 52)
        session.handle(.accessibilityAction, node: id, a: -60)
        #expect(frame(session, 102).scrolls[id]?.bounce == 60)
    }

    private struct Phase: View {
        @State private var seen = ""
        var body: some View { ScrollView { Text("seen\(seen)") }.onScrollPhaseChange { _, new in seen += " \(new)" } }
    }

    @Test func theAppSeesThePhasesOfAScroll() throws {
        let session = session(Phase()), node = try #require(frame(session, 100).scrolls.keys.first)
        for phase in [1.0, 2, 3, 0] { session.handle(.scrollPhase, node: node, a: phase) }
        #expect(Array(frame(session, 101).texts.values) == ["seen tracking interacting decelerating idle"])
    }

    /// The page to compare with iOS (tests/gate0) uses only what is there.
    @Test func theComparisonPageHasNothingMissing() {
        let session = session(Look(), images: ["flag": CatalogImage(size: CGSize(width: 60, height: 40))])
        #expect(frame(session, 100).reports == [])
    }

    @Test func shapesAreSentWithTheirPaints() throws {
        let green = Color(.sRGB, red: 0, green: 1, blue: 0)
        let batch = frame(session(VStack(spacing: 0) {
            Rectangle().fill(green).frame(width: 40, height: 20)
            Rectangle().stroke(green, style: StrokeStyle(lineWidth: 3, dash: [4, 2])).frame(width: 40, height: 20)
            LinearGradient(gradient: Gradient(colors: [.red, .blue, green]).colorSpace(.device), startPoint: .top, endPoint: .bottom).frame(width: 40, height: 20)
        }), 100)
        let size = CGSize(width: 40, height: 20)
        #expect(batch.shapes.contains(.init(elements: 5, size: size, fill: 0xFF00FF00, stroke: nil, gradientStops: 0, lineWidth: batch.shapes[0].lineWidth, dashes: [])))
        #expect(batch.shapes.contains(.init(elements: 5, size: size, fill: nil, stroke: 0xFF00FF00, gradientStops: 0, lineWidth: 3, dashes: [4, 2])))
        #expect(batch.shapes.contains { $0.gradientStops == 3 && $0.fill == nil })
        #expect(batch.reports.isEmpty)
    }

    @Test func shadersReachTheWireForTextAndGeometryEffects() {
        let paint = ShaderLibrary.flutter(assets: ["fill": "shaders/fill.frag"]).fill(.boundingRect, .color(.red))
        let batch = frame(session(VStack {
            Text(verbatim: "Shade").foregroundStyle(paint)
            Color.red.visualEffect { content, geometry in
                content.colorEffect(ShaderLibrary.tint(.float(geometry.size.width)))
                    .layerEffect(ShaderLibrary.shift(.float2(3, 5)), maxSampleOffset: CGSize(width: 3, height: 5))
            }
            Color.blue.colorEffect(ShaderLibrary.unused(), isEnabled: false)
        }), 100)
        #expect(batch.kinds.values.contains(.textWithPaint))
        #expect(Set(batch.shaderAssets) == ["shaders/fill.frag", "shaders/tint.frag", "shaders/shift.frag"])
        #expect(Array(batch.shaderKinds.prefix(2)) == [0, 2])
        #expect(batch.reports.isEmpty)
    }

    @Test func backgroundExtensionSelectsOnlyAvailableEdgesAndCanBeDisabled() {
        var metrics = sf_view_metrics()
        metrics.container = sf_insets(top: 27, left: 0, bottom: 16, right: 0)
        metrics.font_scale = 1
        let active = session(Color.red.backgroundExtensionEffect())
        active.setMetrics(metrics)
        let activeFrame = frame(active, 100)
        #expect(activeFrame.backgroundExtensions.values.contains([27, 0, 16, 0]))

        let inactive = session(Color.red.backgroundExtensionEffect(isEnabled: false))
        inactive.setMetrics(metrics)
        #expect(frame(inactive, 100).backgroundExtensions.isEmpty)
    }

    @Test func scrollEdgeStyleAndHiddenResolveIndependentlyByEdge() throws {
        let scroll = session(ScrollView { Color.red.frame(height: 900) }
            .scrollEdgeEffectStyle(.hard, for: .vertical).scrollEdgeEffectHidden(true, for: .bottom))
        var metrics = sf_view_metrics()
        metrics.container = sf_insets(top: 27, left: 0, bottom: 16, right: 0)
        metrics.font_scale = 1
        scroll.setMetrics(metrics)
        let batch = frame(scroll, 100)
        let bands = try #require(batch.scrollEdgeBands.values.first)
        #expect(bands.map(\.width) == [27, 0, 0, 0])
        #expect(bands[0].style == ScrollEdgeEffectStyle.hard.rawValue)
        #expect(batch.reports.isEmpty)
    }

    @Test func glassContainerResolvesUnionTokensVariantsAndTransitions() {
        struct Surfaces: View {
            @Namespace private var ids
            var body: some View {
                GlassEffectContainer(spacing: 9) {
                    HStack {
                        Color.red.glassEffect(.clear).glassEffectID(1, in: ids).glassEffectUnion(id: 3, namespace: ids)
                        Color.blue.glassEffect(.clear).glassEffectID(2, in: ids).glassEffectUnion(id: 3, namespace: ids).glassEffectTransition(.materialize)
                        Color.black.glassEffect(.identity)
                    }
                }
            }
        }
        let batch = frame(session(Surfaces()), 100)
        #expect(batch.glassSurfaces.count == 2)
        #expect(batch.glassSurfaces.allSatisfy { $0.variant == 1 && $0.container != 0 && $0.spacing == 9 && $0.union != 0 })
        #expect(Set(batch.glassSurfaces.map(\.union)).count == 1)
        #expect(Set(batch.glassSurfaces.map(\.shape)).count == 1)
        #expect(Set(batch.glassSurfaces.map { $0.flags & 3 }) == [1, 2])
        #expect(batch.reports.isEmpty)
    }

    @Test func measuredTextRendererUsesItsProxyAndReusesAParagraphAcrossSlices() throws {
        struct Highlight: TextAttribute { let value: Int }
        struct Renderer: TextRenderer {
            var displayPadding: EdgeInsets { EdgeInsets(top: 3, leading: 5, bottom: 7, trailing: 9) }
            func sizeThatFits(proposal: ProposedViewSize, text: TextProxy) -> CGSize {
                let original = text.sizeThatFits(proposal)
                return CGSize(width: original.width + 8, height: original.height)
            }
            func draw(layout: Text.Layout, in context: inout GraphicsContext) {
                #expect(layout.count == 1)
                guard let line = layout.first else { return }
                #expect(line.typographicBounds.width == 24)
                #expect(line.origin.y == 13)
                #expect(line.count == 2)
                for run in line {
                    if run[Highlight.self] != nil {
                        #expect(run[Highlight.self]?.value == 1)
                        #expect(run.characterIndices[0].distance(to: run.characterIndices[1]) == 1)
                        for slice in run { context.draw(slice) }
                    } else {
                        context.draw(run)
                    }
                }
            }
        }
        text.measuredLayout = TextLayoutMeasurement(lines: [.init(origin: CGPoint(x: 0, y: 13), width: 24, ascent: 11, descent: 4, leading: 2)],
            clusters: (0..<3).map { index in
                .init(line: 0, range: index..<(index + 1), bounds: CGRect(x: CGFloat(index * 8), y: 2, width: 8, height: 15), direction: .leftToRight)
            }, isTruncated: false)
        let value = Text(verbatim: "AB").customAttribute(Highlight(value: 1)).customAttribute(Highlight(value: 9)) + Text(verbatim: "C")
        let batch = frame(session(value.textRenderer(Renderer())), 100)
        let id = try #require(batch.kinds.first { $0.value == .textDrawing }?.key)
        #expect(batch.frames[id]?.width == 108)
        #expect(batch.texts[id] == "ABC")
        #expect(batch.textDrawingInsets == [3, 5, 7, 9])
        #expect(batch.measuredParagraphs.map(\.id) == [0, 0, 0])
        #expect(batch.measuredParagraphs.map(\.isNew) == [true, false, false])
        #expect(batch.measuredParagraphs.map(\.clips) == [1, 1, 1])
        #expect(batch.reports.isEmpty)
    }

    /// The middles that iOS 27.3 shows. Flutter mixes in sRGB, so Swift sends stops in between.
    @Test func gradientsMixTheirColoursAsOnIOS() throws {
        func color(_ red: Double, _ green: Double, _ blue: Double, _ opacity: Double = 1) -> Color { Color(.sRGB, red: red, green: green, blue: blue, opacity: opacity) }
        func stops(_ gradient: Gradient) -> [(location: Float, color: UInt32)] {
            let batch = frame(session(LinearGradient(gradient: gradient, startPoint: .leading, endPoint: .trailing)), 100)
            #expect(batch.reports.isEmpty)
            return batch.gradients[0]
        }
        /// Alpha, red, green, blue at a place, mixed as Flutter does it.
        func mixed(_ stops: [(location: Float, color: UInt32)], _ place: Float) -> [Double] {
            let next = stops.firstIndex { $0.location > place }!, (low, high) = (stops[next - 1], stops[next])
            let part = Double((place - low.location) / (high.location - low.location))
            return [24, 16, 8, 0].map { shift in
                let (a, b) = (Double(low.color >> shift & 255), Double(high.color >> shift & 255))
                return a + (b - a) * part
            }
        }
        func expect(_ gradient: Gradient, _ expected: [Double], at place: Float = 0.5, _ name: Comment) {
            let sent = stops(gradient), found = mixed(sent, place)
            #expect(zip(found, expected).allSatisfy { abs($0 - $1) <= 2 }, "\(name): \(found)")
            #expect(sent.count <= 65 && zip(sent, sent.dropFirst()).allSatisfy { $0.location <= $1.location }, name)
        }
        let redToBlue = Gradient(colors: [color(1, 0, 0), color(0, 0, 1)])
        expect(redToBlue, [255, 139, 83, 162], "red to blue")
        expect(redToBlue.colorSpace(.perceptual), [255, 139, 83, 162], "perceptual")
        expect(redToBlue.colorSpace(.device), [255, 127, 0, 129], "device")
        #expect(stops(redToBlue.colorSpace(.device)).count == 2)
        expect(Gradient(colors: [color(0, 0, 0), color(1, 1, 1)]), [255, 100, 99, 100], "black to white")
        expect(Gradient(colors: [color(1, 0.8, 0), color(0.9, 0.1, 0.3)]), [255, 248, 130, 66], "yellow to red")
        // Half red over white is 255, 128, 128.
        expect(Gradient(colors: [color(1, 0, 0), color(0, 0, 1, 0)]), [128, 255, 0, 0], "red to clear blue")
        let through = Gradient(colors: [color(1, 0, 0), .clear, color(0, 0, 1)])
        expect(through, [128, 255, 0, 0], at: 0.25, "red to clear")
        expect(through, [128, 0, 0, 255], at: 0.75, "clear to blue")
        #expect(stops(Gradient(colors: [color(1, 0, 0), color(1, 0, 0)])).count == 2)
        #expect(stops(Gradient(colors: [])).isEmpty)
    }

    @Test func capsuleUsesOneOutlineForFillStrokeAndClip() throws {
        for size in [CGSize(width: 64, height: 20), CGSize(width: 17.5, height: 64), CGSize(width: 40, height: 40)] {
            func outline(_ view: some View) throws -> [UInt8] {
                let batch = frame(session(view.frame(width: size.width, height: size.height)), 100)
                return try #require(batch.paths.first)
            }
            let fill = try outline(Capsule().fill(red))
            let line = try outline(Capsule().stroke(red, lineWidth: 1.5))
            let clip = try outline(Color.red.clipShape(Capsule()))
            #expect(fill == line)
            #expect(fill == clip)
        }
    }

    /// Three curves for a corner of Apple's, one for an arc.
    @Test func cornersAreContinuousAsOnIOS() {
        func elements(_ shape: some View) -> Int? { frame(session(shape.frame(width: 100, height: 60)), 100).shapes.first?.elements }
        #expect(elements(RoundedRectangle(cornerRadius: 10)) == 18)
        #expect(elements(RoundedRectangle(cornerRadius: 10).strokeBorder(red, lineWidth: 2)) == 18)
        #expect(elements(UnevenRoundedRectangle(topLeadingRadius: 10)) == 18)
        #expect(elements(Capsule()) == 18)
        #expect(elements(Path(roundedRect: CGRect(x: 0, y: 0, width: 100, height: 60), cornerRadius: 10)) == 18)
        #expect(elements(RoundedRectangle(cornerRadius: 10, style: .circular)) == 10)
        #expect(elements(RoundedRectangle(cornerRadius: 10, style: .circular).strokeBorder(red, lineWidth: 2)) == 10)
        #expect(elements(Capsule(style: .circular)) == 10)
        #expect(elements(Circle()) == 10)
    }

    /// Alpha, red, green, blue, as iOS 27.3 mixes them.
    @Test func textAndSymbolsHaveTheColoursOfIOS() {
        func colors(_ view: some View) -> [UInt32] { let batch = frame(session(view), 100); return ["1", "2", "3", "4"].map { batch.textColors[$0]! } + batch.symbols.map(\.color) }
        let levels = VStack {
            Text("1").foregroundStyle(.primary)
            Text("2").foregroundStyle(.secondary)
            Text("3").foregroundStyle(.tertiary)
            Text("4").foregroundStyle(.quaternary)
            Image(systemName: "star").foregroundStyle(.secondary)
        }
        let light: [UInt32] = [0xFF00_0000, 0x993C_3C43, 0x4D3C_3C43, 0x2E3C_3C43, 0x993C_3C43]
        #expect(colors(levels) == light)
        #expect(colors(levels.environment(\.colorScheme, .dark)) == [0xFFFF_FFFF, 0x99EB_EBF5, 0x4DEB_EBF5, 0x29EB_EBF5, 0x99EB_EBF5])
        #expect(colors(levels.foregroundStyle(red)) == [0xFFFF_0000, 0x80FF_0000, 0x40FF_0000, 0x2EFF_0000, 0x80FF_0000])
        // Without a style of its own, and as colours.
        #expect(colors(VStack { Text("1"); Text("2").foregroundStyle(Color.secondary); Text("3").foregroundStyle(Color.primary); Text("4"); Image(systemName: "star") })
            == [light[0], light[1], light[0], light[0], light[0]])
    }

    /// A level belongs to the last style around it that is not a level. Measured on iOS 27.3, for shapes and symbols alike.
    @Test func aLevelIsOneOfTheStyleAroundIt() {
        let green = Color(.sRGB, red: 0, green: 1, blue: 0), (full, half, quarter): (UInt32, UInt32, UInt32) = (0xFFFF_0000, 0x80FF_0000, 0x40FF_0000)
        func expect(_ color: UInt32, _ name: Comment, _ view: (AnyView) -> some View) {
            let shape = frame(session(view(AnyView(Rectangle()))), 100).shapes.first?.fill
            let symbol = frame(session(view(AnyView(Image(systemName: "star")))), 100).symbols.first?.color
            #expect(shape == color && symbol == color, "\(name): \(String(shape ?? 0, radix: 16)), \(String(symbol ?? 0, radix: 16))")
        }
        expect(half, "secondary in red") { $0.foregroundStyle(.secondary).foregroundStyle(red) }
        expect(half, "secondary in foregroundColor") { $0.foregroundStyle(.secondary).foregroundColor(red) }
        expect(full, "primary in red") { $0.foregroundStyle(.primary).foregroundStyle(red) }
        expect(half, "secondary in secondary in red") { $0.foregroundStyle(.secondary).foregroundStyle(.secondary).foregroundStyle(red) }
        expect(full, "primary in secondary in red") { $0.foregroundStyle(.primary).foregroundStyle(.secondary).foregroundStyle(red) }
        expect(quarter, "tertiary in secondary in red") { $0.foregroundStyle(.tertiary).foregroundStyle(.secondary).foregroundStyle(red) }
        expect(0x993C_3C43, "secondary in secondary") { $0.foregroundStyle(.secondary).foregroundStyle(.secondary) }
        expect(0xFF00_0000, "primary in secondary") { $0.foregroundStyle(.primary).foregroundStyle(.secondary) }
        expect(0x993C_3C43, "Color.secondary in red") { $0.foregroundStyle(Color.secondary).foregroundStyle(red) }
        expect(quarter, "red.tertiary") { $0.foregroundStyle(red.tertiary) }
        expect(0xFF00_FF00, "secondary of two styles") { $0.foregroundStyle(.secondary).foregroundStyle(red, green) }
        expect(0xFF00_FF00, "tertiary of two styles") { $0.foregroundStyle(.tertiary).foregroundStyle(red, green) }
        expect(full, "two styles") { $0.foregroundStyle(red, green) }
        expect(0xFF00_FF00, "third of two styles, around a level") { $0.foregroundStyle(.tertiary).foregroundStyle(.secondary).foregroundStyle(red, green) }
        expect(0xFF00_FF00, "one style in two") { $0.foregroundStyle(green).foregroundStyle(red, red) }
        expect(0x8000_FF00, "secondary in one style in two") { $0.foregroundStyle(.secondary).foregroundStyle(green).foregroundStyle(red, red) }
        expect(quarter, "tertiary of three styles") { $0.foregroundStyle(.tertiary).foregroundStyle(green, green, red.opacity(0.25)) }
        expect(0x8000_FF00, "secondary in a tinted button") { label in Button {} label: { label.foregroundStyle(.secondary) }.tint(green) }
        // Not measured: these asked for themselves without end.
        expect(quarter, "half of secondary in red") { $0.foregroundStyle(.secondary.opacity(0.5)).foregroundStyle(red) }
        expect(half, "secondary of two levels in red") { $0.foregroundStyle(.secondary).foregroundStyle(.primary, .secondary).foregroundStyle(red) }
        expect(full, "two levels in red") { $0.foregroundStyle(.primary, .secondary).foregroundStyle(red) }
        expect(quarter, "placeholder in red") { $0.foregroundStyle(.placeholder).foregroundStyle(red) }
    }

    @Test func opacityAndClipAreContainers() {
        let batch = frame(session(Color.red.opacity(0.25).overlay { Text("a").opacity(0.5) }.clipShape(Circle())), 100)
        #expect(batch.opacities.contains(0.5) && batch.kinds.values.contains(.clip))
        #expect(batch.reports.isEmpty)
    }

    private let red = Color(.sRGB, red: 1, green: 0, blue: 0)

    @Test func aSymbolIsAGlyphOfTheFont() throws {
        let batch = frame(session(VStack {
            Image(systemName: "star.fill").font(.system(size: 20, weight: .bold)).foregroundStyle(red)
            Image(systemName: "trash").resizable().frame(width: 40, height: 10).font(.system(size: 10)).foregroundStyle(red)
        }), 100)
        #expect(batch.symbols.contains(.init(glyph: "star", isFilled: true, weight: 700, size: 24, color: 0xFFFF_0000)))
        #expect(batch.symbols.contains(.init(glyph: "delete", size: 12, isResizable: true, color: 0xFFFF_0000)))
        #expect(batch.frames.values.contains { abs($0.width - 80.0 / 3) < 0.001 && abs($0.height - 76.0 / 3) < 0.001 })
        #expect(batch.frames.values.contains(CGSize(width: 40, height: 10)))
        #expect(batch.reports.isEmpty)
    }

    // iOS 27.3: a resizable symbol is as large as its ink, without the margins, and the ink fills the frame.
    @Test(arguments: [("envelope", 70.75, 50.5, 143.0), ("plus", 48.5, 48.5, 200), ("chevron.right", 28.75, 51, 355), ("house", 70, 61.75, 176.5)])
    func aResizableSymbolHasNoMargins(name: String, width: CGFloat, height: CGFloat, heightFor200: CGFloat) throws {
        func symbol(_ view: some View) throws -> (frame: CGSize, geometry: [Float]) {
            let batch = frame(session(view.font(.system(size: 60))), 400)
            let id = try #require(batch.kinds.first { $0.value == .symbol }?.key)
            return (try #require(batch.frames[id]), try #require(batch.symbolGeometry.first))
        }
        let own = try symbol(Image(systemName: name).resizable().fixedSize())
        #expect(abs(own.frame.width - width) < 0.7 && abs(own.frame.height - height) < 0.7)
        // Box and ink are the same, so the picture fills whatever frame the node gets.
        #expect(own.geometry[3] == 0 && own.geometry[4] == 0 && own.geometry[5] == own.geometry[0] && own.geometry[6] == own.geometry[1])
        let wide = try symbol(Image(systemName: name).resizable().scaledToFit().frame(width: 200))
        #expect(abs(wide.frame.width - 200) < 0.01 && abs(wide.frame.height / heightFor200 - 1) < 0.02)
    }

    // iOS 27.3, 3x. The wire carries points for both the box and its visible ink.
    @Test func symbolMeasurementsIncludeScaleWeightAndInk() throws {
        func check(_ view: some View, _ pixels: [Int], exact: Bool = false) throws {
            let batch = frame(session(view), 100)
            let geometry = try #require(batch.symbolGeometry.first)
            let actual = geometry.map { Int(($0 * 3).rounded()) }
            for i in 0..<3 { #expect(abs(actual[i] - pixels[i]) <= (exact ? 0 : 1)) }
            // Each edge can differ by one pixel. Opposite errors can add in the span.
            for i in 3...4 {
                #expect(abs(actual[i] - pixels[i]) <= 1)
                #expect(abs(actual[i] + actual[i + 2] - pixels[i] - pixels[i + 2]) <= 1)
            }
            let id = try #require(batch.kinds.first { $0.value == .symbol }?.key)
            let box = try #require(batch.frames[id])
            #expect(abs(box.width - CGFloat(geometry[0])) < 0.001)
            #expect(abs(box.height - CGFloat(geometry[1])) < 0.001)
        }
        try check(Image(systemName: "star.fill").font(.system(size: 17)), [66, 62, 52, 5, 4, 56, 54], exact: true)
        try check(Image(systemName: "trash").font(.system(size: 28, weight: .bold)), [96, 109, 88, 6, 7, 84, 95], exact: true)
        try check(Image(systemName: "house").font(.system(size: 40)), [170, 144, 115, 15, 10, 140, 124])
        try check(Image(systemName: "bell").symbolVariant(.fill).font(.system(size: 40)), [135, 144, 115, 12, 10, 111, 124])
        try check(Image(systemName: "star.fill").font(.system(size: 8, weight: .ultraLight)).imageScale(.small), [24, 23, 21, 2, 2, 20, 19])
        try check(Image(systemName: "star.fill").font(.system(size: 60, weight: .black)).imageScale(.large), [314, 298, 223, 23, 20, 268, 256])
    }

    @Test func symbolsInControlsAndTextUseTheSameBox() throws {
        let views = [
            AnyView(Label("a", systemImage: "star.fill")),
            AnyView(Button {} label: { Image(systemName: "star.fill") }),
            AnyView(Text("a\(Image(systemName: "star.fill"))")),
        ]
        for view in views {
            let batch = frame(session(view.font(.system(size: 17))), 100)
            #expect(batch.symbolGeometry.contains { $0.prefix(3).map { Int(($0 * 3).rounded()) } == [66, 62, 52] })
        }
    }

    @Test func symbolsAlignWithTextByEitherBaseline() throws {
        text.metrics = { _ in TextSize(width: 39, height: 61.0 / 3, firstBaseline: 49.0 / 3, lineHeight: 20) }
        for alignment in [VerticalAlignment.firstTextBaseline, .lastTextBaseline] {
            let row = HStack(alignment: alignment) { Image(systemName: "star.fill"); Text("Hello") }.font(.system(size: 17))
            let sample = session(row)
            sample.frame(time: 100, size: CGSize(width: 300, height: 600), pixelRatio: 3)
            let batch = Batch(sample.takeBatch() ?? [])
            let icon = try #require(batch.kinds.first { $0.value == .symbol }?.key)
            let title = try #require(batch.kinds.first { $0.value == .text }?.key)
            let y = try #require(batch.origins[icon]?.y)
            let textY = try #require(batch.origins[title]?.y)
            #expect(abs(textY - y - 1) < 0.001)
        }
    }

    @Test func onlyDirectionalSymbolsMirrorAndMissingSizesStaySquare() {
        func rtl(_ name: String) -> Batch {
            frame(session(Image(systemName: name).font(.system(size: 17)).environment(\.layoutDirection, .rightToLeft)), 100)
        }
        #expect(rtl("circle.fill").symbols.first?.isFilled == true)
        #expect(rtl("arrow.backward").mirrored == [true])
        #expect(rtl("arrow.left").mirrored == [false])
        let unknown = rtl("ellipsis.vertical")
        #expect(unknown.symbolGeometry.isEmpty)
        #expect(unknown.frames.values.contains(CGSize(width: 20, height: 20)))
        #expect(unknown.reports.contains { $0.contains("ellipsis.vertical") })
    }

    @Test func aSymbolThatIsNotThereIsReportedByName() {
        let batch = frame(session(VStack { Image(systemName: "nothing.like.it"); Image(systemName: "star.nothing"); Image(systemName: "star").symbolRenderingMode(.multicolor) }), 100)
        #expect(batch.reports.sorted() == ["Image: symbolRenderingMode multicolor", "image nothing.like.it", "image star.nothing, a simpler one is shown"])
        #expect(batch.symbols.count == 2 && batch.kinds.values.contains(.unsupported))
    }

    @Test func aPictureHasTheSizeOfTheCatalog() throws {
        let images = ["flag": CatalogImage(size: CGSize(width: 30, height: 20))]
        let session = session(VStack {
            Image("flag")
            Image("flag").renderingMode(.template).foregroundStyle(red)
            Image("flag").resizable().aspectRatio(contentMode: .fit).frame(width: 90, height: 90)
        }, images: images), batch = frame(session, 100)
        #expect(batch.images.filter { $0 == .init(name: "flag", tint: nil) }.count == 2 && batch.images.contains(.init(name: "flag", tint: 0xFFFF_0000)))
        let sizes = batch.kinds.filter { $0.value == .image }.compactMap { batch.frames[$0.key] }
        #expect(sizes.filter { $0 == CGSize(width: 30, height: 20) }.count == 2 && sizes.contains(CGSize(width: 90, height: 60)), "\(sizes)")
        #expect(batch.reports.isEmpty)
    }

    @Test func dataIsSharedAndReleasedAfterTheLastPicture() throws {
        let data = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAMAAAACCAIAAAASFvFNAAAAEElEQVR4nGP4z8AARAgKABv1Af+Oy8YUAAAAAElFTkSuQmCC")!
        let photo = try #require(UIImage(data: data, scale: 2))
        let image = Image(uiImage: photo)
        let session = session(VStack {
            image
            image.resizable(capInsets: EdgeInsets(top: 0.25, leading: 0.5), resizingMode: .tile)
            image.redacted(reason: .placeholder)
        })
        let first = frame(session, 100)
        #expect(first.imageData == [1: data])
        #expect(first.imageReferences.values.sorted() == [1, 1])
        #expect(first.imageScales == [2, 2])
        #expect(first.imageResizes == [[1, 0.5, 0.25, 0, 0]])
        #expect(first.reports.isEmpty)
        #expect(frame(session, 101).imageData.isEmpty)
        let backend = session.backend
        let ids = first.imageReferences.keys.sorted()
        let node = try #require(backend.node(ids[0]))
        let handle = try #require(node.handle)
        backend.updateContent(of: handle, node: node)
        let repeated = Batch(backend.takeBatch(session: 7, frame: 3) ?? [])
        #expect(repeated.imageData.isEmpty && repeated.imageReferences[ids[0]] == 1)
        for id in ids {
            let node = try #require(backend.node(id))
            node.content = .empty
            backend.updateContent(of: try #require(node.handle), node: node)
            let batch = Batch(backend.takeBatch(session: 7, frame: 4) ?? [])
            #expect(batch.releasedImages == (id == ids.last ? [1] : []))
        }
    }

    @Test func aPictureThatCannotBeShownIsReported() {
        let images = ["icon": CatalogImage(size: CGSize(width: 30, height: 20), isTemplate: true)]
        let batch = frame(session(VStack { Image("gone"); Image("icon"); Image("icon").redacted(reason: .placeholder) }, images: images), 100)
        #expect(batch.reports.sorted() == ["Image: template intent of the asset catalog", "image gone"])
        #expect(batch.images == [.init(name: "icon", tint: nil)], "a redacted picture never leaves Swift")
    }

    @Test func imagePaintSharesEncodedResourcesAcrossShapeTextAndCanvas() throws {
        let data = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAMAAAACCAIAAAASFvFNAAAAEElEQVR4nGP4z8AARAgKABv1Af+Oy8YUAAAAAElFTkSuQmCC")!
        let picture = Image(uiImage: try #require(UIImage(data: data, scale: 2)))
        let pattern = ImagePaint(image: picture, sourceRect: CGRect(x: 0.25, y: 0, width: 0.5, height: 1), scale: 3)
        let session = session(VStack {
            Rectangle().fill(.image(Image("grid"), scale: 2)).frame(width: 30, height: 20)
            Circle().stroke(pattern.opacity(0.5), lineWidth: 2).frame(width: 20, height: 20)
            Text(verbatim: "Ink").foregroundStyle(pattern)
            Canvas { context, _ in
                context.fill(Path(CGRect(x: 0, y: 0, width: 20, height: 10)), with: .style(pattern))
            }.frame(width: 20, height: 10)
        }, images: ["grid": CatalogImage(size: CGSize(width: 8, height: 8))])
        let batch = frame(session, 100)
        #expect(batch.imageData == [1: data])
        #expect(batch.imagePaints.filter { $0.resource == 1 }.count == 3)
        #expect(batch.imagePaints.filter { $0.backingScale == 2 }.count == 3)
        #expect(batch.imagePaints.contains(.init(name: nil, resource: 1, backingScale: 2, values: [0.25, 0, 0.5, 1, 3, 0.5])))
        #expect(batch.imagePaints.contains(.init(name: "grid", resource: nil, backingScale: nil, values: [0, 0, 1, 1, 2, 1])))
        #expect(batch.reports.isEmpty)
        #expect(frame(session, 101).imageData.isEmpty)
    }

    @Test func imagePaintReportsUnavailableNamedAndUnnamedBitmaps() {
        let unnamed = Image(_platformImage: PlatformImage(object: NSObject(), size: CGSize(width: 10, height: 10)))
        let batch = frame(session(VStack {
            Rectangle().fill(.image(Image("missing-grid")))
            Circle().fill(.image(unnamed))
        }), 100)
        #expect(batch.reports.sorted() == ["ImagePaint: catalog image missing-grid is unavailable", "ImagePaint: unnamed image has no supported encoded bitmap"])
        #expect(batch.imagePaints.isEmpty)
    }

    @Test func theListOfPicturesIsReadAsDartWritesIt() {
        // The same bytes as in view_test.dart.
        let bytes: [UInt8] = [1, 0, 0, 0, 2, 0, 0, 0, 0xC3, 0xA9, 0, 0, 0xA0, 0x41, 0, 0, 0x20, 0x41, 1]
        #expect(bytes.withUnsafeBufferPointer(CatalogImage.read) == ["\u{E9}": CatalogImage(size: CGSize(width: 20, height: 10), isTemplate: true)])
        #expect(CatalogImage.read(UnsafeBufferPointer(start: nil, count: 0)).isEmpty)
    }

    @Test func anEvenOddFillAndClipBothCarryTheRule() {
        let batch = frame(session(VStack { Color.red.clipShape(Circle(), style: FillStyle(eoFill: true)); Circle().fill(.red, style: FillStyle(eoFill: true)) }), 100)
        #expect(batch.reports.isEmpty)
        #expect(batch.shapeFlags == [0x40])
        #expect(batch.clipOptions == [1])
    }

    @Test func hardClipsDistinguishRectanglesAndPreserveWinding() {
        let batch = frame(session(VStack {
            Color.red.clipped()
            Color.red.clipShape(Circle(), style: FillStyle(eoFill: true, antialiased: false))
            Color.blue.cornerRadius(6, antialiased: false)
            Color.blue.clipped(antialiased: true)
        }), 100)
        #expect(batch.reports.isEmpty)
        #expect(batch.clipOptions == [6, 3, 2])
    }

    @Test func unsmoothedFillsAndStrokesKeepIndependentFlags() {
        let batch = frame(session(VStack {
            Circle().fill(.red, style: FillStyle(eoFill: true, antialiased: false))
            Circle().stroke(.blue, style: StrokeStyle(lineWidth: 2, lineCap: .round), antialiased: false)
            Canvas { context, _ in
                context.fill(Path(CGRect(x: 1, y: 1, width: 8, height: 8)), with: .color(.red),
                             style: FillStyle(eoFill: true, antialiased: false))
            }
        }), 100)
        #expect(batch.shapeFlags == [0xC0, 0x81])
        #expect(batch.fillRules == [3])
        #expect(batch.reports.isEmpty)
    }

    /// Angular gradient angles go on the wire in radians; `angle:` and `.conicGradient` span a full turn from that angle.
    @Test func angularGradientsSendAnglesInRadians() {
        let batch = frame(session(VStack {
            Circle().stroke(AngularGradient(colors: [.blue, .yellow], center: .center, startAngle: .degrees(-90), endAngle: .degrees(180)), lineWidth: 10)
            Rectangle().fill(AngularGradient(colors: [.blue, .yellow], center: .center, angle: .degrees(45)))
            Rectangle().fill(.conicGradient(colors: [.blue, .yellow], center: .center, angle: .degrees(45)))
        }), 100)
        #expect(batch.gradientGeometry.count == 3)
        let first = batch.gradientGeometry[0]
        #expect(first.kind == 2 && abs(first.a - -Float.pi / 2) < 1e-4 && abs(first.b - Float.pi) < 1e-4)
        for geo in batch.gradientGeometry.dropFirst() {
            #expect(geo.kind == 2 && abs(geo.a - Float.pi / 4) < 1e-4 && abs(geo.b - 9 * Float.pi / 4) < 1e-4)
        }
        #expect(batch.reports.isEmpty)
    }

    /// Measured on iOS 27.3: held opacity is 0.2 (light) / 0.4 (dark) for default, borderless, destructive and
    /// symbol labels, and 0.75 for plain in both schemes.
    @Test func heldButtonFlagsMatchIOSByStyleAndColorScheme() {
        let buttons = VStack {
            Button("default") {}
            Button("borderless") {}.buttonStyle(.borderless)
            Button("destructive", role: .destructive) {}
            Button {} label: { Label("symbol", systemImage: "star.fill") }
            Button("plain") {}.buttonStyle(.plain)
            Button("plain destructive", role: .destructive) {}.buttonStyle(.plain)
        }
        let light = frame(session(buttons), 100)
        #expect(light.buttons.map { light.buttonFlags[$0] } == [3, 3, 3, 3, 19, 19])
        let dark = frame(session(buttons.environment(\.colorScheme, .dark)), 100)
        #expect(dark.buttons.map { dark.buttonFlags[$0] } == [11, 11, 11, 11, 19, 19])
    }

    /// Measured on iOS 27.3 from rendered pixels: light (60,60,67 @ 0.29 = 0x4A3C3C43), dark (84,84,88 @ 0.60 = 0x99545458).
    /// Applies uniformly to horizontal and vertical dividers, list separators, and `.separator` shape style.
    @Test func dividersAndSeparatorsHaveTheColoursOfIOS() {
        let view = VStack {
            Divider()
            HStack { Divider() }
            Rectangle().fill(.separator).frame(width: 20, height: 2)
        }
        let light = frame(session(view), 100)
        #expect(light.colorValues.count == 2 && light.colorValues.values.allSatisfy { $0 == 0x4A3C_3C43 })
        #expect(light.shapes.first?.fill == 0x4A3C_3C43)
        let dark = frame(session(view.environment(\.colorScheme, .dark)), 100)
        #expect(dark.colorValues.count == 2 && dark.colorValues.values.allSatisfy { $0 == 0x9954_5458 })
        #expect(dark.shapes.first?.fill == 0x9954_5458)
    }
}
