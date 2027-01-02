import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

extension Text: View {
    public var body: Never { primitiveBody(Self.self) }

    public static func _makeView(view: _GraphValue<Text>, inputs: _ViewInputs) -> _ViewOutputs {
        let inputs = inputs.with(path: "Text")
        let environment = inputs.environment
        let path = inputs.path
        let backend = inputs.host.renderer.backend
        let supportsCustomPaint = backend.supportsCompositing
        let supportsSelection = backend.supportsTextSelection
        var clock: LiveTextClock?
        let subgraph = inputs.subgraph
        let resolved = Attribute<ResolvedText>(inputs.subgraph, isEqual: { $0 == $1 }) { [weak subgraph] in
            let env = environment.value
            let source = view.attribute.value
            if clock == nil, source.isTimeDependent, let subgraph {
                let timer = LiveTextClock()
                clock = timer
                subgraph.onDestroy { timer.invalidate() }
            }
            let date = subgraph.flatMap { clock?.read(source, locale: env.locale, subgraph: $0) }
            let text = source.resolve(in: env, at: date)
            if !supportsCustomPaint, text.customPaint != nil || text.runs.contains(where: { $0.customPaint != nil }) {
                UnsupportedNotes.shared.add("Text: mesh, shader and image paint require the Flutter renderer")
            }
            if !backend.supportsTextTypography {
                let typography = env._textTypography
                if text.typesettingLocale != nil || text.runs.contains(where: { $0.typesettingLocale != nil }) {
                    backend.reportUnsupported("typesettingLanguage", path: path)
                }
                if typography.direction != .default { backend.reportUnsupported("writingDirection", path: path) }
                if typography.alignment == .writingDirectionBased { backend.reportUnsupported("multilineTextAlignment(strategy:)", path: path) }
                if text.font.nominalSize != nil || text.runs.contains(where: { $0.font.nominalSize != nil }) {
                    backend.reportUnsupported("textScale: original line metrics", path: path)
                }
            }
            return text
        }
        resolved.setLabel("resolved \(inputs.path)")
        var actions = RenderActions()
        actions.openURL = { url in AnyAttribute.withoutDependencies { environment.value.openURL(url) } }
        let geometry = inputs.geometry, services = inputs.services
        let fontGeneration = inputs.host.fontGeneration
        inputs.makeLeafPlatformNode(actions: actions) {
            var text = resolved.value
            let env = environment.value
            if env.isTextSelectable && !text.isRedacted {
                text.isSelectable = supportsSelection
                if !supportsSelection { backend.reportUnsupported("textSelection", path: path) }
            }
            guard let renderer = env.textRenderer, !text.isRedacted else { return .text(text) }
            let size = geometry.value.size
            guard size.width > 0, size.height > 0 else { return .text(text) }
            _ = fontGeneration.value
            guard let measurement = services.textLayout(text, size: size) else {
                backend.reportUnsupported("textRenderer: layout measurements are unavailable", path: path)
                return .text(text)
            }
            let layout = Text.Layout(text: text, size: size, measurements: measurement)
            let recorder = DrawingRecorder(size: size, services: services)
            var context = GraphicsContext(recorder: recorder, environment: env)
            renderer.draw(layout, &context)
            text.rendererDrawing = TextRendererDrawing(commands: recorder.commands, padding: renderer.padding.physical(env.layoutDirection))
            return .text(text)
        }

        // A new computer is created when the resolved text changes, but `isEquivalent` compares only
        // the layout-relevant part: a color change never invalidates the parent's layout.
        let tracer = inputs.tracer
        let layout = inputs.makeLayoutAttribute {
            TextLayoutComputer(text: resolved.value, services: services, fontGeneration: fontGeneration.value,
                               scale: services.measuresTextInPixels ? environment.value.displayScale : nil,
                               renderer: environment.value.textRenderer, path: path, tracer: tracer)
        }
        return _ViewOutputs(layout: layout)
    }
}

final class TextLayoutComputer: LayoutComputer {
    let text: ResolvedText
    unowned let services: any PlatformServices

    private let fontGeneration: Int
    private let scale: CGFloat?
    private let renderer: AnyTextRenderer?

    init(text: ResolvedText, services: any PlatformServices, fontGeneration: Int = 0, scale: CGFloat?, renderer: AnyTextRenderer? = nil,
         path: ViewPath, tracer: UpdateTracer) {
        self.text = text
        self.fontGeneration = fontGeneration
        self.scale = scale
        self.services = services
        self.renderer = renderer
        super.init(path: path, tracer: tracer)
    }

    /// Natural sizes by proposed width: text measures by width alone (no backend reads the proposed
    /// height), and stacks probe each width with many heights (0, ∞, the share of each parent's
    /// probe), so one text was measured some twenty times per build.
    private var natural: [(width: CGFloat?, size: CGSize)] = []

    private lazy var ideal = services.measureText(text, proposal: .unspecified)
    private lazy var lineMetrics = services.textLineMetrics(text)
    private lazy var firstBaseline = services.firstBaseline(of: text)
    private lazy var hasInlineImages = scale != nil && text.runs.contains { $0.image != nil }

    private func naturalSize(width: CGFloat?) -> CGSize {
        guard let width, width.isFinite else { return ideal }
        // From its own width on a text is as without a limit. Negative tracking can make the start of a line wider than all of it.
        if text.tracking >= 0, text.runs.isEmpty, width >= ideal.width { return ideal }
        for entry in natural where entry.width == width { return entry.size }
        let size = services.measureText(text, proposal: ProposedViewSize(width: width, height: nil))
        if natural.count >= 8 { natural.removeFirst() }
        natural.append((width, size))
        return size
    }

    /// One line's height and line-limited sizes, by width (heights below the natural one keep
    /// as many lines as fit).
    private var lineHeights: [(width: CGFloat?, height: CGFloat)] = []
    private var limitedSizes: [(width: CGFloat?, lines: Int, size: CGSize)] = []

    private func lineHeight(width proposedWidth: CGFloat?) -> CGFloat {
        // One line is as tall at any width, unless the font shrinks to fit it.
        let width = text.minimumScaleFactor < 1 ? proposedWidth : nil
        for entry in lineHeights where entry.width == width { return entry.height }
        var line = text
        line.lineLimit = 1
        if scale != nil { line.minimumLines = nil }
        let height = services.measureText(line, proposal: ProposedViewSize(width: width, height: nil)).height
        if lineHeights.count >= 4 { lineHeights.removeFirst() }
        lineHeights.append((width, height))
        return height
    }

    private func limitedSize(width: CGFloat?, lines: Int) -> CGSize {
        for entry in limitedSizes where entry.width == width && entry.lines == lines { return entry.size }
        var limited = text
        limited.lineLimit = lines
        let size = services.measureText(limited, proposal: ProposedViewSize(width: width, height: nil))
        if limitedSizes.count >= 8 { limitedSizes.removeFirst() }
        limitedSizes.append((width, lines, size))
        return size
    }

    override func leastWidth(height: CGFloat?) -> CGFloat { 0 }

    /// SwiftUI: a text is never wider than its offer, also when a single letter does not fit (0 for 0). Less than a point is rounding.
    override func computeSize(_ proposal: ProposedViewSize) -> CGSize {
        if let renderer { return renderer.size(proposal, TextProxy { self.normalSize($0) }) }
        return normalSize(proposal)
    }

    private func normalSize(_ proposal: ProposedViewSize) -> CGSize {
        var size = sizeOfLines(proposal)
        if let width = proposal.width, width.isFinite, size.width - width >= 1 { size.width = max(0, width) }
        return size
    }

    // Only lines containing a tall image grow. A single fixed pitch cannot
    // predict how many lines fit, so check the measured prefixes.
    private func inlineLimit(width: CGFloat?, height: CGFloat, pitch: CGFloat) -> Int {
        var low = max(1, text.minimumLines ?? 1)
        var high = min(text.lineLimit ?? Int.max, 1 + Int((height + 0.01) / pitch))
        while low < high {
            let middle = low + (high - low + 1) / 2
            if limitedSize(width: width, lines: middle).height <= height + 0.01 {
                low = middle
            } else {
                high = middle - 1
            }
        }
        return low
    }

    private func sizeOfLines(_ proposal: ProposedViewSize) -> CGSize {
        var size = naturalSize(width: proposal.width)
        if text.usesProposedHeight {
            // Bound the native infinite ideal height at the layout boundary.
            size.height = proposal.height ?? 0
            return size
        }
        if let pitch = text.exactLineHeight, pitch <= 0 {
            if pitch == 0 { size.height = 0 }
            return size
        }
        // SwiftUI: text shows only as many lines as fit the proposed height (at least one).
        guard let height = proposal.height, height.isFinite, size.height > height, (text.lineLimit ?? 2) > 1 else { return size }
        if hasInlineImages, let lineMetrics {
            return limitedSize(width: proposal.width, lines: inlineLimit(width: proposal.width, height: height, pitch: lineMetrics.pitch))
        }
        let lineHeight = lineHeight(width: proposal.width)
        // A single line has no line to drop.
        guard lineHeight > 0, size.height > lineHeight + 0.5 else { return size }
        // Reserved lines (`reservesSpace`, line limit ranges) are kept even when squeezed.
        let available = height + 0.01
        let count: Int
        if let lineMetrics {
            count = 1 + Int(max(0, available - lineMetrics.height) / lineMetrics.pitch)
        } else {
            count = max(1, Int((available / lineHeight).rounded(.down)))
        }
        return limitedSize(width: proposal.width, lines: max(text.minimumLines ?? 1, count))
    }

    override var computedSpacing: ViewSpacing {
        services.textSpacing(text.font).map(ViewSpacing.text) ?? .default
    }

    override func explicitAlignment(_ key: AlignmentKey, in size: CGSize) -> CGFloat? {
        if key == HorizontalAlignment.listRowSeparatorLeading.key {
            return 0
        }
        guard key.axis == .vertical else { return nil }
        if key == VerticalAlignment.lastTextBaseline.key {
            if text.usesProposedHeight || text.exactLineHeight == 0 { return firstBaseline }
            if let pitch = text.exactLineHeight, pitch < 0 {
                // A two-line negative block collapses but keeps both baselines.
                let height = naturalSize(width: size.width).height
                return firstBaseline + (height == 0 ? pitch : height - pitch)
            }
        }
        if hasInlineImages && (key == VerticalAlignment.firstTextBaseline.key || key == VerticalAlignment.lastTextBaseline.key) {
            var visible = text
            if naturalSize(width: size.width).height > size.height + 0.01, let lineMetrics {
                visible.lineLimit = inlineLimit(width: size.width, height: size.height, pitch: lineMetrics.pitch)
            }
            if let baselines = services.textBaselines(visible, width: size.width) {
                return key == VerticalAlignment.firstTextBaseline.key ? baselines.first : baselines.last
            }
        }
        if key == VerticalAlignment.firstTextBaseline.key {
            return firstBaseline
        }
        if key == VerticalAlignment.lastTextBaseline.key {
            if let lineMetrics, let scale, scale > 0 {
                var height = size.height
                if text.minimumLines != nil {
                    // Empty reserved lines have no baseline.
                    var actual = text
                    actual.minimumLines = nil
                    height = min(height, services.measureText(actual, proposal: ProposedViewSize(width: size.width, height: nil)).height)
                }
                let intervals = max(0, ((height - lineMetrics.height) / lineMetrics.pitch).rounded())
                return firstBaseline + (intervals * lineMetrics.pitch * scale).rounded(.up) / scale
            }
            return size.height - (ideal.height - firstBaseline)
        }
        return nil
    }

    override func isEquivalent(to other: LayoutComputer) -> Bool {
        guard let other = other as? TextLayoutComputer else { return false }
        return other.fontGeneration == fontGeneration && other.scale == scale && other.text.layoutKey == text.layoutKey
            && other.renderer === renderer && (scale == nil || other.text.minimumLines == text.minimumLines)
    }
}
