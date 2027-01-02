import Foundation
import Observation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// Phone stacks retain covered pages so that going back restores their state.
private enum NavigationPageCoveredKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var navigationPageCovered: Bool {
        get { self[NavigationPageCoveredKey.self] }
        set { self[NavigationPageCoveredKey.self] = newValue }
    }
}

// MARK: - Titles & toolbars (preferences)

/// The window subtitle (`navigationSubtitle`).
public struct NavigationSubtitleKey: PreferenceKey {
    public static var defaultValue: String? { nil }
    public static func reduce(value: inout String?, nextValue: () -> String?) {
        if let next = nextValue() { value = next }
    }
}

public struct NavigationTitleKey: PreferenceKey {
    public static var defaultValue: Text? { nil }
    public static func reduce(value: inout Text?, nextValue: () -> Text?) {
        if let next = nextValue() { value = next }
    }
}

public struct ColumnWidthKey: PreferenceKey {
    public static var defaultValue: CGFloat? { nil }
    public static func reduce(value: inout CGFloat?, nextValue: () -> CGFloat?) {
        if let next = nextValue() { value = next }
    }
}

public enum NavigationBarItem { public enum TitleDisplayMode: Sendable { case automatic, inline, large } }

private struct NavigationLinkIndicatorVisibilityKey: EnvironmentKey {
    static let defaultValue = Visibility.automatic
}

extension EnvironmentValues {
    public var navigationLinkIndicatorVisibility: Visibility {
        get { self[NavigationLinkIndicatorVisibilityKey.self] }
        set { self[NavigationLinkIndicatorVisibilityKey.self] = newValue }
    }
}

extension View {
    public func navigationLinkIndicatorVisibility(_ visibility: Visibility) -> some View {
        environment(\.navigationLinkIndicatorVisibility, visibility)
    }

    public func navigationTitle(_ title: Text) -> some View { preference(key: NavigationTitleKey.self, value: title) }
    @_disfavoredOverload public func navigationTitle<S: StringProtocol>(_ title: S) -> some View { preference(key: NavigationTitleKey.self, value: Text(title)) }
    public func navigationTitle(_ titleKey: LocalizedStringKey) -> some View { preference(key: NavigationTitleKey.self, value: Text(titleKey)) }
    @_disfavoredOverload public func navigationSubtitle<S: StringProtocol>(_ subtitle: S) -> some View { preference(key: NavigationSubtitleKey.self, value: String(subtitle)) }
    public func navigationSubtitle(_ subtitle: Text) -> some View { preference(key: NavigationSubtitleKey.self, value: subtitle.plainString) }
    public func navigationSubtitle(_ subtitleKey: LocalizedStringKey) -> some View { preference(key: NavigationSubtitleKey.self, value: subtitleKey.key) }
    public func navigationBarTitleDisplayMode(_ mode: NavigationBarItem.TitleDisplayMode) -> some View {
        modifier(_NavigationBarOptions(mode: mode, api: "navigationBarTitleDisplayMode"))
    }
    public func navigationBarBackButtonHidden(_ hidden: Bool = true) -> some View {
        modifier(_NavigationBarOptions(hidden: hidden, api: "navigationBarBackButtonHidden"))
    }

    public func navigationSplitViewColumnWidth(_ width: CGFloat) -> some View {
        preference(key: ColumnWidthKey.self, value: width)
    }

    public func navigationSplitViewColumnWidth(min: CGFloat? = nil, ideal: CGFloat, max: CGFloat? = nil) -> some View {
        preference(key: ColumnWidthKey.self, value: ideal)
    }
}

// MARK: - NavigationPath / NavigationStack

public struct NavigationPath: Equatable {
    var elements: [AnyHashable] = []
    public init() {}
    public init<S: Sequence>(_ elements: S) where S.Element: Hashable { self.elements = elements.map { AnyHashable($0) } }
    public var count: Int { elements.count }
    public var isEmpty: Bool { elements.isEmpty }
    public mutating func append<V: Hashable>(_ value: V) { elements.append(AnyHashable(value)) }
    public mutating func removeLast(_ k: Int = 1) { elements.removeLast(Swift.min(k, elements.count)) }
}

// The app supplies the concrete type when it registers a destination.
// Keep the encoded element until then, including across an additional save.
private struct SavedDestination: Hashable, CustomStringConvertible {
    let typeName: String
    let json: String
    var description: String { typeName }
}

extension NavigationPath {
    public struct CodableRepresentation: Codable, Equatable {
        fileprivate let elements: [AnyHashable]
        fileprivate init(_ elements: [AnyHashable]) { self.elements = elements }

        public init(from decoder: any Decoder) throws {
            var input = try decoder.unkeyedContainer()
            var values: [AnyHashable] = []
            while !input.isAtEnd {
                let name = try input.decode(String.self)
                let value = try input.decode(String.self)
                values.append(SavedDestination(typeName: name, json: value))
            }
            elements = values.reversed()
        }

        public func encode(to encoder: any Encoder) throws {
            // SwiftUI stores the top page first, one type name and one JSON string per page.
            var output = encoder.unkeyedContainer()
            let json = JSONEncoder()
            for element in elements.reversed() {
                if let saved = element.base as? SavedDestination {
                    try output.encode(saved.typeName)
                    try output.encode(saved.json)
                } else if let value = element.base as? any Encodable {
                    try output.encode(String(reflecting: type(of: element.base)))
                    try output.encode(String(decoding: json.encode(value), as: UTF8.self))
                } else {
                    throw EncodingError.invalidValue(element, .init(codingPath: encoder.codingPath,
                                                                   debugDescription: "Cannot encode navigation value"))
                }
            }
        }
    }

    public var codable: CodableRepresentation? {
        guard elements.allSatisfy({ $0.base is SavedDestination || $0.base is any Codable }) else { return nil }
        return CodableRepresentation(elements)
    }

    public init(_ codable: CodableRepresentation) { elements = codable.elements }
}

/// Destination builders registered by `.navigationDestination(for:)`, keyed by value type.
/// A prefilled path can evaluate its ForEach items before the root installs its
/// modifiers. Observe registration so a missing builder is retried in that update.
@Observable
@MainActor
final class NavigationDestinations {
    // Signed in screen coordinates. Android accepts a drag from either edge.
    var backOffset: CGFloat = 0
    private struct TransitionRecord: Equatable {
        let value: AnyHashable
        let style: NavigationTransitionStyle
    }

    var builders: [ObjectIdentifier: (type: Any.Type, body: Attribute<(Any) -> AnyView>)] = [:]
    @ObservationIgnored var direct: [AnyHashable: AnyView] = [:]
    private var transitions: [Int: TransitionRecord] = [:]

    func view(for value: AnyHashable) -> AnyView? {
        if let direct = direct[value] { return direct }
        let base = value.base
        if let saved = base as? SavedDestination {
            guard let builder = builders.values.first(where: { String(reflecting: $0.type) == saved.typeName }) else { return nil }
            guard let type = builder.type as? any Decodable.Type,
                  let decoded = try? JSONDecoder().decode(type, from: Data(saved.json.utf8)) else {
                UnsupportedNotes.shared.add("NavigationPath: cannot decode a saved destination")
                return nil
            }
            return builder.body.value(decoded)
        }
        let key = ObjectIdentifier(type(of: base))
        return builders[key]?.body.value(base)
    }

    func transition(for value: AnyHashable, at index: Int) -> NavigationTransitionStyle {
        if let direct = direct[value] { return direct.navigationTransitionStyle ?? .automatic }
        guard let record = transitions[index], record.value == value else { return .automatic }
        return record.style
    }

    func recordTransition(_ style: NavigationTransitionStyle, for value: AnyHashable, at index: Int) {
        guard direct[value] == nil else { return }
        if style == .automatic {
            if transitions[index] != nil { transitions[index] = nil }
        } else {
            let record = TransitionRecord(value: value, style: style)
            if transitions[index] != record { transitions[index] = record }
        }
    }

    func discardTransition(for value: AnyHashable, at index: Int) {
        if transitions[index]?.value == value { transitions[index] = nil }
    }
}

@MainActor
struct NavigationContext {
    let pages: @MainActor () -> [AnyView]
    let push: @MainActor (AnyHashable) -> Void
    let pushView: @MainActor (AnyView) -> AnyHashable
    /// Pops the given path element and everything above it (no-op once it is gone).
    let pop: @MainActor (AnyHashable) -> Void
    let destinations: NavigationDestinations
}

struct NavigationContextKey: EnvironmentKey { static let defaultValue: NavigationContext? = nil }

extension NavigationContext: _GraphComparable {
    nonisolated static func _isIdentical(_ lhs: NavigationContext, _ rhs: NavigationContext) -> Bool {
        _onMainActor { lhs.destinations === rhs.destinations }
    }
}

extension EnvironmentValues {
    var navigationContext: NavigationContext? {
        get { self[NavigationContextKey.self] }
        set { self[NavigationContextKey.self] = newValue }
    }
}

struct _DirectDestinationID: Hashable { let id: Int }

/// Clip sliding pages at the stack's outer edges. The pages themselves
/// still lay out inside the safe rectangle, including their bar insets.
private struct PhoneNavigationClip: ViewModifier {
    typealias Body = Never

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
                          body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let bounds = Attribute<ViewGeometry>(inputs.subgraph, isEqual: { $0 == $1 }) {
            let placed = inputs.geometry.value
            return placed.expanded(by: inputs.safeAreaExpansion(for: placed))
        }
        let clip = Attribute<RenderContent>(inputs.subgraph, isEqual: { $0 == $1 }) {
            .effect(.clip(Rectangle().path(in: CGRect(origin: .zero, size: bounds.value.size))))
        }
        var child = inputs
        child.render = inputs.child(geometry: bounds, path: "clip").makePlatformNode(content: clip)
        return body(child)
    }
}

public struct NavigationStack<Root: View>: View {
    let root: Root
    let externalPath: Binding<[AnyHashable]>?
    @State private var internalPath: [AnyHashable] = []
    @State private var destinations = NavigationDestinations()
    @State private var directCounter = 0
    @State private var matchRegistry = NavigationMatchRegistry()
    @Environment(\.interfaceFamily) private var family
    @Environment(\.layoutDirection) private var direction
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isPresented) private var isPresented
    @Environment(\.isPhoneSheet) private var isSheet
    @Environment(\.hasCustomSheetBackground) private var customBackground
    @Environment(\.phoneSheetGlass) private var glass

    public init(@ViewBuilder root: () -> Root) {
        self.root = root()
        self.externalPath = nil
    }

    public init<Data: MutableCollection & RandomAccessCollection & RangeReplaceableCollection>(path: Binding<Data>, @ViewBuilder root: () -> Root) where Data.Element: Hashable {
        self.root = root()
        self.externalPath = Binding(
            get: { path.wrappedValue.map { AnyHashable($0) } },
            set: { newValue in path.wrappedValue = Data(newValue.compactMap { $0.base as? Data.Element }) }
        )
    }

    public init(path: Binding<NavigationPath>, @ViewBuilder root: () -> Root) {
        self.root = root()
        self.externalPath = Binding(get: { path.wrappedValue.elements }, set: { path.wrappedValue.elements = $0 })
    }

    /// A bound path contains the app's data. Direct links also need entries in the visible
    /// stack, but their private identifiers cannot be written into a typed collection.
    private var path: Binding<[AnyHashable]> {
        guard let externalPath else { return $internalPath }
        let pages = $internalPath
        return Binding(get: {
            let values = externalPath.wrappedValue
            let mixed = pages.wrappedValue
            guard !mixed.isEmpty, mixed.filter({ !($0.base is _DirectDestinationID) }) == values else { return values }
            return mixed
        }, set: { next, transaction in
            let values = next.filter { !($0.base is _DirectDestinationID) }
            let mixed = next.count == values.count ? [] : next
            if pages.wrappedValue != mixed { pages.transaction(transaction).wrappedValue = mixed }
            if externalPath.wrappedValue != values { externalPath.transaction(transaction).wrappedValue = values }
        })
    }

    public var body: some View {
        stack.onChange(of: path.wrappedValue) { _, active in
            // An external replacement invalidates the old direct pages, even if the same
            // data path is subsequently restored. Release their destination builders too.
            if externalPath != nil, !internalPath.isEmpty, internalPath != active { internalPath = [] }
            if !destinations.direct.isEmpty { destinations.direct = destinations.direct.filter { active.contains($0.key) } }
        }
    }

    @ViewBuilder private var stack: some View {
        let path = self.path
        let depth = path.wrappedValue.count
        let destinations = self.destinations
        let context = NavigationContext(
            pages: { [root] in [AnyView(root)] + path.wrappedValue.compactMap { destinations.view(for: $0) } },
            push: { path.wrappedValue.append($0) },
            pushView: { view in
                directCounter += 1
                let id = AnyHashable(_DirectDestinationID(id: directCounter))
                destinations.direct[id] = view
                path.wrappedValue.append(id)
                return id
            },
            pop: { id in
                guard let index = path.wrappedValue.firstIndex(of: id) else { return }
                path.wrappedValue.removeLast(path.wrappedValue.count - index)
            },
            destinations: destinations
        )
        if family == .phone {
            GeometryReader { proxy in
                let values = path.wrappedValue
                // A value builder belongs to the root's view list, which this reader is
                // about to produce. Resolve builders in their individual ForEach slots.
                let styles = values.enumerated().map { destinations.transition(for: $0.element, at: $0.offset) }
                let viewport = proxy.frame(in: .global)
                let zooms = styles.enumerated().map { index, style in
                    style.source.flatMap { matchRegistry.transition(source: $0, page: index, viewport: viewport) }
                }
                ZStack {
                    phoneLevel(0, content: AnyView(root), depth: depth, proxy: proxy, style: .automatic, zoom: nil,
                               covering: styles.first, coveredBy: zooms.first.flatMap { $0 } == nil ? nil : styles.first?.source)
                    ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                        let page = destination(for: value)
                        let style = page.navigationTransitionStyle ?? .automatic
                        let zoom = style.source.flatMap { matchRegistry.transition(source: $0, page: index, viewport: viewport) }
                        let nextIndex = index + 1
                        let covering = styles.indices.contains(nextIndex) ? styles[nextIndex] : nil
                        let coveredBy = zooms.indices.contains(nextIndex) && zooms[nextIndex] != nil ? covering?.source : nil
                        phoneLevel(nextIndex, content: page, depth: depth, proxy: proxy, style: style, zoom: zoom,
                                   covering: covering, coveredBy: coveredBy)
                            .environment(\.dismiss, DismissAction { if path.wrappedValue.count > index { path.wrappedValue.removeLast(path.wrappedValue.count - index) } })
                            .environment(\.isPresented, true)
                            .modifier(NavigationTransitionRecorder(destinations: destinations, path: path, index: index, value: value, style: style))
                    }
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.35), value: depth)
            }
            .modifier(PhoneNavigationClip())
            .background(_PhoneNavigationLevel.pageBackground(grouped: false, sheet: isSheet, custom: customBackground, glass: glass))
            .transformPreference(NavigationBackKey.self) { nested in
                if depth > 0 { nested.append(.path(path, destinations)) }
            }
            .environment(\.navigationContext, context)
        } else {
            desktopStack(path: path, depth: depth)
                .environment(\.navigationContext, context)
        }
    }

    private func destination(for value: AnyHashable) -> AnyView {
        destinations.view(for: value) ?? AnyView(Text("No destination for \(String(describing: value.base))"))
    }

    private func desktopStack(path: Binding<[AnyHashable]>, depth: Int) -> some View {
        // macOS: titles go to the window title and toolbar items (plus a back button) to the
        // window toolbar; only the visible level contributes. Like SwiftUI, a stack without
        // toolbar items keeps the plain title bar, and each level centers its content.
        let values = path.wrappedValue
        let crossFading = values.last.map { destinations.transition(for: $0, at: depth - 1) } == .crossFade && !reduceMotion
        return ZStack {
            level(0, content: AnyView(root), depth: depth, showPrevious: crossFading)
            ForEach(Array(values.enumerated()), id: \.offset) { index, value in
                let page = destination(for: value)
                level(index + 1, content: page, depth: depth, showPrevious: crossFading)
                    .environment(\.dismiss, DismissAction { if path.wrappedValue.count > index { path.wrappedValue.removeLast(path.wrappedValue.count - index) } })
                    .environment(\.isPresented, true)
                    .modifier(NavigationTransitionRecorder(destinations: destinations, path: path, index: index, value: value,
                                                           style: page.navigationTransitionStyle ?? .automatic))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .transformPreference(ToolbarItemsKey.self) { items in
            guard depth > 0 else { return }
            let back = ToolbarButton(systemImage: "chevron.backward", help: "Back", action: { path.wrappedValue.removeLast() })
            items.insert(ToolbarEntry(id: "navigation.back", placement: .navigation, content: AnyView(EmptyView()), environment: EnvironmentValues(), button: back), at: 0)
        }
    }

    private func phoneLevel(_ index: Int, content: AnyView, depth: Int, proxy: GeometryProxy,
                            style: NavigationTransitionStyle, zoom: AnyTransition?,
                            covering: NavigationTransitionStyle?, coveredBy: MatchKey?) -> some View {
        let active = index == depth
        let width = proxy.size.width
        let sides = proxy.safeAreaInsets
        let maxWidth: CGFloat = sides.leading > 0 || sides.trailing > 0 ? .infinity : 700
        let path = self.path
        let pop: @MainActor () -> Void = {
            guard path.wrappedValue.count == index else { return }
            path.wrappedValue.removeLast()
        }
        let progress = reduceMotion ? 0 : destinations.backOffset * (direction == .rightToLeft ? -1 : 1)
        let revealed = index == depth - 1 ? abs(progress) : 0
        let offset = active ? width * progress : (covering?.retainsSourcePosition == true ? 0 : -width * 0.3 * (1 - revealed))
        let slide = AnyTransition.move(edge: direction == .rightToLeft ? .leading : .trailing)
        let transition = zoom ?? (style.retainsSourcePosition ? .opacity : slide)
        return _PhoneNavigationLevel(content: content, pop: index == 0 ? nil : pop, inlineByDefault: isPresented)
            .environment(\.navigationMatchScope, NavigationMatchScope(registry: matchRegistry, page: index, coveredBy: reduceMotion ? nil : coveredBy))
            .environment(\.mountedNavigationTransition, index == 0 || style == .custom ? nil : style)
            .frame(maxWidth: maxWidth, maxHeight: .infinity)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .backgroundPreferenceValue(PhoneGroupedListKey.self) { grouped in
                Rectangle().fill(_PhoneNavigationLevel.pageBackground(grouped: grouped, sheet: isSheet, custom: customBackground, glass: glass))
                    .ignoresSafeArea()
            }
            .transformPreference(PhoneGroupedListKey.self) { $0 = false }
            // A transparent destination leaves the previous page visible through it.
            .opacity(glass && !active ? revealed : 1)
            .allowsHitTesting(active)
            .modifier(EdgePop(index: index, width: width, direction: direction, pop: pop))
            .accessibilityHidden(!active)
            .transformEnvironment(\.navigationPageCovered) { $0 = $0 || !active }
            .transformPreference(NavigationBackKey.self) { if !active { $0 = [] } }
            .transformPreference(TabScrollOffsetKey.self) { if !active { $0 = nil } }
            .offset(x: offset)
            .modifier(_TransitionModifier(transition: transition, followsTransitionUpdates: style.source != nil))
            ._unsupported(!reduceMotion && style.source != nil && zoom == nil, "navigationTransition zoom without a unique visible source")
    }

    private func level(_ index: Int, content: AnyView, depth: Int, showPrevious: Bool) -> some View {
        let crossFade = index > 0 && content.navigationTransitionStyle == .crossFade
        let transition: AnyTransition = crossFade && !reduceMotion ? .opacity.animation(.easeInOut(duration: 0.25)) : .opacity
        return content
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(index == depth || (showPrevious && index == depth - 1) ? 1 : 0)
            .allowsHitTesting(index == depth)
            .accessibilityHidden(index != depth)
            .environment(\.mountedNavigationTransition, crossFade ? .crossFade : nil)
            .transformPreference(NavigationTitleKey.self) { if index != depth { $0 = nil } }
            .transformPreference(ToolbarItemsKey.self) { if index != depth { $0 = [] } }
            .transition(transition)
    }
}

private struct NavigationTransitionRecorder: ViewModifier {
    let destinations: NavigationDestinations
    let path: Binding<[AnyHashable]>
    let index: Int
    let value: AnyHashable
    let style: NavigationTransitionStyle

    func body(content: Content) -> some View {
        content
            .onChange(of: style, initial: true) { _, style in
                if isCurrent { destinations.recordTransition(style, for: value, at: index) }
            }
            .onDisappear {
                if !isCurrent { destinations.discardTransition(for: value, at: index) }
            }
    }

    private var isCurrent: Bool {
        let values = path.wrappedValue
        return values.indices.contains(index) && values[index] == value
    }
}

public struct NavigationLink<Label: View, Destination: View>: View {
    let label: Label
    let value: AnyHashable?
    let destination: Destination?
    @Environment(\.navigationContext) private var context
    @Environment(\.listContext) private var listContext
    @Environment(\.layoutDirection) private var direction
    @Environment(\.phoneListLinkMetrics) private var rowMetrics
    @Environment(\.navigationLinkIndicatorVisibility) private var indicator

    public init(@ViewBuilder destination: () -> Destination, @ViewBuilder label: () -> Label) {
        self.label = label()
        self.destination = destination()
        self.value = nil
    }

    public init(destination: Destination, @ViewBuilder label: () -> Label) {
        self.label = label()
        self.destination = destination
        self.value = nil
    }

    public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        guard inputs.flattensSections, AnyAttribute.withoutDependencies({ inputs.environment.value.interfaceFamily == .phone }) else {
            return .unary(view: view, inputs: inputs)
        }
        var traits = ViewTraits()
        traits[PhoneListLinkKey.self] = Attribute(inputs.subgraph, value: true)
        let element = ViewListElement(traits: traits) { placement in
            var child = inputs.instantiate(placement)
            // Keep the link's own modifiers, but take the cell dimensions from the row wrapper.
            child.environment = Attribute<EnvironmentValues>(placement.subgraph) {
                var environment = inputs.environment.value
                environment.phoneListLinkMetrics = placement.environment.value.phoneListLinkMetrics
                return environment
            }
            return Self._makeView(view: view, inputs: child)
        }
        return _ViewListOutputs(list: ViewList(element: element))
    }

    private func activate() {
        if let value { context?.push(value) } else if let destination { _ = context?.pushView(AnyView(destination)) }
    }

    public var body: some View {
        if listContext?.style.isPhone == true {
            Button { activate() } label: {
                label
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.trailing, indicator == .hidden ? 0 : 22)
                    .overlay(alignment: .trailing) {
                        if indicator != .hidden { disclosureIndicator.frame(width: PhoneMetrics.linkAccessoryWidth) }
                    }
                    .padding(rowMetrics?.insets ?? EdgeInsets())
                    .frame(maxWidth: .infinity, minHeight: rowMetrics?.minimumHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else if listContext != nil {
            // A list row (macOS list rows show no disclosure chevron).
            Button { activate() } label: {
                HStack {
                    label
                    Spacer(minLength: 0)
                    if indicator == .visible { disclosureIndicator }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        } else {
            // Outside lists, a navigation link is a regular button.
            Button { activate() } label: {
                if indicator == .visible {
                    HStack {
                        label
                        disclosureIndicator
                    }
                } else { label }
            }
        }
    }

    private var disclosureIndicator: some View {
        PhoneLinkChevron()
            .stroke(Color.secondary.opacity(0.5), style: StrokeStyle(
                lineWidth: PhoneMetrics.linkStroke, lineCap: .round, lineJoin: .round))
            .frame(width: PhoneMetrics.linkChevron.width, height: PhoneMetrics.linkChevron.height)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

extension NavigationLink where Destination == Never {
    public init<P: Hashable>(value: P?, @ViewBuilder label: () -> Label) {
        self.label = label()
        self.value = value.map { AnyHashable($0) }
        self.destination = nil
    }
}

extension NavigationLink where Label == Text, Destination == Never {
    @_disfavoredOverload public init<S: StringProtocol, P: Hashable>(_ title: S, value: P?) {
        self.init(value: value) { Text(title) }
    }
}

extension NavigationLink where Label == Text {
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, @ViewBuilder destination: () -> Destination) {
        self.init(destination: destination) { Text(title) }
    }
}

public struct _NavigationDestinationModifier<D: Hashable, Destination: View>: ViewModifier {
    let destination: (D) -> Destination
    public typealias Body = Never

    public static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let environment = inputs.environment
        let builder = Attribute<(Any) -> AnyView>(inputs.subgraph, isEqual: GraphComparison.never) {
            let make = modifier.attribute.value.destination
            return { value in AnyView(make(value as! D)) }
        }
        if let context = AnyAttribute.withoutDependencies({ environment.value.navigationContext }) {
            context.destinations.builders[ObjectIdentifier(D.self)] = (D.self, builder)
        }
        return body(inputs)
    }
}

extension View {
    public func navigationDestination<D: Hashable, C: View>(for data: D.Type, @ViewBuilder destination: @escaping (D) -> C) -> some View {
        modifier(_NavigationDestinationModifier(destination: destination))
    }

    public func navigationDestination<V: View>(isPresented: Binding<Bool>, @ViewBuilder destination: () -> V) -> some View {
        let content = destination()
        let item = Binding<Bool?>(get: { isPresented.wrappedValue ? true : nil }, set: { isPresented.wrappedValue = $0 != nil })
        return modifier(_PresentedDestinationModifier(item: item, destination: { _ in content }))
    }

    public func navigationDestination<D: Hashable, C: View>(item: Binding<D?>, @ViewBuilder destination: @escaping (D) -> C) -> some View {
        modifier(_PresentedDestinationModifier(item: item, destination: destination))
    }
}

/// `navigationDestination(isPresented:)` / `(item:)`: pushes onto the enclosing stack while the
/// binding is set, pops when it is cleared, and clears it when the pushed level is popped.
struct _PresentedDestinationModifier<D: Hashable, C: View>: ViewModifier {
    let item: Binding<D?>
    let destination: (D) -> C
    @Environment(\.navigationContext) private var context
    @State private var pushed: AnyHashable?

    func body(content: Content) -> some View {
        let item = self.item
        let destination = self.destination
        content
            .onChange(of: item.wrappedValue != nil, initial: true) { _, presented in
                guard let context else { return }
                if presented, pushed == nil {
                    pushed = context.pushView(AnyView(_PresentedDestination(item: item, destination: destination)))
                } else if !presented, let id = pushed {
                    pushed = nil
                    context.pop(id)
                }
            }
            .sheet(isPresented: Binding(get: { context == nil && item.wrappedValue != nil }, set: { if !$0 { item.wrappedValue = nil } })) {
                _PresentedDestination(item: item, destination: destination)
            }
    }
}

struct _PresentedDestination<D: Hashable, C: View>: View {
    let item: Binding<D?>
    let destination: (D) -> C

    var body: some View {
        let item = self.item
        if let value = item.wrappedValue {
            destination(value).onDisappear { item.wrappedValue = nil }
        }
    }
}

// MARK: - NavigationSplitView

public enum NavigationSplitViewVisibility: Codable, Hashable, Sendable { case automatic, all, doubleColumn, detailOnly }

public struct NavigationSplitView<Sidebar: View, Content: View, Detail: View>: View {
    let sidebar: Sidebar
    let content: Content?
    let detail: Detail
    let columnVisibility: Binding<NavigationSplitViewVisibility>?
    let compactColumn: Binding<NavigationSplitViewColumn>?
    @State private var sidebarWidth: CGFloat = 144  // SwiftUI's default sidebar column width on macOS
    @State private var contentWidth: CGFloat = 200  // SwiftUI's default content column width
    @State private var internalVisibility = NavigationSplitViewVisibility.automatic
    @State private var internalCompactColumn = NavigationSplitViewColumn.sidebar

    init(
        columns: Binding<NavigationSplitViewVisibility>?, compact: Binding<NavigationSplitViewColumn>?, sidebar: Sidebar,
        content: Content?, detail: Detail
    ) {
        self.sidebar = sidebar
        self.content = content
        self.detail = detail
        self.columnVisibility = columns
        self.compactColumn = compact
    }

    public init(@ViewBuilder sidebar: () -> Sidebar, @ViewBuilder content: () -> Content, @ViewBuilder detail: () -> Detail) {
        self.init(columns: nil, compact: nil, sidebar: sidebar(), content: content(), detail: detail())
    }

    public init(columnVisibility: Binding<NavigationSplitViewVisibility>, @ViewBuilder sidebar: () -> Sidebar, @ViewBuilder content: () -> Content, @ViewBuilder detail: () -> Detail) {
        self.init(columns: columnVisibility, compact: nil, sidebar: sidebar(), content: content(), detail: detail())
    }

    /// The compact column is the one that shows while the split view is collapsed into a stack: in a window with a
    /// compact width (a phone's), never on the desktop.
    public init(
        columnVisibility: Binding<NavigationSplitViewVisibility>, preferredCompactColumn: Binding<NavigationSplitViewColumn>,
        @ViewBuilder sidebar: () -> Sidebar, @ViewBuilder content: () -> Content, @ViewBuilder detail: () -> Detail
    ) {
        self.init(columns: columnVisibility, compact: preferredCompactColumn, sidebar: sidebar(), content: content(), detail: detail())
    }

    public init(
        preferredCompactColumn: Binding<NavigationSplitViewColumn>, @ViewBuilder sidebar: () -> Sidebar,
        @ViewBuilder content: () -> Content, @ViewBuilder detail: () -> Detail
    ) {
        self.init(columns: nil, compact: preferredCompactColumn, sidebar: sidebar(), content: content(), detail: detail())
    }

    private var visibility: Binding<NavigationSplitViewVisibility> { columnVisibility ?? $internalVisibility }
    @Environment(\._controlDesign) private var design
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.interfaceFamily) private var family

    public var body: some View {
        let configuration = NavigationSplitViewStyleConfiguration { style in
            AnyView(builtInBody(style: style))
        }
        return _StyledView(configuration: configuration) { configuration in
            AutomaticNavigationSplitViewStyle().makeBody(configuration: configuration)
        }
    }

    @ViewBuilder private func builtInBody(style: NavigationSplitViewStyleKind) -> some View {
        if widthClass == .compact {
            collapsed
        } else if family == .phone {
            PhoneSplitColumns(sidebar: sidebar, content: content, detail: detail, visibility: visibility.wrappedValue,
                              prominentDetail: style == .prominentDetail)
        } else {
            columns
        }
    }

    /// One column at a time, as in a stack: the sidebar, over it the content (with three columns) and the detail, each
    /// with a way back to the one below. What isn't pushed doesn't exist, as on iOS.
    private var collapsed: some View {
        let column = compactColumn ?? $internalCompactColumn
        let shown = column.wrappedValue
        return ZStack {
            compactLevel(sidebar.environment(\.isSidebarColumn, true), isTop: shown == .sidebar)
            if let content, shown != .sidebar {
                compactLevel(content, isTop: shown == .content)
                    .modifier(_CompactColumnBack { column.wrappedValue = .sidebar })
            }
            if shown == .detail {
                compactLevel(ZStack { detail }, isTop: true)
                    .modifier(_CompactColumnBack { [hasContent = content != nil] in column.wrappedValue = hasContent ? .content : .sidebar })
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.default, value: shown)
    }

    private func compactLevel<Column: View>(_ column: Column, isTop: Bool) -> some View {
        column
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.background)
            .allowsHitTesting(isTop)
            .accessibilityHidden(!isTop)
            .transformEnvironment(\.navigationPageCovered) { $0 = $0 || !isTop }
            .transformPreference(NavigationTitleKey.self) { if !isTop { $0 = nil } }
            .transformPreference(ToolbarItemsKey.self) { if !isTop { $0 = [] } }
            .transition(.move(edge: .trailing))
    }

    private var columns: some View {
        let visibility = self.visibility
        let visible = visibility.wrappedValue
        let showsSidebar = visible != .detailOnly && (content == nil || visible != .doubleColumn)
        let showsContent = content != nil && visible != .detailOnly
        let detailColumn = ZStack { detail }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .transformPreference(NavigationTitleKey.self) { if showsContent { $0 = nil } }
        return HStack(spacing: 0) {
            leadingColumns(sidebar: showsSidebar, content: showsContent)
            detailColumn
        }
        .transformPreference(NavigationChromeKey.self) { chrome in
            chrome.hasSidebar = true
            chrome.wantsToolbar = true
            chrome.sidebarWidth = showsSidebar ? sidebarWidth : 0
            chrome.isSidebarVisible = showsSidebar
            chrome.toggleSidebar = {
                withAnimation(.default) {
                    visibility.wrappedValue = showsSidebar ? (content == nil ? .detailOnly : .doubleColumn) : .all
                }
            }
        }
    }

    @ViewBuilder private func leadingColumns(sidebar showsSidebar: Bool, content showsContent: Bool) -> some View {
        if showsSidebar {
            sidebar
                .environment(\.isSidebarColumn, true)
                .frame(width: sidebarWidth)
                .frame(maxHeight: .infinity)
                .background(design == .classic ? Color.classicSidebar : Color.sidebarBackground)
                .onPreferenceChange(ColumnWidthKey.self) { if let width = $0 { sidebarWidth = width } }
                .transformPreference(NavigationTitleKey.self) { $0 = nil }
                .transformPreference(ToolbarItemsKey.self) { items in
                    for index in items.indices { items[index].isSidebarItem = true }
                }
                .transition(.move(edge: .leading))
            _SplitDivider()
        }
        if showsContent, let content {
            content
                .frame(width: contentWidth)
                .frame(maxHeight: .infinity)
                .onPreferenceChange(ColumnWidthKey.self) { if let width = $0 { contentWidth = width } }
            _SplitDivider()
        }
    }
}

/// The way back from a pushed column of a collapsed split view: `dismiss`, and the toolbar's Back button unless a stack
/// in the column has one of its own.
struct _CompactColumnBack: ViewModifier {
    let back: @MainActor () -> Void

    func body(content: Content) -> some View {
        let back = self.back
        content
            .environment(\.dismiss, DismissAction { back() })
            .environment(\.isPresented, true)
            .transformPreference(ToolbarItemsKey.self) { items in
                guard !items.contains(where: { $0.id == "navigation.back" }) else { return }
                let button = ToolbarButton(systemImage: "chevron.backward", help: "Back", action: { back() })
                items.insert(ToolbarEntry(id: "navigation.back", placement: .navigation, content: AnyView(EmptyView()), environment: EnvironmentValues(), button: button), at: 0)
            }
    }
}

/// NSSplitView's thin divider (black in dark mode).
struct _SplitDivider: View {
    var body: some View {
        Rectangle().fill(Color.splitDivider).frame(width: 1)
    }
}

extension NavigationSplitView where Content == EmptyView {
    public init(@ViewBuilder sidebar: () -> Sidebar, @ViewBuilder detail: () -> Detail) {
        self.init(columns: nil, compact: nil, sidebar: sidebar(), content: nil, detail: detail())
    }

    public init(columnVisibility: Binding<NavigationSplitViewVisibility>, @ViewBuilder sidebar: () -> Sidebar, @ViewBuilder detail: () -> Detail) {
        self.init(columns: columnVisibility, compact: nil, sidebar: sidebar(), content: nil, detail: detail())
    }

    public init(columnVisibility: Binding<NavigationSplitViewVisibility>, preferredCompactColumn: Binding<NavigationSplitViewColumn>, @ViewBuilder sidebar: () -> Sidebar, @ViewBuilder detail: () -> Detail) {
        self.init(columns: columnVisibility, compact: preferredCompactColumn, sidebar: sidebar(), content: nil, detail: detail())
    }

    public init(preferredCompactColumn: Binding<NavigationSplitViewColumn>, @ViewBuilder sidebar: () -> Sidebar, @ViewBuilder detail: () -> Detail) {
        self.init(columns: nil, compact: preferredCompactColumn, sidebar: sidebar(), content: nil, detail: detail())
    }
}

/// A column of a `NavigationSplitView` (`preferredCompactColumn`).
public struct NavigationSplitViewColumn: Hashable, Sendable {
    let id: Int
    public static let sidebar = NavigationSplitViewColumn(id: 0)
    public static let content = NavigationSplitViewColumn(id: 1)
    public static let detail = NavigationSplitViewColumn(id: 2)
}

/// Legacy NavigationView: behaves like a NavigationStack.
public struct NavigationView<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }
    public var body: some View { NavigationStack { content } }
}

/// Inset the centerline by half the stroke to keep the round ends in the accessory box.
private struct PhoneLinkChevron: Shape {
    // The Shape renderer mirrors this path in right-to-left environments.
    func path(in rect: CGRect) -> Path {
        let inset = PhoneMetrics.linkStroke / 2
        let box = rect.insetBy(dx: inset, dy: inset)
        return Path {
            $0.move(to: CGPoint(x: box.minX, y: box.minY))
            $0.addLine(to: CGPoint(x: box.maxX, y: box.midY))
            $0.addLine(to: CGPoint(x: box.minX, y: box.maxY))
        }
    }
}

/// One gate per pushed page. Covered pages keep their delegate when another page is pushed.
@MainActor
public final class _InteractivePop {
    public weak var recognizer: (any _PopGesture)?
}

@MainActor
public protocol _PopGesture: AnyObject {
    func _shouldBegin() -> Bool
}

private struct PopKey: EnvironmentKey {
    static let defaultValue: _InteractivePop? = nil
}

extension EnvironmentValues {
    @MainActor public var _navigationPages: [AnyView]? { navigationContext?.pages() }
    public var _interactivePop: _InteractivePop? {
        get { self[PopKey.self] }
        set { self[PopKey.self] = newValue }
    }
}

private struct EdgePop: ViewModifier {
    let index: Int
    let width: CGFloat
    let direction: LayoutDirection
    let pop: @MainActor () -> Void
    @State private var gate = _InteractivePop()

    func body(content: Content) -> some View {
        content.environment(\._interactivePop, gate)
            .simultaneousGesture(DragGesture().onEnded { drag in
                let rtl = direction == .rightToLeft
                let inset = rtl ? width - drag.startLocation.x : drag.startLocation.x
                let distance = rtl ? -drag.translation.width : drag.translation.width
                guard inset >= 0, inset <= 24, distance >= 60, distance > abs(drag.translation.height),
                      gate.recognizer?._shouldBegin() != false else { return }
                pop()
            }, isEnabled: index > 0)
    }
}
