import Foundation

public protocol TextAttribute: Hashable {}

struct CustomTextAttributes: Equatable, Hashable, @unchecked Sendable {
    private var values: [ObjectIdentifier: AnyHashable] = [:]

    mutating func set(_ value: CustomTextAttribute) { values[value.type] = value.value }
    subscript<A: TextAttribute>(_ type: A.Type) -> A? { values[ObjectIdentifier(type)]?.base as? A }

    func hash(into hasher: inout Hasher) { hasher.combine(values) }
}

struct CustomTextAttribute: Equatable {
    let type: ObjectIdentifier
    let value: AnyHashable
}

extension ResolvedText {
    @_spi(FlutterBackend)
    public func _withoutRendererMetadata() -> ResolvedText {
        var result = self
        result.customAttributes = CustomTextAttributes()
        result.rendererDrawing = nil
        result.spellsOutCharacters = false
        result.runs = runs.map { run in
            var run = run
            run.customAttributes = CustomTextAttributes()
            run.spellsOutCharacters = false
            return run
        }
        return result
    }
}

extension Text {
    public func customAttribute<A: TextAttribute>(_ value: A) -> Text {
        let type = ObjectIdentifier(A.self)
        guard !modifiers.contains(where: { if case .customAttribute(let a) = $0 { return a.type == type }; return false }) else { return self }
        var result = self
        result.modifiers.append(.customAttribute(CustomTextAttribute(type: type, value: AnyHashable(value))))
        return result
    }
}

/// Measures the same underlying text as an ordinary Text would under each proposal.
public struct TextProxy {
    private let size: @MainActor (ProposedViewSize) -> CGSize
    init(size: @escaping @MainActor (ProposedViewSize) -> CGSize) { self.size = size }
    @MainActor public func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize { size(proposal) }
}

public protocol TextRenderer: Animatable {
    var displayPadding: EdgeInsets { get }
    func sizeThatFits(proposal: ProposedViewSize, text: TextProxy) -> CGSize
    func draw(layout: Text.Layout, in context: inout GraphicsContext)
}

extension TextRenderer {
    public var displayPadding: EdgeInsets { EdgeInsets() }
    public func sizeThatFits(proposal: ProposedViewSize, text: TextProxy) -> CGSize { text.sizeThatFits(proposal) }
    public func draw(layout: Text.Layout, in context: inout GraphicsContext) { context.draw(layout) }
}

/// Measurements in the actual paragraph shaping and painting coordinate space.
public struct TextLayoutMeasurement: Equatable, Sendable {
    public struct Line: Equatable, Sendable {
        public let origin: CGPoint
        public let width, ascent, descent, leading: CGFloat

        public init(origin: CGPoint, width: CGFloat, ascent: CGFloat, descent: CGFloat, leading: CGFloat) {
            self.origin = origin
            self.width = width
            self.ascent = ascent
            self.descent = descent
            self.leading = leading
        }
    }

    public struct Cluster: Equatable, Sendable {
        public let line: Int
        public let range: Range<Int>
        public let bounds: CGRect
        public let direction: LayoutDirection

        public init(line: Int, range: Range<Int>, bounds: CGRect, direction: LayoutDirection) {
            self.line = line
            self.range = range
            self.bounds = bounds
            self.direction = direction
        }
    }

    public let lines: [Line]
    public let clusters: [Cluster]
    public let isTruncated: Bool

    public init(lines: [Line], clusters: [Cluster], isTruncated: Bool) {
        self.lines = lines
        self.clusters = clusters
        self.isTruncated = isTruncated
    }
}

/// A reference shared by all draw commands for the same measured paragraph.
public struct MeasuredTextParagraph: Hashable, Sendable {
    public let text: ResolvedText
    public let size: CGSize

    public func hash(into hasher: inout Hasher) {
        hasher.combine(text)
        hasher.combine(size.width)
        hasher.combine(size.height)
    }
}

public struct TextRendererDrawing: Hashable, Sendable {
    public let commands: [DrawCommand]
    public let padding: EdgeInsets

    public func hash(into hasher: inout Hasher) {
        hasher.combine(commands.count)
        hasher.combine(padding)
    }
}

extension Text {
    public struct Layout: Equatable, RandomAccessCollection {
        public struct CharacterIndex: Hashable, Comparable, Strideable, Sendable {
            fileprivate let offset: Int
            public static func < (lhs: Self, rhs: Self) -> Bool { lhs.offset < rhs.offset }
            public func distance(to other: Self) -> Int { other.offset - offset }
            public func advanced(by n: Int) -> Self { Self(offset: offset + n) }
        }

        public struct DrawingOptions: OptionSet, Sendable {
            public let rawValue: UInt8
            public init(rawValue: UInt8) { self.rawValue = rawValue }
            public static let disablesSubpixelQuantization = Self(rawValue: 1)
        }

        public struct TypographicBounds: Equatable, Sendable {
            public var origin: CGPoint
            public var width, ascent, descent, leading: CGFloat

            public init() { self.init(origin: .zero, width: 0, ascent: 0, descent: 0, leading: 0) }

            fileprivate init(origin: CGPoint, width: CGFloat, ascent: CGFloat, descent: CGFloat, leading: CGFloat) {
                self.origin = origin
                self.width = width
                self.ascent = ascent
                self.descent = descent
                self.leading = leading
            }

            public var rect: CGRect { CGRect(x: origin.x, y: origin.y - ascent, width: width, height: ascent + descent) }
        }

        public struct Line: Equatable, RandomAccessCollection {
            let paragraph: MeasuredTextParagraph
            let runs: [Run]
            public let typographicBounds: TypographicBounds
            public var origin: CGPoint { typographicBounds.origin }
            public var startIndex: Int { runs.startIndex }
            public var endIndex: Int { runs.endIndex }
            public subscript(position: Int) -> Run { runs[position] }
        }

        public struct Run: Equatable, RandomAccessCollection {
            let paragraph: MeasuredTextParagraph
            let clusters: [TextLayoutMeasurement.Cluster]
            let baseline: CGFloat
            let leading: CGFloat
            let attributes: CustomTextAttributes
            public let layoutDirection: LayoutDirection
            public var characterIndices: [CharacterIndex] { clusters.map { CharacterIndex(offset: $0.range.lowerBound) } }
            public var typographicBounds: TypographicBounds { bounds(clusters[...]) }
            public var startIndex: Int { clusters.startIndex }
            public var endIndex: Int { clusters.endIndex }
            public subscript(position: Int) -> RunSlice { self[position..<(position + 1)] }
            public subscript(bounds: Range<Int>) -> RunSlice { RunSlice(run: self, indices: bounds) }
            public subscript<A: TextAttribute>(_ type: A.Type) -> A? { attributes[type] }

            fileprivate func bounds(_ clusters: ArraySlice<TextLayoutMeasurement.Cluster>) -> TypographicBounds {
                guard let first = clusters.first else { return TypographicBounds() }
                let rect = clusters.dropFirst().reduce(first.bounds) { $0.union($1.bounds) }
                return TypographicBounds(origin: CGPoint(x: rect.minX, y: baseline), width: rect.width,
                                         ascent: Swift.max(0, baseline - rect.minY), descent: Swift.max(0, rect.maxY - baseline), leading: leading)
            }
        }

        public struct RunSlice: Equatable, RandomAccessCollection {
            public let run: Run
            let indicesRange: Range<Int>

            public init(run: Run, indices: Range<Int>) {
                precondition(run.startIndex <= indices.lowerBound && indices.upperBound <= run.endIndex)
                self.run = run
                self.indicesRange = indices
            }

            public var characterIndices: [CharacterIndex] { run.clusters[indicesRange].map { CharacterIndex(offset: $0.range.lowerBound) } }
            public var typographicBounds: TypographicBounds { run.bounds(run.clusters[indicesRange]) }
            public var startIndex: Int { indicesRange.lowerBound }
            public var endIndex: Int { indicesRange.upperBound }
            public subscript(position: Int) -> RunSlice { self[position..<(position + 1)] }
            public subscript(bounds: Range<Int>) -> RunSlice {
                precondition(startIndex <= bounds.lowerBound && bounds.upperBound <= endIndex)
                return RunSlice(run: run, indices: bounds)
            }
            public subscript<A: TextAttribute>(_ type: A.Type) -> A? { run[type] }
        }

        let paragraph: MeasuredTextParagraph
        let lines: [Line]
        public let isTruncated: Bool
        public var startIndex: Int { lines.startIndex }
        public var endIndex: Int { lines.endIndex }
        public subscript(position: Int) -> Line { lines[position] }

        init(text: ResolvedText, size: CGSize, measurements: TextLayoutMeasurement) {
            let paragraph = MeasuredTextParagraph(text: text, size: size)
            self.paragraph = paragraph
            isTruncated = measurements.isTruncated
            var end = 0
            let styles = text.effectiveRuns.map { run in
                end += run.string.utf16.count
                return (end: end, attributes: run.customAttributes)
            }
            let byLine = Dictionary(grouping: measurements.clusters, by: \.line)
            lines = measurements.lines.enumerated().map { index, line in
                let bounds = TypographicBounds(origin: line.origin, width: line.width, ascent: line.ascent, descent: line.descent, leading: line.leading)
                let clusters = byLine[index] ?? []
                var runs: [Run] = []
                var current = [TextLayoutMeasurement.Cluster]()
                var style = 0
                func flush() {
                    guard let first = current.first else { return }
                    let ordered = current.sorted { first.direction == .leftToRight ? $0.bounds.minX < $1.bounds.minX : $0.bounds.minX > $1.bounds.minX }
                    runs.append(Run(paragraph: paragraph, clusters: ordered, baseline: line.origin.y, leading: line.leading,
                                    attributes: styles[style].attributes, layoutDirection: first.direction))
                    current.removeAll(keepingCapacity: true)
                }
                for cluster in clusters {
                    var next = style
                    while next + 1 < styles.count, cluster.range.lowerBound >= styles[next].end { next += 1 }
                    if next != style || current.last?.direction != cluster.direction { flush() }
                    style = next
                    current.append(cluster)
                }
                flush()
                runs.sort { $0.typographicBounds.origin.x < $1.typographicBounds.origin.x }
                return Line(paragraph: paragraph, runs: runs, typographicBounds: bounds)
            }
        }
    }
}

final class AnyTextRenderer: @unchecked Sendable {
    let draw: @MainActor (Text.Layout, inout GraphicsContext) -> Void
    let size: @MainActor (ProposedViewSize, TextProxy) -> CGSize
    let padding: EdgeInsets

    @MainActor init<R: TextRenderer>(_ renderer: R) {
        draw = renderer.draw
        size = renderer.sizeThatFits
        padding = renderer.displayPadding
    }
}

extension GraphicsContext {
    public func draw(_ layout: Text.Layout, options: Text.Layout.DrawingOptions = []) {
        record(layout.paragraph, clips: nil, options: options)
    }

    public func draw(_ line: Text.Layout.Line, options: Text.Layout.DrawingOptions = []) {
        guard !line.typographicBounds.rect.isEmpty else { return }
        record(line.paragraph, clips: [line.typographicBounds.rect.insetBy(dx: -1, dy: 0)], options: options)
    }

    public func draw(_ run: Text.Layout.Run, options: Text.Layout.DrawingOptions = []) {
        draw(Text.Layout.RunSlice(run: run, indices: run.startIndex..<run.endIndex), options: options)
    }

    public func draw(_ slice: Text.Layout.RunSlice, options: Text.Layout.DrawingOptions = []) {
        let boxes = slice.run.clusters[slice.indicesRange].map(\.bounds).filter { !$0.isEmpty }
        guard !boxes.isEmpty else { return }
        record(slice.run.paragraph, clips: boxes, options: options)
    }
}

private struct TextRendererKey: EnvironmentKey { static let defaultValue: AnyTextRenderer? = nil }

extension EnvironmentValues {
    var textRenderer: AnyTextRenderer? {
        get { self[TextRendererKey.self] }
        set { self[TextRendererKey.self] = newValue }
    }
}

private struct _TextRendererModifier<Renderer: TextRenderer>: ViewModifier {
    typealias Body = Never
    let renderer: Renderer

    private static func environment(modifier: _GraphValue<Self>, inputs: _ViewListInputs) -> Attribute<EnvironmentValues> {
        let value = Attribute<Renderer>(inputs.subgraph) { modifier.value.renderer }
        let animated = animatedIfNeeded(value, host: inputs.host, scope: inputs.animationScope, subgraph: inputs.subgraph)
        return Attribute(inputs.subgraph) {
            var environment = inputs.environment.value
            environment.textRenderer = AnyTextRenderer(animated.value)
            return environment
        }
    }

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        var inner = inputs
        inner.environment = environment(modifier: modifier, inputs: inputs.listInputs)
        return body(inner)
    }

    static func _makeViewList(modifier: _GraphValue<Self>, inputs: _ViewListInputs,
                              body: @escaping @MainActor (_ViewListInputs) -> _ViewListOutputs) -> _ViewListOutputs {
        var inner = inputs
        inner.environment = environment(modifier: modifier, inputs: inputs)
        return body(inner)
    }
}

extension View {
    public func textRenderer<R: TextRenderer>(_ renderer: R) -> some View { modifier(_TextRendererModifier(renderer: renderer)) }
}
