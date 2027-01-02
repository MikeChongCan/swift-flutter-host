import CHost
import Foundation
import SwiftUISymbols
@_spi(FlutterBackend) import _SwiftUICore
#if canImport(CoreGraphics)
import CoreGraphics
#endif

private enum LayerLimitation: String {
    case shadow = "shadow on", blur = "blur on", mask = "mask on"
    case blend = "blendMode on", group = "compositingGroup with"
    case shader = "shader effect on"
    case backgroundExtension = "backgroundExtensionEffect on", scrollEdgeEffects = "scroll edge effects on"
}

/// A node of Dart's scene. Dart is told to destroy it with the next batch after the last reference is gone.
final class SceneNode {
    var spokenSpelling: [Range<Int>] = []
    let id: Int32
    weak var node: RenderNode?
    var kind: Wire.NodeKind
    // A removal transition can outlive the Swift graph it displays. Keep
    // its drawings alive until the parent stops displaying those children.
    var children: [SceneNode] = []
    fileprivate var layerLimitation: LayerLimitation?
    /// The last `scrollTo` that Dart was told of.
    var scrollRequest = 0
    var displayedSymbol: String?
    var sentSymbolTransition = false
    var displayedNumber: (text: String, value: Double?)?
    var pinchStart: CGPoint?
    var pendingStylusPose: (Int64, SpatialEventCollection.Event.InputDevicePose)?
    var hasSpokenTransferPoints = false
    private let released: ReleasedNodes

    init(id: Int32, kind: Wire.NodeKind, released: ReleasedNodes) {
        self.id = id
        self.kind = kind
        self.released = released
    }

    deinit { released.append(id) }
}

/// `deinit` may run on any thread.
final class ReleasedNodes: @unchecked Sendable {
    private let lock = NSLock()
    private var ids: [Int32] = []
    func append(_ id: Int32) { lock.withLock { ids.append(id) } }
    func take() -> [Int32] { lock.withLock { defer { ids.removeAll() }; return ids } }
}

/// Turns the render tree's changes into batches for Dart and asks Dart for text sizes.
@MainActor
public final class FlutterBackend: RenderBackend {
    public var supportsCompositing: Bool { true }
    public var supportsLocalTransfer: Bool { true }
    public var supportsTextSelection: Bool { true }
    public var supportsSystemGestureExclusion: Bool { true }
    private let root: SceneNode
    private let released = ReleasedNodes()
    private var nodes: [Int32: WeakNode] = [:]
    private struct Replacement {
        let start: Double
        var scale: CGFloat = 1
    }
    private var replacements: [Int32: Replacement] = [:]
    private var digitAnimations: [Int32: (animation: Animation, start: Double)] = [:]
    var frameTime: Double = 0
    var hasReplacements: Bool { !replacements.isEmpty || !digitAnimations.isEmpty }

    private var nextID: Int32 = 1
    private var glassTokens = GlassWireTokens()
    private var operations = ByteWriter.batchStart
    private var operationCount: UInt32 = 0
    private struct WeakNode { weak var node: SceneNode? }
    private var scheme: ColorScheme?
    /// Shortcut closures read the current environment after the graph has settled.
    private var changedButtons: [WeakNode] = []
    private var shortcutNodes: Set<Int32> = []
    private var wantsWindowKeys = false

    /// The field whose text Dart and Swift exchange directly: batches do not carry its text (plan, rule 20).
    var focusedField: Int32?
    /// Called for every use of what is missing: its name, where, and whether it is the first one with this name.
    var unsupported: (_ name: String, _ place: String?, _ isNew: Bool) -> Void = { _, _, _ in }
    private var reported: Set<String> = []
    /// Not in a batch yet. A report can come in the middle of another operation.
    private var newReports: [String] = []

    private func report(_ name: String, _ node: RenderNode?) { report(name, at: node?.path.map { "\($0)" }) }

    private func report(_ name: String, at place: String?) {
        let isNew = reported.insert(name).inserted
        if isNew { newReports.append(name) }
        unsupported(name, place, isNew)
    }

    /// Modifiers that the engine takes but does not carry out.
    public func reportUnsupported(_ name: String, path: ViewPath) { report(name, at: "\(path)") }

    public func usesHostEvent(_ name: String, path: ViewPath) {
        if name != "onOpenURL" && name != "refreshable" && name != "incomingShare" && name != "onModifierKeysChanged" { report(name, at: "\(path)") }
    }

    /// Send the window preference and report bars that the scene did not consume.
    func reportWindow(of graph: ViewGraph) {
        if wantsWindowKeys != graph.needsWindowKeys {
            wantsWindowKeys = graph.needsWindowKeys
            begin(.keyInterest, 0)
            operations.bool(wantsWindowKeys)
        }
        let preferred = graph.windowConfiguration.preferredColorScheme
        if scheme != preferred {
            scheme = preferred
            begin(.scheme, 0)
            operations.u8(preferred.map { $0 == .dark ? 2 : 1 } ?? 0)
        }
        if graph.navigationTitle != nil { report("navigationTitle", nil) }
        if graph.navigationSubtitle != nil { report("navigationSubtitle", nil) }
        for item in graph.windowToolbar.items { report(item.id == "navigation.back" ? "back button" : item.search != nil ? "searchable" : "toolbar(.\(item.placement))", nil) }
        for part in graph.windowConfiguration.unsupportedParts { report(part, nil) }
    }

    public var rootHandle: AnyObject { root }

    /// The pictures of the app's asset catalog. Layout needs their sizes; Dart has the files.
    private let images: [String: CatalogImage]

    init(measurer: TextMeasuring, images: [String: CatalogImage] = [:]) {
        self.measurer = measurer
        self.images = images
        root = SceneNode(id: 0, kind: .container, released: released)
        nodes[0] = WeakNode(node: root)
        Font.platformStyleMetrics = {
            let metrics = TypeScale.metrics($0)
            return (metrics.size, metrics.weight)
        }
        #if !canImport(Accessibility)
        AccessibilityNotification.poster = { [weak self] notification in
            switch notification {
            case .announcement(let text), .pageScrolled(let text):
                // Apple lets every thread post.
                let announce: @MainActor @Sendable () -> Void = {
                    guard let self, !self.sessionEnded else {
                        HostLog.write("error: an announcement after the end of its session is lost")
                        return
                    }
                    self.announce(text)
                }
                if Thread.isMainThread { MainActor.assumeIsolated(announce) } else { DispatchQueue.main.async(execute: announce) }
            case .layoutChanged: UnsupportedNotes.shared.add("AccessibilityNotification.LayoutChanged")
            case .screenChanged:
                let changed: @MainActor @Sendable () -> Void = {
                    guard let self, !self.sessionEnded else { return }
                    if !self.system.screenChanged() { UnsupportedNotes.shared.add("AccessibilityNotification.ScreenChanged") }
                }
                if Thread.isMainThread { MainActor.assumeIsolated(changed) } else { DispatchQueue.main.async(execute: changed) }
            }
        }
        #endif
    }

    func node(_ id: Int32) -> RenderNode? { nodes[id]?.node?.node }

    // MARK: Changes

    private func begin(_ op: Wire.Op, _ id: Int32) {
        operationCount += 1
        operations.u8(op.rawValue)
        operations.integer(id)
    }

    public func makeView(for node: RenderNode) -> AnyObject {
        let view = SceneNode(id: nextID, kind: kind(of: node), released: released)
        nextID += 1
        view.node = node
        view.layerLimitation = layerLimitation(node.content)
        nodes[view.id] = WeakNode(node: view)
        for name in node.actions.neverSent { report(name, node) }
        begin(.create, view.id)
        if node.actions.hover != nil || node.actions.hoverLocation != nil { begin(.hover, view.id) }
        if node.actions.keyPress != nil {
            begin(.keyInterest, view.id)
            operations.bool(true)
        }
        if node.actions.keyboardShortcut != nil { changedButtons.append(WeakNode(node: view)) }
        // Only the marked preview subtree is lifted into the drag shadow.
        let roles: UInt8 = (node.actions.dragItem != nil ? 1 : 0) | (node.actions.drop != nil ? 2 : 0)
            | (node.actions.isDragPreview ? 4 : 0)
        if roles != 0 {
            begin(.localTransfer, view.id)
            operations.u8(roles)
        }
        // A new scene node is already an empty container at the zero rect.
        // Updates must still send either default to clear a previous value.
        switch (view.kind, node.content) {
        case (.container, .empty), (.container, .effect(.group)):
            break
        default:
            writeContent(of: view, node: node)
        }
        if node.frame != .zero { setFrame(of: view, node: node) }
        if !node.presentation.isIdentity { setPresentation(of: view, node: node) }
        return view
    }

    public func updateContent(of view: AnyObject, node: RenderNode) {
        let view = view as! SceneNode
        view.kind = kind(of: node)
        if view.kind == .symbol, case .image(let image) = node.content,
           case .system(let name) = image.source, image.contentTransition == .symbolEffect(.replace),
           let shown = view.displayedSymbol, shown != name {
            // Keep the old glyph until it has shrunk. Further updates can change the destination.
            if replacements[view.id] == nil { replacements[view.id] = Replacement(start: frameTime) }
            return
        }
        if replacements.removeValue(forKey: view.id) != nil { setPresentation(of: view, node: node) }
        view.displayedSymbol = nil
        let limitation = layerLimitation(node.content)
        if limitation != view.layerLimitation {
            view.layerLimitation = limitation
            if let limitation { reportEmbeddedViews(in: node, limitation: limitation) }
        }
        if node.actions.keyboardShortcut != nil { changedButtons.append(WeakNode(node: view)) }
        writeContent(of: view, node: node)
    }

    private func updateDigits(_ view: SceneNode, _ node: RenderNode) {
        let previous = view.displayedNumber
        view.displayedNumber = nil
        if view.kind == .text, case .text(let text) = node.content, let down = text.numericDirection {
            let value = text.contentTransition.numericValue
            view.displayedNumber = (text.string, value)
            guard let previous, previous.text != text.string else { return }
            if let animation = node.contentAnimation {
                let countsDown: Bool
                if let value, let old = previous.value { countsDown = value < old }
                else { countsDown = down }
                digitAnimations[view.id] = (animation.numericTransitionClock, frameTime)
                begin(.numericText, view.id)
                operations.u8(countsDown ? 2 : 1)
                return
            }
        }
        if digitAnimations.removeValue(forKey: view.id) != nil {
            begin(.numericText, view.id)
            operations.u8(3)
        }
    }

    func stepReplacements() {
        for (id, digits) in digitAnimations {
            guard nodes[id]?.node != nil else {
                digitAnimations[id] = nil
                continue
            }
            let sample = digits.animation.sampleContentTransition(at: frameTime - digits.start)
            begin(.numericText, id)
            if sample.finished || node(id) == nil {
                digitAnimations[id] = nil
                operations.u8(3)
            } else {
                operations.u8(0)
                operations.f32(CGFloat(sample.progress))
            }
        }
        for (id, transition) in replacements {
            guard let view = nodes[id]?.node, let node = view.node else {
                replacements[id] = nil
                continue
            }
            let progress = min(1, max(0, (frameTime - transition.start) / 0.2))
            if progress >= 0.5, case .image(let image) = node.content,
               case .system(let name) = image.source, view.displayedSymbol != name {
                writeContent(of: view, node: node)
            }
            if progress >= 1 {
                replacements[id] = nil
            } else {
                let t = abs(2 * progress - 1)
                replacements[id]?.scale = CGFloat(t * t * (3 - 2 * t))
            }
            setPresentation(of: view, node: node)
        }
    }

    private func kind(of node: RenderNode) -> Wire.NodeKind {
        if let drag = node.actions.sheetDrag { return drag.glassRadius == nil ? .sheet : .unevenGlassSheet }
        if node.actions.listGesture != nil || node.actions.secondaryClick != nil { return .gesture }
        if node.actions.touch != nil && node.content == .effect(.tapTarget) { return .touch }
        if node.actions.isSliderDrag && node.content == .effect(.tapTarget) { return .gesture }
        return switch node.content {
        case .empty, .effect(.group), .effect(.focusable), .effect(.systemGestureExclusion): .container
        case .text(let text): text.rendererDrawing != nil ? .textDrawing : text.uniformPaint == nil ? .text : .textWithPaint
        case .color: .color
        case .textField: .textField
        case .button: .button
        case .shape(let shape): shape.shadow.map { $0.isInner ? .innerShadowedShape : .shadowedShape } ?? .shape
        case .drawing: .drawing
        case .platformView(let token) where token.object is any _TextureLayer: .texture
        case .effect(.shadow): .shadow
        case .image(let image): image.redactedColor == nil ? picture(of: image).kind : .color
        case .scrollView: .scroll
        case .effect(.blur): .blur
        case .effect(.mask): .mask
        case .effect(.maskSource): .maskSource
        case .effect(.compositingGroup): .compositingGroup
        case .effect(.blendMode): .blend
        case .effect(.shaderEffect): .shaderEffect
        case .effect(.backgroundExtension): .backgroundExtension
        case .effect(.glassSurface): .glassSurface
        case .effect(.transform): .transform
        case .effect(.projection): .projection
        case .effect(.opacity): .opacity
        case .effect(.clip): .clip
        case .effect(.contentShape(let path)) where path.isEmpty: .untouchable
        case .effect(.contentShape): .contentShape
        // Without a tap it is for other gestures, which come later. A button of the app around it still gets the tap.
        case .effect(.tapTarget): node.actions.primary == nil ? .container : .button
        default: .unsupported
        }
    }

    private enum Picture {
        case symbol(SymbolGlyph, isExact: Bool), asset(String, CatalogImage)
        case data(_EncodedImage)
        /// With the name for the report.
        case missing(String)

        var kind: Wire.NodeKind {
            switch self {
            case .symbol: .symbol
            case .asset, .data: .image
            case .missing: .unsupported
            }
        }
    }

    private func picture(of image: ResolvedImage) -> Picture {
        // Never the picture itself: it can be private.
        if image.redactedColor != nil { return .missing("Image: redacted") }
        switch image.source {
        case .system(let name):
            guard let found = SymbolGlyph.find(name) else { return .missing("image \(name)") }
            return .symbol(found.glyph, isExact: found.isExact)
        case .named(let name):
            guard let found = images[name] else { return .missing("image \(name)") }
            return .asset(name, found)
        case .platform(let platform):
            guard let file = platform.object as? _EncodedImage, file.data.count <= Int32.max else { return .missing("image data") }
            return .data(file)
        }
    }

    private func writeSymbol(_ glyph: SymbolGlyph, exact: Bool, image: ResolvedImage, node: RenderNode) {
        if image.capInsets != EdgeInsets() || image.resizingMode == .tile { report("resizable capInsets or tile", node) }
        if !exact, case .system(let name) = image.source { report("image \(name), a simpler one is shown", node) }
        operations.symbol(glyph, of: image)
    }

    /// Resource IDs belong to the session, not to a UIImage that can outlive it.
    private final class ImageResource {
        let id: Int32
        let file: _EncodedImage
        var users = 0
        init(id: Int32, file: _EncodedImage) { self.id = id; self.file = file }
    }

    private var imageResources: [ObjectIdentifier: ImageResource] = [:]
    private var nodeImages: [Int32: [ObjectIdentifier: Int32]] = [:]
    private var nextImageID: Int32 = 1

    /// Reconcile the set of pictures used by a node, including repeated draws in a Canvas.
    func prepareCanvasImages(_ files: [_EncodedImage], for node: Int32) -> [ObjectIdentifier: Int32] {
        let previous = nodeImages[node] ?? [:]
        var ids: [ObjectIdentifier: Int32] = [:]
        for file in files {
            let key = ObjectIdentifier(file)
            guard ids[key] == nil else { continue }
            if imageResources[key] == nil {
                imageResources[key] = ImageResource(id: nextImageID, file: file)
                begin(.imageData, nextImageID)
                operations.imageData(file.data)
                nextImageID += 1
            }
            let resource = imageResources[key]!
            if previous[key] == nil { resource.users += 1 }
            ids[key] = resource.id
        }
        for key in previous.keys where ids[key] == nil {
            let old = imageResources[key]!
            old.users -= 1
            if old.users == 0 {
                imageResources[key] = nil
                begin(.releaseImage, old.id)
            }
        }
        nodeImages[node] = ids.isEmpty ? nil : ids
        return ids
    }

    /// A drawing is a count followed by tagged records. State replaces the previous state.
    /// A layer has its own count and initially uses an identity state.
    private func writeDrawing(_ commands: [DrawCommand], node: RenderNode, ids: [ObjectIdentifier: Int32]) {
        var paragraphs: [MeasuredTextParagraph: Int] = [:]
        writeDrawing(commands, node: node, ids: ids, paragraphs: &paragraphs)
    }

    private func writeDrawing(_ commands: [DrawCommand], node: RenderNode, ids: [ObjectIdentifier: Int32],
                              paragraphs: inout [MeasuredTextParagraph: Int]) {
        func rect(_ rect: CGRect) {
            operations.point(rect.origin)
            operations.f32(rect.width)
            operations.f32(rect.height)
        }
        operations.i32(commands.count)
        for command in commands {
            switch command {
            case .state(let state):
                operations.u8(0)
                let m = state.transform
                for value in [m.a, m.b, m.c, m.d, m.tx, m.ty, CGFloat(state.opacity)] { operations.f32(value) }
                let blend = Wire.blendCode(state.blendMode)
                if blend == nil { report("GraphicsContext: blend mode", node) }
                operations.u8(blend ?? 0)
                operations.i32(state.clips.count)
                for clip in state.clips {
                    operations.path(clip.path)
                    operations.bool(clip.path._usesEvenOddFill)
                    operations.bool(clip.inverse)
                    operations.bool(clip.antialiased)
                }
                operations.i32(state.filters.count)
                for filter in state.filters {
                    switch filter {
                    case let .blur(radius, opaque):
                        operations.u8(0)
                        operations.f32(radius)
                        operations.bool(opaque)
                    case .shadow(let shadow):
                        let hasOptions = !shadow.drawingOptions.isEmpty || shadow.drawingBlendMode != .normal
                        operations.u8(hasOptions ? 5 : 1)
                        operations.dropShadow(shadow)
                        if hasOptions {
                            operations.u8(UInt8(truncatingIfNeeded: shadow.drawingOptions.rawValue))
                            operations.u8(Wire.blendCode(shadow.drawingBlendMode) ?? 0)
                        }
                    case .projection(let m):
                        operations.u8(2)
                        for value in [m.m11, m.m12, m.m13, m.m21, m.m22, m.m23, m.m31, m.m32, m.m33] { operations.f32(value) }
                    case .shaderEffect(let effects):
                        operations.u8(4)
                        operations.shaderEffects(effects)
                    case let .colorMatrix(matrix, isPremultiplied, linear):
                        operations.u8(6)
                        operations.u8((linear ? 1 : 0) | (isPremultiplied ? 2 : 0))
                        for value in matrix._rowMajor { operations.f32(CGFloat(value)) }
                    }
                }
            case let .fill(path, paint):
                operations.u8(1)
                operations.path(path)
                operations.paint(checkedPaint(paint, node: node), imageIDs: ids)
                operations.u8((path._usesEvenOddFill ? 1 : 0) | (path._isAntialiased ? 0 : 2))
            case let .stroke(path, paint, style):
                operations.u8(2)
                operations.path(path)
                operations.paint(checkedPaint(paint, node: node), imageIDs: ids)
                operations.strokeStyle(style, width: style.lineWidth, antialiased: path._isAntialiased)
            case let .text(text, point, anchor):
                let paint = text.uniformPaint
                operations.u8(paint == nil ? 3 : 7)
                operations.point(point)
                operations.f32(anchor.x)
                operations.f32(anchor.y)
                writeText(text, with: paint, node: node, standalone: false, imageIDs: ids)
            case let .textBox(text, box):
                let paint = text.uniformPaint
                operations.u8(paint == nil ? 4 : 8)
                rect(box)
                writeText(text, with: paint, node: node, standalone: false, imageIDs: ids)
            case let .measuredText(paragraph, clips):
                operations.u8(9)
                if let id = paragraphs[paragraph] {
                    operations.i32(id)
                    operations.bool(false)
                } else {
                    let id = paragraphs.count
                    paragraphs[paragraph] = id
                    operations.i32(id)
                    operations.bool(true)
                    operations.f32(paragraph.size.width)
                    operations.f32(paragraph.size.height)
                    let paint = paragraph.text.uniformPaint
                    operations.bool(paint != nil)
                    writeText(paragraph.text, with: paint, node: node, standalone: false, imageIDs: ids)
                }
                operations.i32(clips?.count ?? 0)
                for clip in clips ?? [] { rect(clip) }
            case let .image(image, box):
                operations.u8(5)
                guard [box.origin.x, box.origin.y, box.width, box.height].allSatisfy({ Float($0).isFinite }) else {
                    report("GraphicsContext: non-finite image bounds", node)
                    rect(.zero)
                    operations.u8(3) // Missing image, preserving the command count.
                    continue
                }
                rect(box)
                for part in image.unsupportedParts { report("Image: \(part)", node) }
                switch picture(of: image) {
                case let .symbol(glyph, exact):
                    operations.u8(0)
                    writeSymbol(glyph, exact: exact, image: image, node: node)
                case let .asset(name, asset):
                    if asset.isTemplate, image.tint == nil { report("Image: template intent of the asset catalog", node) }
                    operations.u8(1)
                    operations.string(name)
                case .data(let file):
                    operations.u8(2)
                    operations.integer(ids[ObjectIdentifier(file)]!)
                    operations.f32(file.scale)
                case .missing(let name):
                    report(name, node)
                    operations.u8(3)
                    continue
                }
                if case .system = image.source { continue }
                operations.bool(image.tint != nil)
                if let tint = image.tint { operations.color(tint) }
                operations.bool(image.resizingMode == .tile)
                let caps = image.capInsets
                for inset in [caps.leading, caps.top, caps.trailing, caps.bottom] { operations.f32(inset) }
            case .layer(let children):
                operations.u8(6)
                writeDrawing(children, node: node, ids: ids, paragraphs: &paragraphs)
            }
        }
    }

    private func imagePaintFile(_ paint: ResolvedPaint?) -> _EncodedImage? {
        guard case .image(let image) = paint, case .platform(let platform) = image.source,
              let file = platform.object as? _EncodedImage, file.data.count <= Int32.max else { return nil }
        return file
    }

    private func checkedPaint(_ paint: ResolvedPaint?, node: RenderNode) -> ResolvedPaint? {
        guard case .image(let image) = paint else { return paint }
        let missing: String
        switch image.source {
        case .named(let name):
            if let asset = images[name] {
                if asset.isTemplate { report("ImagePaint: template catalog assets use the bitmap colors", node) }
                return paint
            }
            missing = "catalog image \(name) is unavailable"
        case .platform:
            if imagePaintFile(paint) != nil { return paint }
            missing = "unnamed image has no supported encoded bitmap"
        case .system:
            missing = "symbol images cannot be used as bitmap patterns"
        }
        report("ImagePaint: \(missing)", node)
        return .color(Color.Resolved(red: 0, green: 0, blue: 0, opacity: 0))
    }

    private func drawingFiles(_ commands: [DrawCommand]) -> [_EncodedImage] {
        var files: [_EncodedImage] = []
        for command in commands {
            switch command {
            case .image(let image, _):
                if case .data(let file) = picture(of: image) { files.append(file) }
            case .fill(_, let paint), .stroke(_, let paint, _):
                if let file = imagePaintFile(paint) { files.append(file) }
            case .text(let text, _, _), .textBox(let text, _):
                if let file = imagePaintFile(text.uniformPaint) { files.append(file) }
            case .measuredText(let paragraph, _):
                if let file = imagePaintFile(paragraph.text.uniformPaint) { files.append(file) }
            case .layer(let nested):
                files.append(contentsOf: drawingFiles(nested))
            default: break
            }
        }
        return files
    }

    private func writeContent(of view: SceneNode, node: RenderNode) {
        if view.kind != .glassSurface { glassTokens.remove(node: view.id) }
        if view.kind == .text || view.displayedNumber != nil { updateDigits(view, node) }
        let imageIDs: [ObjectIdentifier: Int32]
        let picture: Picture? = if case .image(let image) = node.content, view.kind != .gesture { self.picture(of: image) } else { nil }
        let drawing: [DrawCommand]? = switch node.content {
        case .drawing(let commands) where view.kind == .drawing: commands
        case .text(let text) where view.kind == .textDrawing: text.rendererDrawing?.commands
        default: nil
        }
        let topLevelPaint: ResolvedPaint? = switch node.content {
        case .shape(let shape): shape.customPaint
        case .text(let text) where view.kind == .textWithPaint: text.uniformPaint
        default: nil
        }
        if case .data(let file) = picture {
            imageIDs = prepareCanvasImages([file], for: view.id)
            begin(.imageReference, view.id)
        } else {
            let files = drawing.map(drawingFiles) ?? imagePaintFile(topLevelPaint).map { [$0] } ?? []
            imageIDs = files.isEmpty && nodeImages[view.id] == nil ? [:] : prepareCanvasImages(files, for: view.id)
            begin(.content, view.id)
        }
        operations.u8(view.kind.rawValue)
        if let drag = node.actions.sheetDrag {
            // Negative values carry the scroll-first policy without adding payload to the old node kinds.
            operations.f32(drag.scrollsFirst ? -(drag.expansion + 1) : drag.expansion)
            if let radius = drag.glassRadius {
                operations.f32(radius)
                operations.f32(drag.glassBottomRadius)
            }
            return
        }
        if view.kind == .touch, let touch = node.actions.touch?() {
            let priority: UInt8 = touch.priority == .high ? 1 : touch.priority == .simultaneous ? 2 : 0
            let deadlines = touch.holds
            let holds = deadlines.filter { $0.isRepresentable }
            if holds.count != deadlines.count { report("LongPressGesture minimumDuration", node) }
            if holds.count > 256 { report("too many LongPressGesture deadlines", node) }
            let extras = holds.dropFirst().prefix(255)
            var flags = priority | (touch.pinch ? 4 : 0) | (touch.taps > 0 ? 8 : 0) | (touch.waitsForMoreTaps ? 16 : 0)
            if !extras.isEmpty { flags |= 32 }
            if touch.spatial {
                flags |= 64
                if touch.pinch || touch.hold != nil || touch.waitsForMoreTaps {
                    report("SpatialEventGesture: combine timed or pinch recognizers using a separate simultaneousGesture", node)
                }
            }
            if touch.needsInputKind {
                flags |= 128
                if touch.inputKinds != .all && touch.inputKinds.contains(.indirectTouch) {
                    report("indirectTouch: trackpad scroll and pan signals provide no individual touch contacts", node)
                }
            }
            operations.u8(flags)
            operations.f32(touch.drag ?? -1)
            operations.f32(holds.first?.duration ?? -1)
            operations.f32(holds.first?.tolerance ?? touch.tolerance)
            if !extras.isEmpty {
                operations.u8(UInt8(extras.count))
                for hold in extras {
                    operations.f32(hold.duration)
                    operations.f32(hold.tolerance)
                }
            }
            if flags & 128 != 0 { operations.u8(UInt8(truncatingIfNeeded: touch.inputKinds.rawValue)) }
            if touch.drag == nil && touch.hold == nil && touch.taps == 0 && !touch.pinch && !touch.spatial { report("gesture", node) }
            return
        }
        if view.kind == .gesture {
            let flags = node.actions.isSliderDrag ? Wire.sliderDrag : node.actions.listGesture?.flags ?? 0
            operations.u8(flags | (node.actions.secondaryClick == nil ? 0 : 4))
            if flags & 2 != 0 {
                operations.f32(ListGestureAction.autoScrollBand)
                operations.f32(ListGestureAction.autoScrollSpeed)
            }
            return
        }
        switch node.content {
        case .text(let text):
            if view.kind == .textDrawing, let custom = text.rendererDrawing {
                // The source text also supplies the accessible label.
                operations.text(text)
                for value in [custom.padding.top, custom.padding.leading, custom.padding.bottom, custom.padding.trailing] {
                    if !Float(value).isFinite { report("textRenderer: displayPadding must be finite", node) }
                    operations.f32(Float(value).isFinite ? max(0, value) : 0)
                }
                writeDrawing(custom.commands, node: node, ids: imageIDs)
            } else {
                writeText(text, with: view.kind == .textWithPaint ? topLevelPaint : nil, node: node, standalone: true, imageIDs: imageIDs)
            }
            let spelling = text._spellOutRanges
            if view.spokenSpelling != spelling {
                view.spokenSpelling = spelling
                begin(.spokenSpelling, view.id)
                operations.i32(spelling.count)
                for range in spelling { operations.i32(range.lowerBound); operations.i32(range.upperBound) }
            }
        case .color(let color):
            operations.color(color)
        case .textField(let field):
            reportLayerLimitations(node)
            for part in field.unsupportedParts { report("TextField: \(part)", node) }
            let carriesText = focusedField != view.id
            operations.bool(carriesText)
            operations.string(carriesText ? field.text : "")
            operations.i32(carriesText ? field.selection?.lowerBound ?? -1 : -1)
            operations.i32(carriesText ? field.selection?.upperBound ?? -1 : -1)
            operations.string(field.placeholder)
            operations.font(field.font)
            operations.color(field.color)
            operations.bool(field.isEnabled)
            operations.bool(field.isSecure)
            // Low bit preserves wrapping for older readers. Only a vertical field can
            // wrap its display while asking Android for a single-line IME action.
            var lines: UInt8 = field.isMultiline || field.wraps ? Wire.FieldFlag.multiline : 0
            if let strike = field.strikethroughStyle {
                lines |= Wire.FieldFlag.strike
                if strike.pattern != .solid || strike.color != nil { report("TextField: using a solid strike in the text color", node) }
            }
            if field.wraps { lines |= Wire.FieldFlag.wraps }
            if field.alignment == .center { lines |= Wire.FieldFlag.center }
            if field.alignment == .trailing { lines |= Wire.FieldFlag.trailing }
            let writing = field.writingDirection ?? field.layoutDirection
            let alignment = field.alignmentDirection ?? writing
            if writing == .rightToLeft { lines |= Wire.FieldFlag.rightToLeft }
            if field.style == .roundedBorder { lines |= Wire.FieldFlag.roundedBorder }
            if field.style == .squareBorder { lines |= Wire.FieldFlag.squareBorder }
            operations.u8(lines)
            operations.bool(field.wantsFocus)
            if let border = field.borderShape, border == .capsule || border == .roundedRectangle {
                begin(.fieldBorderShape, view.id)
                operations.u8(border == .capsule ? 1 : 2)
            }
            if field.hasMixedParagraphDirections { report("TextField: different writing directions across paragraphs", node) }
            if alignment != writing || field.typesettingLocale != nil || field.selectionAffinity != .automatic || field.font.nominalSize != nil {
                begin(.fieldTypography, view.id)
                operations.bool(alignment == .rightToLeft)
                operations.u8(field.selectionAffinity == .automatic ? 0 : field.selectionAffinity == .upstream ? 1 : 2)
                operations.string(field.typesettingLocale ?? "")
                operations.f32(field.font.nominalSize ?? 0)
            }
            if field.submitLabel != nil || field.keyboardScheme != nil {
                begin(.fieldOptions, view.id)
                operations.u8(field.submitLabel?.rawValue ?? 0)
                operations.bool(field.keyboardScheme == .dark)
            }
            if field.inputKeyboard != 0 || field.autocapitalization != nil || field.isAutocorrectionDisabled || !field.autofillHint.isEmpty {
                begin(.inputTraits, view.id)
                operations.u8(field.inputKeyboard)
                operations.u8(UInt8(clamping: field.autocapitalization ?? 0))
                operations.bool(field.isAutocorrectionDisabled)
                operations.string(field.autofillHint)
            }
            if !field.isSecure && (!field.foregroundRuns.isEmpty || !field.styleRuns.isEmpty || field.lineSpacing != 0) {
                begin(.fieldStyles, view.id)
                operations.editorStyles(field)
            }
            if let label = field.submitLabel {
                switch label {
                case .join, .route, .continue: report("submitLabel: \(label)", node)
                default: break
                }
                if field.isMultiline { report("submitLabel: multiline", node) }
            }
        case .effect(.focusable(let wanted, let ring)):
            begin(.focusable, view.id)
            operations.bool(wanted)
            if ring { report("focusable: focus ring", node) }
        case .effect(.systemGestureExclusion(let edges)):
            if !edges.isEmpty {
                begin(.systemGestureExclusion, view.id)
                operations.u8(UInt8(bitPattern: edges.rawValue))
            }
        case .button(let button):
            for part in button.unsupportedParts { report("Button: \(part)", node) }
            var flags: UInt8 = button.isEnabled ? Wire.ButtonFlags.enabled : 0
            if button.isListRow {
                flags |= Wire.ButtonFlags.hearsPress
            } else {
                flags |= Wire.ButtonFlags.dims
                if button.style == .plain || button.style == .bordered || button.style == .borderedProminent {
                    flags |= Wire.ButtonFlags.dimsPlain
                }
                if button.style != .plain && button.colorScheme == .dark {
                    flags |= Wire.ButtonFlags.dimsDark
                }
            }
            operations.u8(flags)
        case .effect(.tapTarget):
            if node.actions.primary == nil { report("gesture", node) } else { operations.u8(Wire.ButtonFlags.enabled | (node.actions.pressed == nil ? 0 : Wire.ButtonFlags.hearsPress)) }
        case .shape(var shape):
            if let shadow = shape.shadow { operations.dropShadow(shadow) }
            shape.customPaint = checkedPaint(shape.customPaint, node: node)
            operations.shape(shape, imageIDs: imageIDs)
        case .drawing(let commands):
            writeDrawing(commands, node: node, ids: imageIDs)
        case .image(let image):
            if var placeholder = image.redactedColor {
                placeholder.opacity *= 0.2
                operations.color(placeholder)
                return
            }
            for part in image.unsupportedParts(standaloneSymbol: view.kind == .symbol) {
                report("Image: \(part)", node)
            }
            switch picture! {
            case .symbol(let glyph, let isExact):
                if case .system(let name) = image.source { view.displayedSymbol = name }
                writeSymbol(glyph, exact: isExact, image: image, node: node)
            case .asset, .data:
                if case .asset(let name, let asset) = picture {
                    if asset.isTemplate, image.tint == nil { report("Image: template intent of the asset catalog", node) }
                    operations.string(name)
                } else if case .data(let file) = picture {
                    operations.integer(imageIDs[ObjectIdentifier(file)]!)
                    operations.f32(file.scale)
                }
                operations.bool(image.tint != nil)
                if let tint = image.tint { operations.color(tint) }
                if image.capInsets != EdgeInsets() || image.resizingMode == .tile {
                    begin(.resizeImage, view.id)
                    operations.bool(image.resizingMode == .tile)
                    let caps = image.capInsets
                    for inset in [caps.leading, caps.top, caps.trailing, caps.bottom] { operations.f32(inset) }
                }
            case .missing(let name):
                report(name, node)
                operations.string(name)
            }
        case .scrollView(let scroll):
            if scroll.showsIndicators || scroll.canRefresh { reportLayerLimitations(node) }
            for part in scroll.unsupportedParts { report("ScrollView: \(part)", node) }
            if scroll.scrollRequestID != view.scrollRequest, node.contentAnimation != nil { report("scrollTo: its animation", node) }
            view.scrollRequest = scroll.scrollRequestID
            operations.scroll(scroll)
            if let effects = scroll.edgeEffects {
                begin(.scrollEdgeEffects, view.id)
                operations.color(effects.color)
                for band in [effects.top, effects.left, effects.bottom, effects.right] {
                    operations.u8(band.style.rawValue)
                    operations.f32(band.width)
                }
            }
        case .effect(.blur(let radius, let opaque)):
            operations.f32(radius)
            operations.bool(opaque)
        case .effect(.mask), .effect(.maskSource), .effect(.compositingGroup):
            break
        case .effect(.blendMode(let mode)):
            operations.u8(Wire.blendCode(mode) ?? 0)
        case .effect(.shaderEffect(let effects)):
            operations.shaderEffects(effects)
        case .effect(.backgroundExtension(let insets)):
            for inset in [insets.top, insets.leading, insets.bottom, insets.trailing] { operations.f32(inset) }
        case .effect(.glassSurface(let glass)):
            let shape = glassTokens.shape(glass.shape), union = glassTokens.union(glass.union, node: view.id)
            operations.glass(glass, shape: shape, union: union)
        case .effect(.shadow(let shadow)):
            operations.dropShadow(shadow)
        case let .effect(.transform(offset, scale, degrees, anchor)):
            for value in [offset.width, offset.height, scale.width, scale.height, CGFloat(degrees), anchor.x, anchor.y] {
                operations.f32(value)
            }
        case let .effect(.projection(m)):
            for value in [m.m11, m.m12, m.m13, m.m21, m.m22, m.m23, m.m31, m.m32, m.m33] {
                operations.f32(value)
            }
        case .effect(.opacity(let opacity)):
            operations.f32(CGFloat(opacity))
        case .effect(.clip(let path)):
            operations.path(path)
            if path._usesEvenOddFill || !path._isAntialiased {
                begin(.clipOptions, view.id)
                var flags: UInt8 = path._usesEvenOddFill ? 1 : 0
                if !path._isAntialiased { flags |= path.isRectangularClip ? 6 : 2 }
                operations.u8(flags)
            }
        case .platformView(let token) where view.kind == .texture:
            let layer = token.object as! any _TextureLayer
            operations.i32(layer._textureID)
            operations.bool(layer._textureFill)
            reportLayerLimitations(node)
        case .empty, .effect(.group):
            break
        case .effect(.contentShape(let path)):
            if !path.isEmpty {
                operations.path(path)
                operations.bool(path._usesEvenOddFill)
            }
        default:
            let name = Self.name(of: node.content)
            report(name, node)
            operations.string(name)
        }
        if case .image(let image) = node.content {
            begin(.pictureName, view.id)
            operations.string(image.spokenName)
        }
    }

    private func writeText(_ text: ResolvedText, with paint: ResolvedPaint?, node: RenderNode, standalone: Bool,
                           imageIDs: [ObjectIdentifier: Int32]) {
        for part in text.unsupportedParts(standalone: standalone, paintsForeground: paint != nil) { report("Text: \(part)", node) }
        var mask = text
        if paint != nil { mask.color.opacity = 1 }
        operations.text(mask)
        if let paint { operations.paint(checkedPaint(paint, node: node), imageIDs: imageIDs) }
    }

    // The scene paints masked scroll thumbs in the same layer as the rows.
    // Editors and refresh spinners remain independently composited widgets.
    private func layerLimitation(_ content: RenderContent) -> LayerLimitation? {
        switch content {
        case .effect(.shadow(let shadow)) where shadow.color.opacity > 0: .shadow
        case .effect(.blur(let radius, _)) where radius > 0: .blur
        case .effect(.mask): .mask
        case .effect(.blendMode(let mode)) where mode != .normal: .blend
        case .effect(.shaderEffect): .shader
        case .effect(.backgroundExtension(let insets)) where insets != EdgeInsets(): .backgroundExtension
        case .scrollView(let scroll) where scroll.edgeEffects != nil: .scrollEdgeEffects
        case .effect(.compositingGroup): .group
        default: nil
        }
    }

    private func reportEmbeddedView(_ node: RenderNode, limitation: LayerLimitation) {
        switch node.content {
        case .platformView(let token) where token.object is any _TextureLayer:
            report("\(limitation.rawValue) video preview", node)
        case .textField:
            report("\(limitation.rawValue) TextField", node)
        case .scrollView(let scroll):
            if scroll.showsIndicators && limitation != .mask { report("\(limitation.rawValue) scroll indicators", node) }
            if scroll.canRefresh { report("\(limitation.rawValue) refresh indicator", node) }
        default: break
        }
    }

    private func reportLayerLimitations(_ node: RenderNode) {
        var parent = node.parent
        while let ancestor = parent {
            if let limitation = layerLimitation(ancestor.content) { reportEmbeddedView(node, limitation: limitation) }
            parent = ancestor.parent
        }
    }

    // An effect can become active without rewriting its descendants.
    private func reportEmbeddedViews(in node: RenderNode, limitation: LayerLimitation) {
        for child in node.children {
            reportEmbeddedView(child, limitation: limitation)
            reportEmbeddedViews(in: child, limitation: limitation)
        }
    }

    private static func name(of content: RenderContent) -> String {
        let mirror = Mirror(reflecting: content)
        guard let child = mirror.children.first, let label = child.label else { return "\(content)" }
        if label == "effect" { return "effect " + (Mirror(reflecting: child.value).children.first?.label ?? "\(child.value)") }
        return label
    }

    public func setFrame(of view: AnyObject, node: RenderNode) {
        begin(.frame, (view as! SceneNode).id)
        operations.f32(node.frame.minX)
        operations.f32(node.frame.minY)
        operations.f32(node.frame.width)
        operations.f32(node.frame.height)
    }

    public func setChildren(of view: AnyObject, node: RenderNode, to children: [AnyObject]) {
        let view = view as! SceneNode
        guard !view.children.elementsEqual(children, by: { $0 === $1 }) else { return }
        view.children = children.map { $0 as! SceneNode }
        begin(.children, view.id)
        operations.i32(view.children.count)
        for child in view.children { operations.integer(child.id) }
    }

    public func setPresentation(of view: AnyObject, node: RenderNode) {
        let p = node.presentation
        let scene = view as! SceneNode
        let id = scene.id
        if let symbol = p.symbol {
            begin(.symbolTransition, id)
            operations.u8(symbol.motion.rawValue)
            operations.u8(symbol.grouping.rawValue)
            operations.f32(CGFloat(symbol.visibility))
            scene.sentSymbolTransition = true
        } else if scene.sentSymbolTransition {
            begin(.symbolTransition, id)
            operations.u8(0)
            scene.sentSymbolTransition = false
        }
        let factor = replacements[id]?.scale ?? 1
        begin(.presentation, id)
        for value in [CGFloat(p.opacity) * factor, p.scale.width * factor, p.scale.height * factor, p.anchor.x, p.anchor.y, p.offset.width, p.offset.height, CGFloat(p.rotationDegrees)] {
            operations.f32(value)
        }
    }

    // MARK: Services

    var sessionEnded = false
    var screenUpdate: (@MainActor (String) -> Void)?
    var system = SystemServices.native
    /// Not in a batch yet: they are asked for between the steps, and go to Dart with the answer to the call that is running.
    private var services: [DartService] = []
    var hasServices: Bool { !services.isEmpty }

    public func openURL(_ url: URL) { openURL(url) { _ in } }

    public func openURL(_ url: URL, completion: @escaping @MainActor (Bool) -> Void) {
        guard !sessionEnded else { return completion(false) }
        // One letter is a drive of Windows, which would start a program from there.
        guard let scheme = url.scheme?.lowercased(), scheme.count > 1 else {
            HostLog.write("error: openURL needs a link with a scheme")
            return completion(false)
        }
        if scheme == "file" {
            report("openURL of a file", nil)
            return completion(false)
        }
        if scheme == "app-settings", !system.hasAppSettings {
            report("UIApplication.openSettingsURLString", nil)
            return completion(false)
        }
        system.open(url) { [weak self] answer in
            if answer == .missing { self?.report("openURL", nil) }
            // Without the link: it can be private.
            if answer == .failed { HostLog.write("error: the system opens no link of the scheme \(scheme)") }
            completion(answer == .done)
        }
    }

    public func previewFile(_ file: URL, completion: @escaping @MainActor (Bool) -> Void) {
        guard !sessionEnded else { return completion(false) }
        guard file.isFileURL else {
            HostLog.write("error: quickLookPreview needs a file")
            return completion(false)
        }
        system.openFile(file) { [weak self] answer in
            if answer == .missing { self?.report("quickLookPreview", nil) }
            if answer == .failed { HostLog.write("error: quickLookPreview: the file is not there, or the system opens no file of this kind") }
            completion(answer == .done)
        }
    }

    public func presentMediaPicker(_ request: MediaPickerRequest, completion: @escaping @MainActor (PickedMedia?) -> Void) {
        presentMediaBatch(request) { completion($0?.first) }
    }

    public func presentMediaBatch(_ request: MediaPickerRequest, completion: @escaping @MainActor ([PickedMedia]?) -> Void) {
        guard !sessionEnded else { return }
        let answer = system.pickMedia(request) { [weak self] media in
            // The scene that asked is gone after a hot restart.
            if self?.sessionEnded == false { completion(media) }
        }
        if answer == .missing { report("photosPicker", nil) }
        if answer == .failed { HostLog.write("error: the system shows no picker for photos") }
        if answer != .done { completion(nil) }
    }

    /// Only text goes to other apps.
    public func writeToPasteboard(_ items: [Any]) {
        guard !sessionEnded else { return }
        let texts = items.compactMap { item -> String? in
            switch item {
            case let text as String: text
            case let url as URL: url.absoluteString
            case let text as AttributedString: String(text.characters)
            case let text as NSAttributedString: text.string
            default: nil
            }
        }
        if texts.count < items.count { report("pasteboard, write anything but text", nil) }
        if texts.isEmpty, !items.isEmpty { return }
        switch system.writeText(items.isEmpty ? nil : texts.joined(separator: "\n")) {
        case .missing: report("pasteboard, write", nil)
        case .failed: HostLog.write("error: the system did not take the text for the pasteboard")
        case .done: break
        }
    }

    public func readPasteboardString() -> String? {
        guard !sessionEnded else { return nil }
        let (answer, text) = system.readText()
        if answer == .missing { report("pasteboard, read", nil) }
        return answer == .done ? text : nil
    }

    public func readPasteboard() -> [NSItemProvider] { readPasteboardString().map { [NSItemProvider(object: $0 as NSString)] } ?? [] }

    public func performHapticFeedback(_ feedback: SensoryFeedback) {
        if feedback.intensity != 1 {
            #if os(Android)
            if feedback.intensity == 0 { return }
            if (0...1).contains(feedback.intensity) {
                let kind = DartService.Haptic(feedback, hasNotifications: true)
                let pulse = [kind == .light ? "10" : kind == .heavy ? "30" : "18", String(max(1, Int((feedback.intensity * 255).rounded())))]
                if systemActivity("impact", options: ["pulse": pulse], completion: { _ in }) { return }
            }
            #endif
            report("sensoryFeedback: intensity", nil)
        }
        if let haptic = DartService.Haptic(feedback, hasNotifications: system.hasNotificationHaptics) { services.append(.haptic(haptic)) }
    }

    func dragOffer(_ json: String) { services.append(.dragOffer(json)) }

    func screenMessage(_ json: String, final: Bool) { services.append(.screen(json, final: final)) }

    func announce(_ text: String) { services.append(.announcement(text)) }

    /// A batch of its own, nil without any.
    func takeServices(session: Int32, frame: UInt32) -> [UInt8]? {
        guard hasServices else { return nil }
        defer { services = [] }
        var operations = ByteWriter.batchStart
        for service in services {
            operations.u8(Wire.Op.service.rawValue)
            operations.integer(Int32(0))
            service.write(to: &operations)
        }
        return operations.finishBatch(count: UInt32(services.count), session: session, frame: frame)
    }

    // MARK: Not there yet. The protocol's own versions do nothing without a word.

    public func revealFile(_ url: URL) { report("revealFile", nil) }
    public func presentFileDialog(_ request: FileDialogRequest, completion: @escaping @MainActor ([URL]?) -> Void) {
        presentFileDialog(request, onDismiss: {}, completion: completion)
    }
    public func presentFileDialog(_ request: FileDialogRequest, onDismiss: @escaping @MainActor () -> Void, completion: @escaping @MainActor ([URL]?) -> Void) {
        if documents(request, onDismiss: onDismiss, completion: completion) { return }
        report("file dialog", nil)
        onDismiss()
        completion(nil)
    }
    public func share(_ items: [Any]) { _presentShare(items) { [weak self] in if $0 == nil { self?.report("share", nil) } } }
    public var supportsImageResizing: Bool { true }
    public var supportsShapeDrawingOptions: Bool { true }
    public var supportsSymbolPaint: Bool { true }
    public var supportsTextTypography: Bool { true }
    public var supportsTextInputBorderShape: Bool { true }
    public func decodeImage(_ data: Data, scale: CGFloat) -> PlatformImage? {
        guard let file = _EncodedImage(data: data, scale: scale) else { report("image data", nil); return nil }
        return PlatformImage(object: file, size: file.size)
    }
    public func updateAccessibility(of view: AnyObject, node: RenderNode) {
        guard let properties = node.accessibility else { return }
        let view = view as! SceneNode
        var diagnostics = properties
        // Flutter uses this trait on editors for the keyboard's Search action.
        if case .textField = node.content { diagnostics.addedTraits.remove(.isSearchField) }
        // The engine uses the point when synthesizing accessible touch gestures.
        if node.actions.touch != nil {
            diagnostics.activationPoint = nil
            diagnostics.absoluteActivationPoint = nil
        }
        for part in diagnostics.unsupportedParts { report(part, node) }
        begin(.accessibility, view.id)
        operations.accessibility(properties)
        if let help = properties.help {
            begin(.help, view.id)
            operations.string(help)
        }
        if !properties.inputLabels.isEmpty || !properties.customContent.isEmpty {
            begin(.spokenDetails, view.id)
            operations.i32(properties.inputLabels.count)
            for label in properties.inputLabels { operations.string(label) }
            operations.i32(properties.customContent.count)
            for item in properties.customContent {
                operations.string(item.label)
                operations.string(item.value)
                operations.bool(item.isImportant)
            }
        }
        let hasPoints = properties.dragPoint != nil || properties.dropPoint != nil
        if hasPoints || view.hasSpokenTransferPoints {
            view.hasSpokenTransferPoints = hasPoints
            begin(.spokenTransferPoints, view.id)
            writeSpokenTransferPoint(properties.dragPoint, description: properties.dragDescription)
            writeSpokenTransferPoint(properties.dropPoint, description: properties.dropDescription)
        }
    }

    private func writeSpokenTransferPoint(_ point: UnitPoint?, description: String?) {
        guard let point, point.x.isFinite, point.y.isFinite else { operations.bool(false); return }
        operations.bool(true)
        operations.f32(point.x)
        operations.f32(point.y)
        operations.string(description ?? "")
    }

    /// The changes since the last batch, nil without any. The caller owns the bytes: nothing here can drop them (plan, rule 8).
    func takeBatch(session: Int32, frame: UInt32) -> [UInt8]? {
        for id in released.take() {
            glassTokens.remove(node: id)
            nodes[id] = nil
            shortcutNodes.remove(id)
            begin(.destroy, id)
            if nodeImages[id] != nil { _ = prepareCanvasImages([], for: id) }
        }
        for button in changedButtons {
            guard let view = button.node, let node = view.node else { continue }
            let active = node.actions.keyboardShortcut?() != nil
            guard active != shortcutNodes.contains(view.id) else { continue }
            if active { shortcutNodes.insert(view.id) } else { shortcutNodes.remove(view.id) }
            begin(.keyInterest, view.id)
            operations.bool(active)
        }
        changedButtons.removeAll()
        for name in UnsupportedNotes.shared.take() { report(name, at: nil) }
        for name in newReports {
            begin(.report, 0)
            operations.string(name)
        }
        newReports = []
        guard operationCount > 0 else { return nil }
        defer {
            operations = .batchStart
            operationCount = 0
        }
        return operations.finishBatch(count: operationCount, session: session, frame: frame)
    }

    // MARK: Sizes

    let measurer: TextMeasuring
    private var sizes: [TextKey: Sizes] = [:]
    /// Everything outside of the text that changes its layout. Setting it forgets the sizes.
    var textEnvironment = TextEnvironment() {
        didSet { if textEnvironment != oldValue { sizes.removeAll(keepingCapacity: true) } }
    }

    /// All that changes the layout counts, but a hash of the main parts is enough to find it.
    private struct TextKey: Hashable {
        var text: ResolvedText
        init(_ text: ResolvedText) {
            self.text = text._withoutRendererMetadata()
            // Reserved lines are applied to the measured height in Swift.
            // Neither they nor the foreground are part of paragraph sizing.
            self.text.minimumLines = nil
            self.text.color = Color.Resolved(red: 0, green: 0, blue: 0)
        }
        func hash(into hasher: inout Hasher) {
            hasher.combine(text.string)
            hasher.combine(text.font.size)
        }
    }

    /// The known sizes of one text.
    private final class Sizes {
        /// Without a limit of the width.
        var ideal: TextSize?
        var limited: [(width: CGFloat, size: TextSize)] = []
        var layouts: [(size: CGSize, layout: TextLayoutMeasurement)] = []
    }

    private func sizes(of text: ResolvedText) -> Sizes {
        let key = TextKey(text)
        if let known = sizes[key] { return known }
        if sizes.count >= 8192 { sizes.removeAll(keepingCapacity: true) }
        let new = Sizes()
        sizes[key] = new
        return new
    }

    /// Nil: Dart failed. That is counted and not remembered.
    private func ideal(_ text: ResolvedText) -> TextSize? { ideal(text, sizes(of: text)) }

    private func ideal(_ text: ResolvedText, _ known: Sizes) -> TextSize? {
        if let ideal = known.ideal { return ideal }
        // Without a width only a line break makes a second line, so a limit has nothing to cut.
        if text.lineLimit != nil, text.runs.isEmpty, !text.string.contains(where: \.isNewline) {
            var unlimited = text
            unlimited.lineLimit = nil
            known.ideal = ideal(unlimited)
        } else {
            known.ideal = measure(text, width: -1)
        }
        return known.ideal
    }

    /// Layouts ask for one text with many widths. All that are at least as wide as the text without a limit have that text's size.
    private func size(_ text: ResolvedText, width: CGFloat?) -> TextSize {
        guard let proposed = width, proposed.isFinite else { return ideal(text) ?? TextSize() }
        let width = max(0, proposed)
        let known = sizes(of: text)
        // With negative tracking the start of a line can be wider than the whole line, so it can still break.
        if text.tracking >= 0 && !text.runs.contains(where: { $0.tracking < 0 }) {
            guard let ideal = ideal(text, known) else { return TextSize() }
            // SwiftUI too gives a text its line from its own width on. Dart paints it with half a point more, so it does not break there.
            if width >= ideal.width - 0.01 { return ideal }
        }
        if let size = known.limited.first(where: { $0.width == width })?.size { return size }
        guard let size = measure(text, width: width) else { return TextSize() }
        if known.limited.count >= 16 { known.limited.removeFirst() }
        known.limited.append((width, size))
        return size
    }

    private func measure(_ text: ResolvedText, width: CGFloat) -> TextSize? {
        var writer = ByteWriter()
        writer.text(text)
        return measurer.measure(writer.bytes, width: width)
    }

    private func toPixel(_ value: CGFloat) -> CGFloat {
        let ratio = textEnvironment.pixelRatio
        return (value * ratio - 0.001).rounded(.up) / ratio
    }

    public func measureText(_ text: ResolvedText, proposal: ProposedViewSize) -> CGSize {
        let measured = size(text, width: proposal.width)
        var height = measured.height
        if text.font.name != nil {
            height = max(height, CGFloat(text.minimumLines ?? 1) * measured.lineHeight)
        } else if let minimum = text.minimumLines, minimum > 1, measured.lineHeight > 0, let line = textLineMetrics(text) {
            height = max(height, line.height + CGFloat(minimum - 1) * line.pitch)
        }
        return CGSize(width: toPixel(measured.width), height: toPixel(height))
    }

    public func unroundedTextWidth(_ text: ResolvedText) -> CGFloat { size(text, width: nil).width }
    public func textLayout(_ text: ResolvedText, size: CGSize) -> TextLayoutMeasurement? {
        let count = text.string.utf16.count
        guard count <= LayoutMeasurePacket.maximumCodeUnits else { return nil }
        let known = sizes(of: text)
        if let cached = known.layouts.first(where: { $0.size == size }) { return cached.layout }
        let capacity = LayoutMeasurePacket.capacity(codeUnits: count)
        var request = ByteWriter()
        request.f32(size.width)
        request.f32(size.height)
        request.f32(textEnvironment.pixelRatio)
        request.i32(capacity)
        request.text(text)
        guard let layout = measurer.layout(request.bytes, capacity: capacity) else { return nil }
        if known.layouts.count >= 4 { known.layouts.removeFirst() }
        known.layouts.append((size, layout))
        return layout
    }
    public var defaultTextFont: Font { .body }
    public var measuresTextInPixels: Bool { true }

    public func firstBaseline(of text: ResolvedText) -> CGFloat {
        let baseline = size(text, width: nil).firstBaseline
        guard text.font.name == nil else { return baseline }
        let scale = textEnvironment.pixelRatio
        return (baseline * scale).rounded() / scale
    }

    public func textBaselines(_ text: ResolvedText, width: CGFloat) -> (first: CGFloat, last: CGFloat)? {
        let measured = size(text, width: width)
        guard let last = measured.lastBaseline else { return nil }
        let scale = textEnvironment.pixelRatio
        let first = (measured.firstBaseline * scale).rounded() / scale
        return (first, first + toPixel(last - measured.firstBaseline))
    }

    public func textLineMetrics(_ text: ResolvedText) -> (height: CGFloat, pitch: CGFloat)? {
        guard text.font.name == nil else { return nil }
        var line = text
        line.lineLimit = 1
        line.minimumLines = nil
        let measured = size(line, width: nil)
        guard measured.lineHeight > 0 else { return nil }
        return (measured.height, measured.lineHeight)
    }

    public func imageBaseline(_ image: ResolvedImage) -> CGFloat? {
        image.symbolMetrics?.baseline
    }

    public func imageSize(_ image: ResolvedImage) -> CGSize {
        switch image.source {
        case .system:
            if let metrics = image.symbolMetrics { return metrics.box }
            let side = image.symbolSize.rounded()
            return CGSize(width: side, height: side)
        case .named(let name): return images[name]?.size ?? CGSize(width: image.pointSize, height: image.pointSize)
        case .platform(let platform): return platform.size
        }
    }

    /// As on iOS: tinted text without a bezel.
    public var automaticButtonStyle: ButtonStyleKind { .borderless }
    /// As on iOS: the button style decides how a disabled label looks.
    public var dimsDisabledContent: Bool { false }
    public var usesHairlineDividers: Bool { true }
    public var labelColors: LabelColors { .iOS }
    public var drawsAppleCorners: Bool { true }

    public func controlMetrics(_ control: ControlKind) -> ControlMetrics {
        switch control {
        case .button(let style):
            switch style {
            case .plain, .borderless, .link: return ControlMetrics()
            default: return ControlMetrics(contentInsets: EdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 12))
            }
        case .checkbox: return ControlMetrics(minSize: CGSize(width: 22, height: 22))
        case .switch: return ControlMetrics(minSize: CGSize(width: 51, height: 31))
        case .textField(let style):
            if style == .squareBorder {
                return ControlMetrics(contentInsets: EdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6),
                                      minSize: CGSize(width: 0, height: 24), idealWidth: 96)
            }
            return ControlMetrics(contentInsets: style == .plain ? EdgeInsets() : EdgeInsets(top: 7, leading: 7, bottom: 7, trailing: 7), idealWidth: 120)
        case .slider: return ControlMetrics(minSize: CGSize(width: 0, height: 31))
        case .datePicker: return ControlMetrics(minSize: CGSize(width: 110, height: 34))
        }
    }
}

/// Unrounded bridge values. For system fonts lineHeight is the distance between
/// baselines, which can be greater than the height of a single line.
struct TextSize {
    var width: CGFloat = 0, height: CGFloat = 0, firstBaseline: CGFloat = 0, lineHeight: CGFloat = 0
    var lastBaseline: CGFloat?
}

struct TextEnvironment: Hashable {
    var pixelRatio: CGFloat = 1
    var locale = ""
    var dynamicTypeSize = DynamicTypeSize.large
    var isRightToLeft = false
    /// Goes up when Flutter has loaded another font.
    var fontGeneration = 0
}

@MainActor
protocol TextMeasuring: AnyObject {
    /// `width` < 0: unbounded. Nil: it failed.
    func measure(_ text: [UInt8], width: CGFloat) -> TextSize?
    func layout(_ text: [UInt8], capacity: Int) -> TextLayoutMeasurement?
}

extension TextMeasuring {
    func layout(_ text: [UInt8], capacity: Int) -> TextLayoutMeasurement? { nil }
}

/// Standard style sizes and the baseline distances of two-line text on iOS 27.3.
enum TypeScale {
    static func metrics(_ style: Font.TextStyle) -> (size: CGFloat, weight: Font.Weight, pitch: CGFloat) {
        switch style {
        case .largeTitle: (34, .regular, 41)
        case .title: (28, .regular, 34)
        case .title2: (22, .regular, 28)
        case .title3: (20, .regular, 25)
        case .headline: (17, .semibold, 22)
        case .subheadline: (15, .regular, 20)
        case .body: (17, .regular, 22)
        case .callout: (16, .regular, 21)
        case .footnote: (13, .regular, 18)
        case .caption: (12, .regular, 16)
        case .caption2: (11, .regular, 13)
        }
    }
}
