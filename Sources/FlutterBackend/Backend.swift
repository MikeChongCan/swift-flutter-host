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
    private var scheme: ColorScheme?
    /// Shortcut closures read the current environment after the graph has settled.
    private var changedButtons: [WeakNode] = []
    private var shortcutNodes: Set<Int32> = []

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
        if name != "onOpenURL" && name != "refreshable" { report(name, at: "\(path)") }
    }

    /// Send the window preference and report bars that the scene did not consume.
    func reportWindow(of graph: ViewGraph) {
        let preferred = graph.windowConfiguration.preferredColorScheme
        if scheme != preferred {
            scheme = preferred
            begin(.scheme, 0)
            operations.u8(preferred.map { $0 == .dark ? 2 : 1 } ?? 0)
        }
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
                    if let self { self.announce(text) } else { HostLog.write("error: an announcement after the end of its session is lost") }
                }
                if Thread.isMainThread { MainActor.assumeIsolated(announce) } else { DispatchQueue.main.async(execute: announce) }
            case .layoutChanged: UnsupportedNotes.shared.add("AccessibilityNotification.LayoutChanged")
            case .screenChanged: UnsupportedNotes.shared.add("AccessibilityNotification.ScreenChanged")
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
        nodes[view.id] = WeakNode(node: view)
        for name in node.actions.neverSent { report(name, node) }
        begin(.create, view.id)
        if node.actions.keyPress != nil {
            begin(.keyInterest, view.id)
            operations.bool(true)
        }
        if node.actions.keyboardShortcut != nil { changedButtons.append(WeakNode(node: view)) }
        writeContent(of: view, node: node)
        setFrame(of: view, node: node)
        if !node.presentation.isIdentity { setPresentation(of: view, node: node) }
        return view
    }

    public func updateContent(of view: AnyObject, node: RenderNode) {
        let view = view as! SceneNode
        view.kind = kind(of: node)
        if node.actions.keyboardShortcut != nil { changedButtons.append(WeakNode(node: view)) }
        writeContent(of: view, node: node)
    }

    private func kind(of node: RenderNode) -> Wire.NodeKind {
        if node.actions.sheetDrag != nil { return .sheet }
        if node.actions.listGesture != nil || node.actions.secondaryClick != nil { return .gesture }
        if node.actions.touch != nil && node.content == .effect(.tapTarget) { return .touch }
        if node.actions.isSliderDrag && node.content == .effect(.tapTarget) { return .gesture }
        return switch node.content {
        case .empty, .effect(.group), .effect(.focusable): .container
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
        case .effect(.contentShape): .contentShape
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
        if view.kind == .sheet {
            operations.f32(node.actions.sheetDrag?.expansion ?? 0)
            return
        }
        if view.kind == .touch, let touch = node.actions.touch?() {
            let priority: UInt8 = touch.priority == .high ? 1 : touch.priority == .simultaneous ? 2 : 0
            operations.u8(priority | (touch.pinch ? 4 : 0) | (touch.taps > 0 ? 8 : 0) | (touch.waitsForMoreTaps ? 16 : 0))
            operations.f32(touch.drag ?? -1)
            operations.f32(touch.hold ?? -1)
            operations.f32(touch.tolerance)
            if touch.drag == nil && touch.hold == nil && touch.taps == 0 && !touch.pinch { report("gesture", node) }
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
            if field.submitLabel != nil || field.keyboardScheme != nil {
                begin(.fieldOptions, view.id)
                operations.u8(field.submitLabel?.rawValue ?? 0)
                operations.bool(field.keyboardScheme == .dark)
            }
            if let label = field.submitLabel {
                switch label {
                case .join, .route, .continue: report("submitLabel: \(label)", node)
                default: break
                }
                if field.isMultiline || field.wraps { report("submitLabel: multiline", node) }
            }
        case .effect(.focusable(let wanted, let ring)):
            begin(.focusable, view.id)
            operations.bool(wanted)
            if ring { report("focusable: focus ring", node) }
        case .button(let button):
            for part in button.unsupportedParts { report("Button: \(part)", node) }
            var flags: UInt8 = (button.isEnabled ? Wire.ButtonFlags.enabled : 0) | Wire.ButtonFlags.dims
            if button.style == .plain {
                flags |= Wire.ButtonFlags.dimsPlain
            } else if button.colorScheme == .dark {
                flags |= Wire.ButtonFlags.dimsDark
            }
            operations.u8(flags)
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

    // MARK: Services

    var system = SystemServices.native
    /// Not in a batch yet: they are asked for between the steps, and go to Dart with the answer to the call that is running.
    private var services: [DartService] = []
    var hasServices: Bool { !services.isEmpty }

    public func openURL(_ url: URL) { openURL(url) { _ in } }

    public func openURL(_ url: URL, completion: @escaping @MainActor (Bool) -> Void) {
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
        let answer = system.pickMedia(request) { [weak self] media in
            // The scene that asked is gone after a hot restart.
            if self != nil { completion(media) }
        }
        if answer == .missing { report("photosPicker", nil) }
        if answer == .failed { HostLog.write("error: the system shows no picker for photos") }
        if answer != .done { completion(nil) }
    }

    /// Only text goes to other apps.
    public func writeToPasteboard(_ items: [Any]) {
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
        let (answer, text) = system.readText()
        if answer == .missing { report("pasteboard, read", nil) }
        return answer == .done ? text : nil
    }

    public func readPasteboard() -> [NSItemProvider] { readPasteboardString().map { [NSItemProvider(object: $0 as NSString)] } ?? [] }

    public func performHapticFeedback(_ feedback: SensoryFeedback) {
        if feedback.intensity != 1 { report("sensoryFeedback: intensity", nil) }
        if let haptic = DartService.Haptic(feedback, hasNotifications: system.hasNotificationHaptics) { services.append(.haptic(haptic)) }
    }

    func announce(_ text: String) { services.append(.announcement(text)) }

    /// A batch of its own, nil without any.
    func takeServices(session: Int32, frame: UInt32) -> [UInt8]? {
        guard hasServices else { return nil }
        defer { services = [] }
        var operations = ByteWriter()
        for service in services {
            operations.u8(Wire.Op.service.rawValue)
            operations.integer(Int32(0))
            service.write(to: &operations)
        }
        return Self.batch(operations, count: UInt32(services.count), session: session, frame: frame)
    }

    // MARK: Not there yet. The protocol's own versions do nothing without a word.

    public func revealFile(_ url: URL) { report("revealFile", nil) }
    public func presentFileDialog(_ request: FileDialogRequest, completion: @escaping @MainActor ([URL]?) -> Void) {
        report("file dialog", nil)
        completion(nil)
    }
    public func share(_ items: [Any]) { report("share", nil) }
    public func decodeImage(_ data: Data, scale: CGFloat) -> PlatformImage? { report("image data", nil); return nil }
    public func updateAccessibility(of view: AnyObject, node: RenderNode) {
        guard let properties = node.accessibility else { return }
        var diagnostics = properties
        // Flutter uses this trait on editors for the keyboard's Search action.
        if case .textField = node.content { diagnostics.addedTraits.remove(.isSearchField) }
        for part in diagnostics.unsupportedParts { report(part, node) }
        begin(.accessibility, (view as! SceneNode).id)
        operations.accessibility(properties)
        if !properties.inputLabels.isEmpty || !properties.customContent.isEmpty {
            begin(.spokenDetails, (view as! SceneNode).id)
            operations.i32(properties.inputLabels.count)
            for label in properties.inputLabels { operations.string(label) }
            operations.i32(properties.customContent.count)
            for item in properties.customContent {
                operations.string(item.label)
                operations.string(item.value)
                operations.bool(item.isImportant)
            }
        }
    }

    /// The changes since the last batch, nil without any. The caller owns the bytes: nothing here can drop them (plan, rule 8).
    func takeBatch(session: Int32, frame: UInt32) -> [UInt8]? {
        for id in released.take() {
            nodes[id] = nil
            shortcutNodes.remove(id)
            begin(.destroy, id)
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
            operations.removeAll()
            operationCount = 0
        }
        return Self.batch(operations, count: operationCount, session: session, frame: frame)
    }

    private static func batch(_ operations: ByteWriter, count: UInt32, session: Int32, frame: UInt32) -> [UInt8] {
        var batch = ByteWriter()
        batch.integer(Wire.magic)
        batch.integer(Wire.major)
        batch.integer(Wire.minor)
        batch.integer(session)
        batch.integer(frame)
        batch.integer(UInt32(Wire.headerLength + operations.count))
        batch.integer(count)
        return batch.bytes + operations.bytes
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
        var height = measured.height
        if text.font.name != nil {
            height = max(height, CGFloat(text.minimumLines ?? 1) * measured.lineHeight)
        } else if let minimum = text.minimumLines, minimum > 1, measured.lineHeight > 0, let line = textLineMetrics(text) {
            height = max(height, line.height + CGFloat(minimum - 1) * line.pitch)
        }
        return CGSize(width: toPixel(measured.width), height: toPixel(height))
    }

    public func unroundedTextWidth(_ text: ResolvedText) -> CGFloat { size(text, width: nil).width }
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
    var isRightToLeft = false
    /// Goes up when Flutter has loaded another font.
    var fontGeneration = 0
}

@MainActor
protocol TextMeasuring: AnyObject {
    /// `width` < 0: unbounded. Nil: it failed.
    func measure(_ text: [UInt8], width: CGFloat) -> TextSize?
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
