import CHost
import Foundation
import SwiftUISymbols
import _SwiftUICore
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A node of Dart's scene. Dart is told to destroy it with the next batch after the last reference is gone.
final class SceneNode {
    let id: Int32
    weak var node: RenderNode?
    var kind: Wire.NodeKind
    var children: [Int32] = []
    /// The last `scrollTo` that Dart was told of.
    var scrollRequest = 0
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
    private let root: SceneNode
    private let released = ReleasedNodes()
    private var nodes: [Int32: WeakNode] = [:]
    private var nextID: Int32 = 1
    private var operations = ByteWriter()
    private var operationCount: UInt32 = 0
    private struct WeakNode { weak var node: SceneNode? }
    /// Whether they have a shortcut can be asked only after the update.
    private var newButtons: [WeakNode] = []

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

    /// Dart sends none of them.
    public func usesHostEvent(_ name: String, path: ViewPath) { report(name, at: "\(path)") }

    /// What the root says to its window, or to the bars of one. Nothing here shows it.
    func reportWindow(of graph: ViewGraph) {
        if graph.navigationTitle != nil { report("navigationTitle", nil) }
        if graph.navigationSubtitle != nil { report("navigationSubtitle", nil) }
        for item in graph.windowToolbar.items { report(item.id == "navigation.back" ? "back button" : item.search != nil ? "searchable" : "toolbar", nil) }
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
        Font.platformStyleMetrics = { TypeScale.metrics($0) }
        #if !canImport(Accessibility)
        AccessibilityNotification.poster = { _ in UnsupportedNotes.shared.add("AccessibilityNotification") }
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
        nodes[view.id] = WeakNode(node: view)
        for name in node.actions.neverSent { report(name, node) }
        if node.actions.keyboardShortcut != nil { newButtons.append(WeakNode(node: view)) }
        begin(.create, view.id)
        writeContent(of: view, node: node)
        setFrame(of: view, node: node)
        if !node.presentation.isIdentity { setPresentation(of: view, node: node) }
        return view
    }

    public func updateContent(of view: AnyObject, node: RenderNode) {
        let view = view as! SceneNode
        view.kind = kind(of: node)
        writeContent(of: view, node: node)
    }

    private func kind(of node: RenderNode) -> Wire.NodeKind {
        switch node.content {
        case .empty, .effect(.group): .container
        case .text: .text
        case .color: .color
        case .textField: .textField
        case .button: .button
        case .shape: .shape
        case .image(let image): picture(of: image).kind
        case .scrollView: .scroll
        case .effect(.opacity): .opacity
        case .effect(.clip): .clip
        case .effect(.contentShape(let path)) where path.isEmpty: .untouchable
        // Without a tap it is for other gestures, which come later. A button of the app around it still gets the tap.
        case .effect(.tapTarget): node.actions.primary == nil ? .container : .button
        default: .unsupported
        }
    }

    private enum Picture {
        case symbol(SymbolGlyph, isExact: Bool), asset(String, CatalogImage)
        /// With the name for the report.
        case missing(String)

        var kind: Wire.NodeKind {
            switch self {
            case .symbol: .symbol
            case .asset: .image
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
        case .platform:
            return .missing("image data")
        }
    }

    private func writeContent(of view: SceneNode, node: RenderNode) {
        begin(.content, view.id)
        operations.u8(view.kind.rawValue)
        switch node.content {
        case .text(let text):
            for part in text.unsupportedParts { report("Text: \(part)", node) }
            operations.text(text)
        case .color(let color):
            operations.color(color)
        case .textField(let field):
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
            operations.bool(field.isMultiline || field.wraps)
            operations.bool(field.wantsFocus)
        case .button(let button):
            for part in button.unsupportedParts { report("Button: \(part)", node) }
            operations.u8((button.isEnabled ? Wire.ButtonFlags.enabled : 0) | Wire.ButtonFlags.dims)
        case .effect(.tapTarget):
            if node.actions.primary == nil { report("gesture", node) } else { operations.u8(Wire.ButtonFlags.enabled | (node.actions.pressed == nil ? 0 : Wire.ButtonFlags.hearsPress)) }
        case .shape(let shape):
            if shape.shadow != nil { report("Shape: shadow", node) }
            operations.shape(shape)
        case .image(let image):
            for part in image.unsupportedParts { report("Image: \(part)", node) }
            switch picture(of: image) {
            case .symbol(let glyph, let isExact):
                if !isExact, case .system(let name) = image.source { report("image \(name), a simpler one is shown", node) }
                operations.symbol(glyph, of: image)
            case .asset(let name, let asset):
                if asset.isTemplate, image.tint == nil { report("Image: template intent of the asset catalog", node) }
                operations.string(name)
                operations.bool(image.tint != nil)
                if let tint = image.tint { operations.color(tint) }
            case .missing(let name):
                report(name, node)
                operations.string(name)
            }
        case .scrollView(let scroll):
            for part in scroll.unsupportedParts { report("ScrollView: \(part)", node) }
            if scroll.scrollRequestID != view.scrollRequest, node.contentAnimation != nil { report("scrollTo: its animation", node) }
            view.scrollRequest = scroll.scrollRequestID
            operations.scroll(scroll)
        case .effect(.opacity(let opacity)):
            operations.f32(CGFloat(opacity))
        case .effect(.clip(let path)):
            operations.path(path)
        case .empty, .effect(.group):
            break
        case .effect(.contentShape(let path)) where path.isEmpty:
            break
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

    /// The case's name, without its values.
    private static func name(of content: RenderContent) -> String {
        let mirror = Mirror(reflecting: content)
        guard let child = mirror.children.first, let label = child.label else { return "\(content)" }
        if label == "effect" { return "effect " + (Mirror(reflecting: child.value).children.first?.label ?? "\(child.value)") }
        return label
    }

    public func setFrame(of view: AnyObject, node: RenderNode) {
        begin(.frame, (view as! SceneNode).id)
        for value in [node.frame.minX, node.frame.minY, node.frame.width, node.frame.height] { operations.f32(value) }
    }

    public func setChildren(of view: AnyObject, node: RenderNode, to children: [AnyObject]) {
        let view = view as! SceneNode, ids = children.map { ($0 as! SceneNode).id }
        guard ids != view.children else { return }
        view.children = ids
        begin(.children, view.id)
        operations.i32(ids.count)
        for id in ids { operations.integer(id) }
    }

    public func setPresentation(of view: AnyObject, node: RenderNode) {
        let p = node.presentation
        begin(.presentation, (view as! SceneNode).id)
        for value in [CGFloat(p.opacity), p.scale.width, p.scale.height, p.anchor.x, p.anchor.y, p.offset.width, p.offset.height, CGFloat(p.rotationDegrees)] {
            operations.f32(value)
        }
    }

    // MARK: Not there yet. The protocol's own versions do nothing without a word.

    public func openURL(_ url: URL) { report("openURL", nil) }
    public func revealFile(_ url: URL) { report("revealFile", nil) }
    public func presentFileDialog(_ request: FileDialogRequest, completion: @escaping @MainActor ([URL]?) -> Void) {
        report("file dialog", nil)
        completion(nil)
    }
    public func share(_ items: [Any]) { report("share", nil) }
    public func writeToPasteboard(_ items: [Any]) { report("pasteboard, write", nil) }
    public func readPasteboard() -> [NSItemProvider] { report("pasteboard, read", nil); return [] }
    public func readPasteboardString() -> String? { report("pasteboard, read", nil); return nil }
    public func performHapticFeedback(_ feedback: SensoryFeedback) { report("sensoryFeedback", nil) }
    public func decodeImage(_ data: Data, scale: CGFloat) -> PlatformImage? { report("image data", nil); return nil }
    public func updateAccessibility(of view: AnyObject, node: RenderNode) {
        guard let properties = node.accessibility else { return }
        for part in properties.unsupportedParts { report(part, node) }
        begin(.accessibility, (view as! SceneNode).id)
        operations.accessibility(properties)
    }

    /// The changes since the last batch, nil without any. The caller owns the bytes: nothing here can drop them (plan, rule 8).
    func takeBatch(session: Int32, frame: UInt32) -> [UInt8]? {
        for id in released.take() {
            nodes[id] = nil
            begin(.destroy, id)
        }
        for name in UnsupportedNotes.shared.take() { report(name, at: nil) }
        for button in newButtons { if let node = button.node?.node, node.actions.keyboardShortcut?() != nil { report("keyboardShortcut", node) } }
        newButtons = []
        for name in newReports {
            begin(.report, 0)
            operations.string(name)
        }
        newReports = []
        guard operationCount > 0 else { return nil }
        var batch = ByteWriter()
        batch.integer(Wire.magic)
        batch.integer(Wire.major)
        batch.integer(Wire.minor)
        batch.integer(session)
        batch.integer(frame)
        batch.integer(UInt32(Wire.headerLength + operations.count))
        batch.integer(operationCount)
        let bytes = batch.bytes + operations.bytes
        operations.removeAll()
        operationCount = 0
        return bytes
    }

    // MARK: Sizes

    private let measurer: TextMeasuring
    private var sizes: [TextKey: Sizes] = [:]
    /// Everything outside of the text that changes its layout. Setting it forgets the sizes.
    var textEnvironment = TextEnvironment() {
        didSet { if textEnvironment != oldValue { sizes.removeAll(keepingCapacity: true) } }
    }

    /// All that changes the layout counts, but a hash of the main parts is enough to find it.
    private struct TextKey: Hashable {
        var text: ResolvedText
        init(_ text: ResolvedText) {
            self.text = text
            // The colour does not change the layout.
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
        guard let width, width.isFinite else { return ideal(text) ?? TextSize() }
        let known = sizes(of: text)
        // With negative tracking the start of a line can be wider than the whole line, so it can still break.
        if text.tracking >= 0 {
            guard let ideal = ideal(text, known) else { return TextSize() }
            // SwiftUI too gives a text its line from its own width on. Dart paints it with half a point more, so it does not break there.
            if width >= ideal.width - 0.01 { return ideal }
        }
        if let size = known.limited.first(where: { $0.width == width })?.size { return size }
        guard let size = measure(text, width: max(0, width)) else { return TextSize() }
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
        let height = max(measured.height, CGFloat(text.minimumLines ?? 1) * measured.lineHeight)
        return CGSize(width: toPixel(measured.width), height: toPixel(height))
    }

    public func unroundedTextWidth(_ text: ResolvedText) -> CGFloat { size(text, width: nil).width }
    public func firstBaseline(of text: ResolvedText) -> CGFloat { size(text, width: nil).firstBaseline }

    public func imageSize(_ image: ResolvedImage) -> CGSize {
        switch image.source {
        case .system:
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
            return ControlMetrics(contentInsets: style == .plain ? EdgeInsets() : EdgeInsets(top: 7, leading: 7, bottom: 7, trailing: 7), idealWidth: 120)
        case .slider: return ControlMetrics(minSize: CGSize(width: 0, height: 31))
        case .datePicker: return ControlMetrics(minSize: CGSize(width: 110, height: 34))
        }
    }
}

struct TextSize {
    var width: CGFloat = 0, height: CGFloat = 0, firstBaseline: CGFloat = 0, lineHeight: CGFloat = 0
}

struct TextEnvironment: Hashable {
    var pixelRatio: CGFloat = 1
    var locale = ""
    var isRightToLeft = false
    /// Goes up when Flutter has loaded another font.
    var fontGeneration = 0
}

@MainActor
protocol TextMeasuring: AnyObject {
    /// `width` < 0: unbounded. Nil: it failed.
    func measure(_ text: [UInt8], width: CGFloat) -> TextSize?
}

/// Sizes of the text styles on iOS at the default text size, as Apple's Human Interface Guidelines list them.
enum TypeScale {
    static func metrics(_ style: Font.TextStyle) -> (size: CGFloat, weight: Font.Weight) {
        switch style {
        case .largeTitle: (34, .regular)
        case .title: (28, .regular)
        case .title2: (22, .regular)
        case .title3: (20, .regular)
        case .headline: (17, .semibold)
        case .subheadline: (15, .regular)
        case .body: (17, .regular)
        case .callout: (16, .regular)
        case .footnote: (13, .regular)
        case .caption: (12, .regular)
        case .caption2: (11, .regular)
        }
    }
}
