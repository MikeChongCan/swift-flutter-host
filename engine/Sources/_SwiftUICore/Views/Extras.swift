import Foundation
import SwiftUIPortability
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - TimelineView

public struct TimelineViewDefaultContext {
    public let date: Date
    public let cadence: Cadence
    public enum Cadence: Comparable, Sendable { case live, seconds, minutes }
}

/// How often a timeline's dates are wanted (SwiftUI asks for fewer in the background on Apple platforms; here it's
/// always normal).
public enum TimelineScheduleMode: Sendable { case normal, lowFrequency }

@MainActor @preconcurrency
public protocol TimelineSchedule {
    typealias Mode = TimelineScheduleMode
    associatedtype Entries: Sequence = [Date] where Entries.Element == Date
    /// Seconds between updates (nil: the schedule's own `entries(from:mode:)`).
    var _interval: Double? { get }
    /// The dates the view updates at, from `startDate` on, in increasing order (a schedule of the app's own).
    func entries(from startDate: Date, mode: TimelineScheduleMode) -> Entries
}

extension TimelineSchedule {
    public var _interval: Double? { nil }
}

extension TimelineSchedule where Entries == [Date] {
    public func entries(from startDate: Date, mode: TimelineScheduleMode) -> [Date] { [startDate] }
}

/// A repeating timer stays on the schedule's phase, including after a delayed frame.
/// Finite and custom schedules arm one future entry at a time.
@MainActor final class TimelineTimer {
    private var dates: AnyIterator<Date>?
    private weak var date: Attribute<Date>?
    private var timer: Timer?

    init(date: Attribute<Date>) {
        self.date = date
    }

    func plan<Schedule: TimelineSchedule>(_ schedule: Schedule) {
        invalidate()
        let now = Date()
        if let interval = schedule._interval {
            guard interval.isFinite, interval > 0 else {
                UnsupportedNotes.shared.add("TimelineView: invalid interval")
                return
            }
            let start = schedule.entries(from: now, mode: .normal).first(where: { _ in true }) ?? now
            date?.setValue(start)
            let timer = Timer(fire: start.addingTimeInterval(interval), interval: interval, repeats: true) { [weak self] timer in
                let scheduled = timer.fireDate
                MainActor.assumeIsolated { self?.date?.setValue(scheduled) }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
        } else {
            dates = AnyIterator(schedule.entries(from: now, mode: .normal).makeIterator())
            armNext(after: now, initial: true)
        }
    }

    private func armNext(after now: Date, initial: Bool = false) {
        var current: Date?
        while let next = dates?.next() {
            guard next > now else { current = next; continue }
            if initial { date?.setValue(current ?? next) }
            let timer = Timer(fire: next, interval: 0, repeats: false) { [weak self] _ in
                MainActor.assumeIsolated { self?.fire(at: next) }
            }
            RunLoop.main.add(timer, forMode: .common)
            self.timer = timer
            return
        }
        if let current { date?.setValue(current) }
        timer = nil
        dates = nil
    }

    private func fire(at scheduled: Date) {
        date?.setValue(scheduled)
        armNext(after: max(scheduled, Date()))
    }

    func invalidate() {
        timer?.invalidate()
        timer = nil
        dates = nil
    }
}

/// Compute dates from the anchor rather than adding the interval repeatedly.
private func timelineDates(from anchor: Date, by interval: Double, at date: Date) -> AnySequence<Date> {
    guard interval.isFinite, interval > 0 else { return AnySequence([]) }
    // iOS extends the grid on both sides of the anchor. The first entry
    // lies on the anchor side of the query, including before a future start.
    let start = (date.timeIntervalSince(anchor) / interval).rounded(.towardZero)
    return AnySequence { () -> AnyIterator<Date> in
        var index = start
        return AnyIterator {
            defer { index += 1 }
            return anchor.addingTimeInterval(index * interval)
        }
    }
}

public struct PeriodicTimelineSchedule: TimelineSchedule {
    let startDate: Date
    let interval: Double
    public init(from startDate: Date, by interval: Double) {
        self.startDate = startDate
        self.interval = interval
    }
    public var _interval: Double? { interval }
    public func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        timelineDates(from: self.startDate, by: interval, at: startDate)
    }
}

public struct EveryMinuteTimelineSchedule: TimelineSchedule {
    public init() {}
    public var _interval: Double? { 60 }
    public func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        timelineDates(from: .distantPast, by: 60, at: startDate)
    }
}

public struct AnimationTimelineSchedule: TimelineSchedule {
    let minimumInterval: Double?
    let paused: Bool
    public init(minimumInterval: Double? = nil, paused: Bool = false) {
        self.minimumInterval = minimumInterval
        self.paused = paused
    }
    public var _interval: Double? { paused ? nil : max(minimumInterval ?? 1.0 / 60, 1.0 / 120) }
    public func entries(from startDate: Date, mode: TimelineScheduleMode) -> AnySequence<Date> {
        guard mode == .normal, let interval = _interval else { return AnySequence([]) }
        return timelineDates(from: startDate, by: interval, at: startDate)
    }
}

public struct ExplicitTimelineSchedule: TimelineSchedule {
    let dates: [Date]
    public func entries(from startDate: Date, mode: TimelineScheduleMode) -> [Date] { dates }
}

extension TimelineSchedule where Self == PeriodicTimelineSchedule {
    public static func periodic(from startDate: Date, by interval: Double) -> PeriodicTimelineSchedule { PeriodicTimelineSchedule(from: startDate, by: interval) }
}

extension TimelineSchedule where Self == EveryMinuteTimelineSchedule {
    public static var everyMinute: EveryMinuteTimelineSchedule { EveryMinuteTimelineSchedule() }
}

extension TimelineSchedule where Self == AnimationTimelineSchedule {
    public static var animation: AnimationTimelineSchedule { AnimationTimelineSchedule(minimumInterval: nil, paused: false) }
    public static func animation(minimumInterval: Double? = nil, paused: Bool = false) -> AnimationTimelineSchedule {
        AnimationTimelineSchedule(minimumInterval: minimumInterval, paused: paused)
    }
}

extension TimelineSchedule where Self == ExplicitTimelineSchedule {
    public static func explicit<S: Sequence>(_ dates: S) -> ExplicitTimelineSchedule where S.Element == Date {
        ExplicitTimelineSchedule(dates: Array(dates))
    }
}

/// Re-evaluates its content on a schedule (a timer drives a date source attribute).
public struct TimelineView<Schedule: TimelineSchedule, Content: View>: View {
    public typealias Context = TimelineViewDefaultContext
    let schedule: Schedule
    let content: (TimelineViewDefaultContext) -> Content

    public init(_ schedule: Schedule, @ViewBuilder content: @escaping (TimelineViewDefaultContext) -> Content) {
        self.schedule = schedule
        self.content = content
    }

    public var body: Never { primitiveBody(Self.self) }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let inputs = inputs.with(path: "TimelineView")
        let date = Attribute<Date>(inputs.subgraph, value: Date(), isEqual: { $0 == $1 })
        let timer = TimelineTimer(date: date)
        timer.plan(AnyAttribute.withoutDependencies { view.attribute.value.schedule })
        inputs.subgraph.onDestroy { timer.invalidate() }
        // A view updated with a different schedule (another interval, or a schedule of the app's own whose dates
        // moved, e.g. a relative time after a new sync) re-plans after that update: its dates from then on.
        let host = inputs.host
        let schedule = Attribute<Schedule>(inputs.subgraph, isEqual: { GraphComparison.isIdentical($0, $1) }) {
            view.attribute.value.schedule
        }
        schedule.order = inputs.depth
        let planned = LastValue<Bool>()
        schedule.onChange = { [weak timer, unowned host] newSchedule in
            guard planned.value != nil else { planned.value = true; return }
            host.enqueueAfterUpdate { timer?.plan(newSchedule) }
        }
        schedule.isEager = true
        let environment = inputs.environment
        let content = makeObservedAttribute(inputs.subgraph, of: Content.self) {
            let timeline = view.attribute.value
            let interval = timeline.schedule._interval
            // On iOS 27.3 the cadence is minutes even when the schedule fires faster.
            let cadence: Context.Cadence = environment.value.interfaceFamily == .phone || (interval ?? 60) >= 60
                ? .minutes : (interval ?? 60) < 1 ? .live : .seconds
            return timeline.content(TimelineViewDefaultContext(date: date.value, cadence: cadence))
        }
        return Content._makeView(view: _GraphValue(content), inputs: inputs)
    }
}

// MARK: - Misc containers

public struct LabeledControlGroupContent<Content: View, Label: View>: View {
    let content: Content
    let label: Label
    public var body: Content { content }
}

public struct ControlGroup<Content: View>: View {
    let content: Content
    let label: AnyView?

    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
        self.label = nil
    }

    public init<C: View, L: View>(@ViewBuilder content: () -> C, @ViewBuilder label: () -> L)
        where Content == LabeledControlGroupContent<C, L> {
        let group = LabeledControlGroupContent(content: content(), label: label())
        self.init(_content: group, label: group.label)
    }

    public init<C: View>(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> C)
        where Content == LabeledControlGroupContent<C, Text> {
        self.init(content: content) { Text(titleKey) }
    }

    public init<C: View>(_ titleKey: LocalizedStringKey, systemImage: String, @ViewBuilder content: () -> C)
        where Content == LabeledControlGroupContent<C, Label<Text, Image>> {
        self.init(content: content) { Label(titleKey, systemImage: systemImage) }
    }

    public init<C: View>(_ titleKey: LocalizedStringKey, image: String, @ViewBuilder content: () -> C)
        where Content == LabeledControlGroupContent<C, Label<Text, Image>> {
        self.init(content: content) { Label { Text(titleKey) } icon: { Image(image) } }
    }

    @_disfavoredOverload public init<C: View>(_ title: LocalizedStringResource, @ViewBuilder content: () -> C)
        where Content == LabeledControlGroupContent<C, Text> {
        self.init(content: content) { Text(title) }
    }

    @_disfavoredOverload public init<C: View>(_ title: LocalizedStringResource, systemImage: String, @ViewBuilder content: () -> C)
        where Content == LabeledControlGroupContent<C, Label<Text, Image>> {
        self.init(content: content) { Label { Text(title) } icon: { Image(systemName: systemImage) } }
    }

    @_disfavoredOverload public init<C: View>(_ title: LocalizedStringResource, image: String, @ViewBuilder content: () -> C)
        where Content == LabeledControlGroupContent<C, Label<Text, Image>> {
        self.init(content: content) { Label { Text(title) } icon: { Image(image) } }
    }

    @_disfavoredOverload public init<C: View, S: StringProtocol>(_ title: S, @ViewBuilder content: () -> C)
        where Content == LabeledControlGroupContent<C, Text> {
        self.init(content: content) { Text(title) }
    }

    @_disfavoredOverload public init<C: View, S: StringProtocol>(_ title: S, systemImage: String, @ViewBuilder content: () -> C)
        where Content == LabeledControlGroupContent<C, Label<Text, Image>> {
        self.init(content: content) { Label(title, systemImage: systemImage) }
    }

    @_disfavoredOverload public init<C: View, S: StringProtocol>(_ title: S, image: String, @ViewBuilder content: () -> C)
        where Content == LabeledControlGroupContent<C, Label<Text, Image>> {
        self.init(content: content) { Label(title, image: image) }
    }

    // Preserve explicit specializations of the older unlabeled content type.
    @_disfavoredOverload public init<L: View>(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> L) {
        self.content = content()
        self.label = AnyView(label())
    }
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, systemImage: String? = nil, @ViewBuilder content: () -> Content) {
        self.content = content()
        if let systemImage {
            self.label = AnyView(Label(title, systemImage: systemImage))
        } else {
            self.label = AnyView(Text(title))
        }
    }
    init(_content: Content, label: some View) {
        self.content = _content
        self.label = AnyView(label)
    }
    public var body: some View {
        let configuration = ControlGroupStyleConfiguration(hasLabel: label != nil, content: _StyleContent(content),
                                                           label: _StyleContent(label ?? AnyView(EmptyView())))
        _StyledView(configuration: configuration) {
            AnyView(AutomaticControlGroupStyle().makeBody(configuration: $0))
        }
    }
}

/// Compares the wrapped view with `==` to decide whether its body must run again.
public struct EquatableView<Content: View & Equatable>: View {
    public var content: Content
    public init(content: Content) { self.content = content }
    public var body: some View { content }
}

extension EquatableView: _GraphComparable {
    public nonisolated static func _isIdentical(_ lhs: EquatableView, _ rhs: EquatableView) -> Bool {
        _onMainActor { lhs.content == rhs.content }
    }
}

extension View where Self: Equatable {
    public func equatable() -> EquatableView<Self> { EquatableView(content: self) }
}

// MARK: - Modifiers

extension View {
    public func safeAreaInset<V: View>(edge: VerticalEdge, alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> V) -> some View {
        modifier(_SafeAreaInset(edge: edge == .top ? .top : .bottom,
                                alignment: Alignment(horizontal: alignment, vertical: edge == .top ? .top : .bottom),
                                spacing: spacing ?? 0, inset: content()))
    }

    public func safeAreaInset<V: View>(edge: HorizontalEdge, alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, @ViewBuilder content: () -> V) -> some View {
        modifier(_SafeAreaInset(edge: edge == .leading ? .leading : .trailing,
                                alignment: Alignment(horizontal: edge == .leading ? .leading : .trailing, vertical: alignment),
                                spacing: spacing ?? 0, inset: content()))
    }

    public func safeAreaPadding(_ edges: Edge.Set = .all, _ length: CGFloat? = nil) -> some View {
        modifier(_SafeAreaPadding(insets: EdgeInsets(edges, length ?? 16)))
    }

    public func safeAreaPadding(_ length: CGFloat) -> some View { safeAreaPadding(.all, length) }
    public func safeAreaPadding(_ insets: EdgeInsets) -> some View { modifier(_SafeAreaPadding(insets: insets)) }

    /// Uses the aligned view’s alpha as a mask.
    public func mask<M: View>(alignment: Alignment = .center, @ViewBuilder _ mask: () -> M) -> some View {
        modifier(_MaskModifier(mask: mask(), alignment: alignment))
    }

    public func mask<M: View>(_ mask: M) -> some View {
        modifier(_MaskModifier(mask: mask, alignment: .center))
    }

    public func onReceive<P: Publisher>(_ publisher: P, perform action: @escaping @MainActor (P.Output) -> Void) -> some View where P.Failure == Never {
        modifier(_ReceiveModifier(publisher: publisher, action: action))
    }

    public func phaseAnimator<Phase: Equatable, V: View>(_ phases: some Sequence<Phase>, @ViewBuilder content: @escaping (PlaceholderContentView<Self>, Phase) -> V, animation: @escaping (Phase) -> Animation? = { _ in .default }) -> some View {
        _PhaseAnimatorView(base: self, phases: Array(phases), trigger: 0, loops: true, content: content, animation: animation)
    }

    public func phaseAnimator<Phase: Equatable, V: View, T: Equatable>(_ phases: some Sequence<Phase>, trigger: T, @ViewBuilder content: @escaping (PlaceholderContentView<Self>, Phase) -> V, animation: @escaping (Phase) -> Animation? = { _ in .default }) -> some View {
        _PhaseAnimatorView(base: self, phases: Array(phases), trigger: trigger, loops: false, content: content, animation: animation)
    }

    public func blur(radius: CGFloat, opaque: Bool = false) -> some View {
        modifier(_LayerEffect(value: .blur(radius: max(0, radius), opaque: opaque)))
    }
    public func contentTransition(_ transition: ContentTransition) -> some View { environment(\.contentTransition, transition) }
    public func monospaced(_ isActive: Bool = true) -> some View {
        transformEnvironment(\.font) { font in if isActive { font = (font ?? .body).monospaced() } }
    }
    public func monospacedDigit() -> some View {
        transformEnvironment(\.font) { font in font = (font ?? .body).monospacedDigit() }
    }
}

public enum HorizontalEdge: Int8, CaseIterable, Codable, Hashable, Sendable { case leading, trailing }
public enum BlendMode: Hashable, Sendable { case normal, multiply, screen, overlay, darken, lighten, colorDodge, colorBurn, softLight, hardLight, difference, exclusion, hue, saturation, color, luminosity, sourceAtop, destinationOver, destinationOut, plusDarker, plusLighter }
/// How a view's content animates when it changes in an animated transaction (text and images).
public struct ContentTransition: Hashable, Sendable {
    public enum _Kind: Hashable, Sendable {
        case identity, opacity, interpolate
        case numericText(countsDown: Bool)
        case symbolEffect(_SymbolEffectValue?)
    }
    public let _kind: _Kind
    @_spi(FlutterBackend) public private(set) var numericValue: Double? = nil

    public static let identity = ContentTransition(_kind: .identity)
    public static let opacity = ContentTransition(_kind: .opacity)
    public static let interpolate = ContentTransition(_kind: .interpolate)
    public static func numericText(countsDown: Bool = false) -> ContentTransition { ContentTransition(_kind: .numericText(countsDown: countsDown)) }
    public static func numericText(value: Double) -> ContentTransition {
        var transition = numericText()
        transition.numericValue = value
        return transition
    }
    public static let symbolEffect = ContentTransition(_kind: .symbolEffect(nil))
    public static func symbolEffect<E: SymbolEffect>(_ effect: E, options: SymbolEffectOptions = .default) -> ContentTransition {
        ContentTransition(_kind: .symbolEffect(effect as? _SymbolEffectValue))
    }
}

struct ContentTransitionKey: EnvironmentKey { static let defaultValue = ContentTransition.interpolate }

extension EnvironmentValues {
    /// Default `.interpolate` (text crossfades; symbols replace).
    public var contentTransition: ContentTransition {
        get { self[ContentTransitionKey.self] }
        set { self[ContentTransitionKey.self] = newValue }
    }
    public var contentTransitionAddsDrawingGroup: Bool {
        get { false }
        set {}
    }
}

public struct RedactionReasons: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let placeholder = RedactionReasons(rawValue: 1)
    public static let privacy = RedactionReasons(rawValue: 2)
    public static let invalidated = RedactionReasons(rawValue: 4)
}

/// `.mask { ... }`: the content is shown through the mask's alpha. The mask is laid out like an
/// overlay; shapes become a clip path, other views a platform alpha mask.
public struct _MaskModifier<Mask: View>: ViewModifier {
    let mask: Mask
    let alignment: Alignment
    public typealias Body = Never

    public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        if Mask.self is any Shape.Type {
            let clip = modifier.project(inputs) { modifier -> _ClipEffect<AnyShape> in
                let shape = modifier.mask as! any Shape
                return _ClipEffect(shape: AnyShape(shape))
            }
            return _ClipEffect<AnyShape>._makeView(modifier: clip, inputs: inputs, body: body)
        }
        let inputs = inputs.with(path: "mask")
        let content = inputs.constant(RenderContent.effect(.mask))
        let render = inputs.makePlatformNode(content: content, actions: RenderActions())
        var maskedInputs = inputs
        maskedInputs.render = render
        let source = modifier.project(inputs) { ModifiedContent(content: $0.mask, modifier: _MaskSourceEffect()) }
        let alignment = Attribute<Alignment>(inputs.subgraph, isEqual: { $0 == $1 }) { modifier.attribute.value.alignment }
        return makeSecondaryLayer(secondary: source, alignment: alignment, placement: .above, inputs: maskedInputs, body: body)
    }
}

struct _MaskSourceEffect: PlatformEffectModifier {
    static var hasActions: Bool { false }
    static var pathComponent: String { "maskSource" }
    func effect(size: CGSize) -> DisplayEffect { .maskSource }
}

/// The view a phase animator's content closure receives.
/// Stand-in for the modified view in `phaseAnimator` / `Transition` bodies.
public struct PlaceholderContentView<Value>: View {
    let content: AnyView
    init(content: some View) { self.content = AnyView(content) }
    public var body: some View { content }
}

struct _PhaseAnimatorView<Base: View, Phase: Equatable, Content: View, Trigger: Equatable>: View {
    let base: Base
    let phases: [Phase]
    let trigger: Trigger
    let loops: Bool
    let content: (PlaceholderContentView<Base>, Phase) -> Content
    let animation: (Phase) -> Animation?
    @State private var index = 0

    var body: some View {
        content(PlaceholderContentView(content: base), phases[min(index, phases.count - 1)])
            .task(id: trigger) {
                guard phases.count > 1 else { return }
                var first = true
                repeat {
                    for next in 1...phases.count {
                        if !loops && !first && next == phases.count { break }
                        let target = next % phases.count
                        let animation = animation(phases[target])
                        withAnimation(animation) { index = target }
                        let duration = animation.map { $0.duration / $0.speed + $0.delay } ?? 0.35
                        try? await Task.sleep(for: .seconds(duration))
                        if Task.isCancelled { return }
                        if !loops && target == 0 { return }
                    }
                    first = false
                } while loops && !Task.isCancelled
            }
    }
}

// MARK: - Storage property wrappers

/// `@AppStorage`: a value persisted in `UserDefaults`, observed for external changes.
@propertyWrapper
public struct AppStorage<Value>: DynamicProperty {
    let key: String
    let defaultValue: Value
    /// The explicit `store:`, else the environment's `defaultAppStorage` (standard by default).
    var store: UserDefaults
    let hasExplicitStore: Bool
    let read: (UserDefaults, String) -> Value?
    let write: (UserDefaults, String, Value) -> Void
    var location: StoredLocation<Value>?

    public var wrappedValue: Value {
        get { location?.get() ?? read(store, key) ?? defaultValue }
        nonmutating set {
            write(store, key, newValue)
            location?.set(newValue, transaction: Transaction.current)
        }
    }

    public var projectedValue: Binding<Value> {
        let current = self
        return Binding(get: { current.wrappedValue }, set: { current.wrappedValue = $0 })
    }
}

extension AppStorage {
    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Bool { self.init(key, wrappedValue, store) { $0.object(forKey: $1) as? Bool } }
    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Int { self.init(key, wrappedValue, store) { $0.object(forKey: $1) as? Int } }
    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Double { self.init(key, wrappedValue, store) { $0.object(forKey: $1) as? Double } }
    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == String { self.init(key, wrappedValue, store) { $0.string(forKey: $1) } }
    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == URL { self.init(key, wrappedValue, store) { $0.url(forKey: $1) } }
    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Data { self.init(key, wrappedValue, store) { $0.data(forKey: $1) } }

    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value: RawRepresentable, Value.RawValue == String {
        self.init(key: key, defaultValue: wrappedValue, store: store,
                  read: { ($0.string(forKey: $1)).flatMap(Value.init(rawValue:)) },
                  write: { $0.set($2.rawValue, forKey: $1) })
    }

    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value: RawRepresentable, Value.RawValue == Int {
        self.init(key: key, defaultValue: wrappedValue, store: store,
                  read: { ($0.object(forKey: $1) as? Int).flatMap(Value.init(rawValue:)) },
                  write: { $0.set($2.rawValue, forKey: $1) })
    }

    init(_ key: String, _ defaultValue: Value, _ store: UserDefaults?, read: @escaping (UserDefaults, String) -> Value?) {
        self.init(key: key, defaultValue: defaultValue, store: store, read: read, write: { $0.set($2, forKey: $1) })
    }

    init(key: String, defaultValue: Value, store: UserDefaults?, read: @escaping (UserDefaults, String) -> Value?, write: @escaping (UserDefaults, String, Value) -> Void) {
        self.key = key
        self.defaultValue = defaultValue
        self.store = store ?? .standard
        self.hasExplicitStore = store != nil
        self.read = read
        self.write = write
    }
}

@MainActor
final class AppStorageBox<Value> {
    let location: StoredLocation<Value>
    var store = UserDefaults.standard
    var observer: NSObjectProtocol?
    init(location: StoredLocation<Value>) { self.location = location }
}

struct DefaultAppStorageKey: EnvironmentKey { nonisolated(unsafe) static let defaultValue: UserDefaults? = nil }

extension EnvironmentValues {
    var _defaultAppStorage: UserDefaults? {
        get { self[DefaultAppStorageKey.self] }
        set { self[DefaultAppStorageKey.self] = newValue }
    }
}

extension View {
    /// The store `@AppStorage` uses in this view hierarchy when no `store:` is given.
    public func defaultAppStorage(_ store: UserDefaults) -> some View {
        environment(\._defaultAppStorage, store)
    }
}

extension AppStorage: _DynamicPropertyInstallable {
    mutating func _install(slot: inout AnyObject?, context: DynamicPropertyContext) {
        if let box = slot as? AppStorageBox<Value> {
            location = box.location
            store = box.store
            return
        }
        if !hasExplicitStore, let environmentStore = AnyAttribute.withoutDependencies({ context.environment.value._defaultAppStorage }) {
            store = environmentStore
        }
        let attribute = Attribute<Value>(context.subgraph, value: read(store, key) ?? defaultValue)
        let box = AppStorageBox(location: StoredLocation(attribute: attribute))
        box.store = store
        let captured = UncheckedSendable((store: store, key: key, read: read, defaultValue: defaultValue))
        let refresh: @Sendable () -> Void = { [weak attribute] in
            MainActor.assumeIsolated {
                let c = captured.value
                attribute?.setValue(c.read(c.store, c.key) ?? c.defaultValue)
            }
        }
        // Another instance for the same suite can write this key.
        box.observer = NotificationCenter.default.addObserver(forName: UserDefaults.didChangeNotification, object: nil, queue: nil) { _ in
            if Thread.isMainThread { refresh() }
            else { DispatchQueue.main.async(execute: refresh) }
        }
        let observer = box.observer
        context.subgraph.onDestroy { if let observer { NotificationCenter.default.removeObserver(observer) } }
        slot = box
        location = box.location
    }
}

extension AppStorage: _GraphComparable {
    public nonisolated static func _isIdentical(_ lhs: AppStorage, _ rhs: AppStorage) -> Bool { lhs.key == rhs.key }
}

// MARK: - More environment values

public enum UserInterfaceSizeClass: Hashable, Sendable { case compact, regular }
public enum ScenePhase: Comparable, Hashable, Sendable { case background, inactive, active }

struct LocaleKey: EnvironmentKey { static var defaultValue: Locale { _AppLocale.current } }
// The user can change the time zone while the app runs. Both defaults must follow it.
struct CalendarKey: EnvironmentKey {
    static var defaultValue: Calendar {
        guard let locale = _AppLocale.lookupLocale else { return .current }
        var calendar = Calendar.current
        calendar.locale = locale
        return calendar
    }
}
struct TimeZoneKey: EnvironmentKey { static var defaultValue: TimeZone { .current } }
struct HorizontalSizeClassKey: EnvironmentKey { static let defaultValue: UserInterfaceSizeClass? = .regular }
struct VerticalSizeClassKey: EnvironmentKey { static let defaultValue: UserInterfaceSizeClass? = .regular }
struct ScenePhaseKey: EnvironmentKey { static let defaultValue = ScenePhase.active }

extension EnvironmentValues {
    var localeOverride: Locale? { lookup(ObjectIdentifier(LocaleKey.self)) as? Locale }

    public var locale: Locale {
        get { self[LocaleKey.self] }
        set { self[LocaleKey.self] = newValue }
    }
    public var calendar: Calendar {
        get { self[CalendarKey.self] }
        set { self[CalendarKey.self] = newValue }
    }
    public var timeZone: TimeZone {
        get { self[TimeZoneKey.self] }
        set { self[TimeZoneKey.self] = newValue }
    }
    public var horizontalSizeClass: UserInterfaceSizeClass? {
        get { self[HorizontalSizeClassKey.self] }
        set { self[HorizontalSizeClassKey.self] = newValue }
    }
    public var verticalSizeClass: UserInterfaceSizeClass? {
        get { self[VerticalSizeClassKey.self] }
        set { self[VerticalSizeClassKey.self] = newValue }
    }
    public var scenePhase: ScenePhase {
        get { self[ScenePhaseKey.self] }
        set { self[ScenePhaseKey.self] = newValue }
    }
}

struct UncheckedSendable<T>: @unchecked Sendable {
    let value: T
    init(_ value: T) { self.value = value }
}

extension AppStorage {
    public init(wrappedValue: Value, _ key: String, store: UserDefaults? = nil) where Value == Date {
        self.init(key, wrappedValue, store) { $0.object(forKey: $1) as? Date }
    }

    // Unwrap before passing the object to Foundation. An absent value removes
    // the key rather than persisting a sentinel or a numeric default.
    private init<T>(optional key: String, store: UserDefaults?, read: @escaping (UserDefaults, String) -> T?,
                    write: @escaping (UserDefaults, String, T) -> Void = { $0.set($2, forKey: $1) }) where Value == T? {
        self.init(key: key, defaultValue: nil, store: store, read: { read($0, $1) }, write: { store, key, value in
            if let value { write(store, key, value) }
            else { store.removeObject(forKey: key) }
        })
    }

    public init(_ key: String, store: UserDefaults? = nil) where Value == Bool? {
        self.init(optional: key, store: store, read: { $0.object(forKey: $1) as? Bool })
    }

    public init(_ key: String, store: UserDefaults? = nil) where Value == Int? {
        self.init(optional: key, store: store, read: { $0.object(forKey: $1) as? Int })
    }

    public init(_ key: String, store: UserDefaults? = nil) where Value == Double? {
        self.init(optional: key, store: store, read: { $0.object(forKey: $1) as? Double })
    }

    public init(_ key: String, store: UserDefaults? = nil) where Value == String? {
        self.init(optional: key, store: store, read: { $0.string(forKey: $1) })
    }

    public init(_ key: String, store: UserDefaults? = nil) where Value == Data? {
        self.init(optional: key, store: store, read: { $0.data(forKey: $1) })
    }

    public init(_ key: String, store: UserDefaults? = nil) where Value == Date? {
        self.init(optional: key, store: store, read: { $0.object(forKey: $1) as? Date })
    }

    public init(_ key: String, store: UserDefaults? = nil) where Value == URL? {
        self.init(optional: key, store: store, read: { $0.url(forKey: $1) }, write: { $0.set($2, forKey: $1) })
    }

    public init<R: RawRepresentable>(_ key: String, store: UserDefaults? = nil) where Value == R?, R.RawValue == Int {
        self.init(optional: key, store: store, read: { ($0.object(forKey: $1) as? Int).flatMap(R.init(rawValue:)) },
                  write: { $0.set($2.rawValue, forKey: $1) })
    }

    public init<R: RawRepresentable>(_ key: String, store: UserDefaults? = nil) where Value == R?, R.RawValue == String {
        self.init(optional: key, store: store, read: { $0.string(forKey: $1).flatMap(R.init(rawValue:)) },
                  write: { $0.set($2.rawValue, forKey: $1) })
    }
}
