import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

public protocol SliderTickContent<Value> {
    associatedtype Value: BinaryFloatingPoint
    associatedtype Body: SliderTickContent<Value>
    @MainActor @SliderTickBuilder<Value> var body: Body { get }
    @MainActor func _sliderTicks() -> [SliderTick<Value>]
}

extension SliderTickContent {
    @MainActor public func _sliderTicks() -> [SliderTick<Value>] { body._sliderTicks() }
}

public struct SliderTick<V: BinaryFloatingPoint>: SliderTickContent, Identifiable, Comparable {
    public struct ID: Hashable {
        let value: V
    }

    let value: V
    let label: AnyView?
    public var id: ID { ID(value: value) }

    public init(_ value: V) {
        self.value = value
        self.label = nil
    }

    @MainActor
    public init(_ value: V, @ViewBuilder label: () -> some View) {
        self.value = value
        self.label = AnyView(label())
    }

    @MainActor
    public init(_ value: V, _ titleKey: LocalizedStringKey) { self.init(value) { Text(titleKey) } }

    @MainActor
    public init<S: StringProtocol>(_ value: V, _ title: S) { self.init(value) { Text(title) } }

    @MainActor public var body: TupleSliderTickContent<V> { return .init([]) }
    @MainActor public func _sliderTicks() -> [Self] { [self] }
    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.value == rhs.value }
    public static func < (lhs: Self, rhs: Self) -> Bool { lhs.value < rhs.value }
}

public struct TupleSliderTickContent<V: BinaryFloatingPoint>: SliderTickContent {
    let ticks: [SliderTick<V>]
    init(_ ticks: [SliderTick<V>]) { self.ticks = ticks }
    @MainActor public var body: Self { return self }
    @MainActor public func _sliderTicks() -> [SliderTick<V>] { ticks }
}

public struct SliderTickContentForEach<Data: RandomAccessCollection, ID: Hashable, Content: SliderTickContent>: SliderTickContent {
    let data: Data
    let id: KeyPath<Data.Element, ID>
    let content: (Data.Element) -> Content

    public init(_ data: Data, id: KeyPath<Data.Element, ID>, @SliderTickBuilder<Data.Element> content: @escaping (Data.Element) -> Content)
    where Data.Element == Content.Value {
        self.data = data
        self.id = id
        self.content = content
    }

    public init(_ data: Data, @SliderTickBuilder<Data.Element> content: @escaping (Data.Element) -> Content)
    where Data.Element == Content.Value, Data.Element: Identifiable, ID == Data.Element.ID {
        self.init(data, id: \.id, content: content)
    }

    @MainActor public var body: TupleSliderTickContent<Content.Value> { return .init(_sliderTicks()) }
    @MainActor public func _sliderTicks() -> [SliderTick<Content.Value>] {
        var seen: Set<ID> = []
        return data.flatMap { element -> [SliderTick<Content.Value>] in
            guard seen.insert(element[keyPath: id]).inserted else { return [] }
            return content(element)._sliderTicks()
        }
    }
}

@MainActor
@resultBuilder
public struct SliderTickBuilder<V: BinaryFloatingPoint> {
    public static func buildBlock() -> TupleSliderTickContent<V> { .init([]) }
    public static func buildExpression<C: SliderTickContent<V>>(_ content: C) -> C { content }
    public static func buildPartialBlock<C: SliderTickContent<V>>(first: C) -> TupleSliderTickContent<V> {
        .init(first._sliderTicks())
    }
    public static func buildPartialBlock<C: SliderTickContent<V>>(accumulated: TupleSliderTickContent<V>, next: C) -> TupleSliderTickContent<V> {
        .init(accumulated.ticks + next._sliderTicks())
    }
    public static func buildIf(_ content: TupleSliderTickContent<V>?) -> TupleSliderTickContent<V> { content ?? .init([]) }
    public static func buildEither(first: TupleSliderTickContent<V>) -> TupleSliderTickContent<V> { first }
    public static func buildEither(second: TupleSliderTickContent<V>) -> TupleSliderTickContent<V> { second }
    public static func buildArray(_ content: [TupleSliderTickContent<V>]) -> TupleSliderTickContent<V> { .init(content.flatMap(\.ticks)) }
}

struct SliderTickMark: Identifiable {
    let value: Double
    let label: AnyView?
    var id: Double { value }
}

struct SliderTickConfiguration {
    let marks: [SliderTickMark]
    let currentLabel: AnyView?
    let currentLabelText: String?
    let neutralValue: Double?
    let enabledBounds: ClosedRange<Double>?
    let reports: [String]

    @MainActor
    init<V: BinaryFloatingPoint>(_ ticks: [SliderTick<V>], bounds: ClosedRange<V>, neutral: V?,
                                 enabled: ClosedRange<V>?, currentLabel: some View, reports: [String] = []) {
        var seen: Set<Double> = []
        var issues = reports
        let marks = ticks.compactMap { tick -> SliderTickMark? in
            let numeric = Double(tick.value)
            guard numeric.isFinite, bounds.contains(tick.value) else { return nil }
            guard seen.insert(numeric).inserted else { return nil }
            return SliderTickMark(value: numeric, label: tick.label)
        }
        if ticks.contains(where: { !$0.value.isFinite || !bounds.contains($0.value) }) {
            issues.append("Slider: tick outside the range")
        }
        if let neutral, !neutral.isFinite || !bounds.contains(neutral) {
            issues.append("Slider: neutral value outside the range")
        }
        if let enabled, enabled.lowerBound > bounds.upperBound || enabled.upperBound < bounds.lowerBound {
            issues.append("Slider: enabled bounds do not intersect the range")
        }
        self.marks = marks.sorted { $0.value < $1.value }
        self.currentLabel = currentLabel is EmptyView ? nil : AnyView(currentLabel)
        let text = MenuItems.title(of: currentLabel).0
        self.currentLabelText = text.isEmpty ? nil : text
        self.neutralValue = neutral.flatMap { $0.isFinite && bounds.contains($0) ? Double($0) : nil }
        self.enabledBounds = enabled.map { Double($0.lowerBound)...Double($0.upperBound) }
        self.reports = issues
    }

    // The full range stays visible. Section limits constrain interaction only.
    func interactionRange(in range: ClosedRange<Double>) -> ClosedRange<Double>? {
        guard let enabledBounds else { return range }
        let lower = max(range.lowerBound, enabledBounds.lowerBound)
        let upper = min(range.upperBound, enabledBounds.upperBound)
        return lower <= upper ? lower...upper : nil
    }
}

extension Slider {
    public init<V: BinaryFloatingPoint>(
        value: Binding<V>, in bounds: ClosedRange<V> = 0...1, neutralValue: V? = nil, enabledBounds: ClosedRange<V>? = nil,
        @ViewBuilder label: () -> Label, @ViewBuilder currentValueLabel: () -> some View = { EmptyView() },
        @ViewBuilder minimumValueLabel: () -> some View = { EmptyView() },
        @ViewBuilder maximumValueLabel: () -> some View = { EmptyView() },
        @SliderTickBuilder<V> ticks: () -> some SliderTickContent<V>, onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) where V.Stride: BinaryFloatingPoint {
        self.init(value: value, in: bounds, label: label, minimumValueLabel: minimumValueLabel,
                  maximumValueLabel: maximumValueLabel, onEditingChanged: onEditingChanged)
        tickConfiguration = SliderTickConfiguration(ticks()._sliderTicks(), bounds: bounds, neutral: neutralValue,
                                                    enabled: enabledBounds, currentLabel: currentValueLabel())
    }

    @_disfavoredOverload
    public init<V: BinaryFloatingPoint>(
        value: Binding<V>, in bounds: ClosedRange<V>, step: V.Stride = 1,
        neutralValue: V? = nil, enabledBounds: ClosedRange<V>? = nil,
        @ViewBuilder label: () -> Label, @ViewBuilder currentValueLabel: () -> some View = { EmptyView() },
        @ViewBuilder minimumValueLabel: () -> some View = { EmptyView() },
        @ViewBuilder maximumValueLabel: () -> some View = { EmptyView() },
        tick: (V) -> SliderTick<V>? = { _ in nil }, onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) where V.Stride: BinaryFloatingPoint {
        self.init(value: value, in: bounds, step: step, label: label, minimumValueLabel: minimumValueLabel,
                  maximumValueLabel: maximumValueLabel, onEditingChanged: onEditingChanged)
        let lower = Double(bounds.lowerBound), upper = Double(bounds.upperBound), stride = Double(step)
        let count = (upper - lower) / stride
        var visible: [SliderTick<V>] = []
        var reports: [String] = []
        if stride.isFinite, stride > 0, count.isFinite, count >= 0 {
            if count <= 512 {
                visible = (0...Int(count.nextUp)).compactMap { tick(V(min(upper, lower + Double($0) * stride))) }
            } else {
                reports.append("Slider: more than 512 stepped tick positions")
            }
        } else {
            reports.append("Slider: invalid step for tick marks")
        }
        tickConfiguration = SliderTickConfiguration(visible, bounds: bounds, neutral: neutralValue,
                                                    enabled: enabledBounds, currentLabel: currentValueLabel(), reports: reports)
    }

    @_disfavoredOverload
    public init<V: BinaryFloatingPoint>(
        value: Binding<V>, in bounds: ClosedRange<V> = 0...1, neutralValue: V? = nil, enabledBounds: ClosedRange<V>? = nil,
        @ViewBuilder label: () -> Label, @ViewBuilder currentValueLabel: () -> some View = { EmptyView() },
        @ViewBuilder minimumValueLabel: () -> some View = { EmptyView() },
        @ViewBuilder maximumValueLabel: () -> some View = { EmptyView() }, onEditingChanged: @escaping (Bool) -> Void = { _ in }
    ) where V.Stride: BinaryFloatingPoint {
        self.init(value: value, in: bounds, label: label, minimumValueLabel: minimumValueLabel,
                  maximumValueLabel: maximumValueLabel, onEditingChanged: onEditingChanged)
        tickConfiguration = SliderTickConfiguration([], bounds: bounds, neutral: neutralValue,
                                                    enabled: enabledBounds, currentLabel: currentValueLabel())
    }
}

struct SliderTickLabelLayout: Layout {
    let positions: [Double]
    let showsThumb: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? 100
        let height = subviews.indices.reduce(CGFloat.zero) { height, index in
            max(height, subviews[index].sizeThatFits(labelProposal(index, width: width)).height)
        }
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let thumb = showsThumb ? min(37, bounds.width) : 0
        let travel = bounds.width - thumb
        for index in subviews.indices where positions.indices.contains(index) {
            let x = bounds.minX + thumb / 2 + positions[index] * travel
            let available = labelProposal(index, width: bounds.width)
            let width = subviews[index].sizeThatFits(available).width
            let center = min(max(x, bounds.minX + width / 2), bounds.maxX - width / 2)
            subviews[index].place(at: CGPoint(x: center, y: bounds.minY), anchor: .top, proposal: available)
        }
    }

    private func labelProposal(_ index: Int, width: CGFloat) -> ProposedViewSize {
        guard positions.indices.contains(index), positions.count > 1 else {
            return ProposedViewSize(width: width, height: nil)
        }
        let travel = max(0, width - (showsThumb ? min(37, width) : 0))
        let before = index > 0 ? positions[index] - positions[index - 1] : 1
        let after = index + 1 < positions.count ? positions[index + 1] - positions[index] : 1
        return ProposedViewSize(width: max(0, min(before, after) * travel - 4), height: nil)
    }
}
