import Foundation

public enum TabBarMinimizeBehavior: Hashable, Sendable {
    case automatic, never, onScrollDown, onScrollUp

    var direction: ScrollMinimizationDirection? {
        switch self {
        case .onScrollDown: .down
        case .onScrollUp: .up
        case .automatic, .never: nil
        }
    }
}

public enum TabViewBottomAccessoryPlacement: Hashable, Sendable { case expanded, inline }
public enum TabSearchActivation: Hashable, Sendable { case automatic, searchTabSelection }
public enum TabBarPlacement: Hashable, Sendable { case bottomBar, ornament, pageIndicator, sidebar, topBar }
public enum AdaptableTabBarPlacement: Hashable, Sendable { case automatic, sidebar, tabBar }

public struct TabViewCustomization: Codable, Equatable, Sendable {
    public struct TabCustomization: Codable, Equatable, Sendable {
        public var sidebarVisibility = Visibility.automatic
        public var tabBarVisibility = Visibility.automatic

        enum CodingKeys: String, CodingKey { case sidebarVisibility, tabBarVisibility }

        public init() {}

        public init(from decoder: any Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            func decode(_ key: CodingKeys) throws -> Visibility {
                switch try container.decodeIfPresent(String.self, forKey: key) {
                case "visible": .visible
                case "hidden": .hidden
                default: .automatic
                }
            }
            sidebarVisibility = try decode(.sidebarVisibility)
            tabBarVisibility = try decode(.tabBarVisibility)
        }

        public func encode(to encoder: any Encoder) throws {
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encode(sidebarVisibility == .visible ? "visible" : sidebarVisibility == .hidden ? "hidden" : nil,
                                 forKey: .sidebarVisibility)
            try container.encode(tabBarVisibility == .visible ? "visible" : tabBarVisibility == .hidden ? "hidden" : nil,
                                 forKey: .tabBarVisibility)
        }
    }

    public struct SectionCustomization: Codable, Equatable, Sendable {
        public var tabOrder: [String]?
        public mutating func resetTabOrder() { tabOrder = nil }
    }

    private var tabs: [String: TabCustomization] = [:]
    private var sections: [String: SectionCustomization] = [:]

    public init() {}

    public subscript(tab id: String) -> TabCustomization {
        get { tabs[id] ?? TabCustomization() }
        set { tabs[id] = newValue == TabCustomization() ? nil : newValue }
    }

    public subscript(section id: String) -> SectionCustomization {
        get { sections[id] ?? SectionCustomization() }
        set { sections[id] = newValue.tabOrder == nil ? nil : newValue }
    }

    public subscript(sidebarVisibility id: String) -> Visibility {
        get { self[tab: id].sidebarVisibility }
        set { self[tab: id].sidebarVisibility = newValue }
    }

    public subscript(sectionID id: String) -> [String]? {
        get { self[section: id].tabOrder }
        set { self[section: id].tabOrder = newValue }
    }

    public mutating func resetSectionOrder() { sections.removeAll() }
    public mutating func resetSectionOrder(for sectionID: String) { sections[sectionID] = nil }
    public mutating func resetVisibility() { tabs.removeAll() }
}

private struct TabViewConfiguration {
    var minimize = TabBarMinimizeBehavior.automatic
    var searchActivation = TabSearchActivation.automatic
    var placement = AdaptableTabBarPlacement.automatic
    var accessory: AnyView?
    var customization: Binding<TabViewCustomization>?
}

private enum TabViewConfigurationKey: EnvironmentKey {
    static var defaultValue: TabViewConfiguration { TabViewConfiguration() }
}

private enum TabBottomAccessoryPlacementKey: EnvironmentKey {
    static var defaultValue: TabViewBottomAccessoryPlacement? { nil }
}

private enum ActiveTabBarPlacementKey: EnvironmentKey {
    static var defaultValue: TabBarPlacement? { nil }
}

private enum TabBarShowsSectionsKey: EnvironmentKey {
    static let defaultValue = false
}

private enum TabPageActivityKey: EnvironmentKey {
    static var defaultValue: Attribute<Bool>? { nil }
}

extension EnvironmentValues {
    fileprivate var tabViewConfiguration: TabViewConfiguration {
        get { self[TabViewConfigurationKey.self] }
        set { self[TabViewConfigurationKey.self] = newValue }
    }

    public internal(set) var tabViewBottomAccessoryPlacement: TabViewBottomAccessoryPlacement? {
        get { self[TabBottomAccessoryPlacementKey.self] }
        set { self[TabBottomAccessoryPlacementKey.self] = newValue }
    }

    public internal(set) var tabBarPlacement: TabBarPlacement? {
        get { self[ActiveTabBarPlacementKey.self] }
        set { self[ActiveTabBarPlacementKey.self] = newValue }
    }

    public internal(set) var isTabBarShowingSections: Bool {
        get { self[TabBarShowsSectionsKey.self] }
        set { self[TabBarShowsSectionsKey.self] = newValue }
    }

    var tabPageActivity: Attribute<Bool>? {
        get { self[TabPageActivityKey.self] }
        set { self[TabPageActivityKey.self] = newValue }
    }
}

extension View {
    public func tabBarMinimizeBehavior(_ behavior: TabBarMinimizeBehavior) -> some View {
        transformEnvironment(\.tabViewConfiguration) { $0.minimize = behavior }
    }

    public func tabViewBottomAccessory<C: View>(@ViewBuilder content: () -> C) -> some View {
        tabViewBottomAccessory(isEnabled: true, content: content)
    }

    public func tabViewBottomAccessory<C: View>(isEnabled: Bool, @ViewBuilder content: () -> C) -> some View {
        let accessory = isEnabled ? AnyView(content()) : nil
        return transformEnvironment(\.tabViewConfiguration) { $0.accessory = accessory }
    }

    public func tabViewCustomization(_ customization: Binding<TabViewCustomization>) -> some View {
        transformEnvironment(\.tabViewConfiguration) { $0.customization = customization }
    }

    public func tabViewSearchActivation(_ activation: TabSearchActivation) -> some View {
        transformEnvironment(\.tabViewConfiguration) { $0.searchActivation = activation }
    }

    public func defaultTabBarPlacement(_ defaultPlacement: AdaptableTabBarPlacement) -> some View {
        transformEnvironment(\.tabViewConfiguration) { $0.placement = defaultPlacement }
    }

    public func defaultAdaptableTabBarPlacement(_ defaultPlacement: AdaptableTabBarPlacement = .automatic) -> some View {
        defaultTabBarPlacement(defaultPlacement)
    }
}

struct TabSearchRoute: Equatable {
    let selected: TabIdentity?
    let hasSearchTab: Bool
    let showsInSelectedTab: Bool
    let activation: TabSearchActivation
}

enum TabSearchRouteKey: PreferenceKey {
    static var defaultValue: TabSearchRoute? { nil }
    static func reduce(value: inout TabSearchRoute?, nextValue: () -> TabSearchRoute?) {
        if value == nil { value = nextValue() }
    }
}

enum TabScrollOffsetKey: PreferenceKey {
    static let defaultValue: ScrollOffsetSource? = nil
    static func reduce(value: inout ScrollOffsetSource?, nextValue: () -> ScrollOffsetSource?) {
        if value == nil { value = nextValue() }
    }
}

struct _TabPresentation: View {
    let nodes: [TabNode]
    let selection: SelectionContext?
    @Environment(\.tabViewStyle) private var style
    @Environment(\.tabViewConfiguration) private var configuration
    @Environment(\._tabSidebarExtras) private var sidebarExtras
    @Environment(\.interfaceFamily) private var family
    @Environment(\.layoutDirection) private var direction
    @Environment(\.pageTabIndexMode) private var pageIndexMode
    @Environment(\.pageIndexBackgroundMode) private var pageBackgroundMode
    @State private var selectedID: TabIdentity?
    @State private var visited: Set<TabIdentity> = []
    @State private var minimization = BarScrollMinimization()
    @State private var lastOffset: CGFloat?

    private var placement: TabBarPlacement {
        if style == .page { return .pageIndicator }
        if style == .sidebarAdaptable {
            if configuration.placement == .sidebar || (configuration.placement == .automatic && family == .desktop) { return .sidebar }
        }
        return family == .phone ? .bottomBar : .topBar
    }

    private var customizablePlacement: AdaptableTabBarPlacement { placement == .sidebar ? .sidebar : .tabBar }
    private var canMinimize: Bool { placement == .bottomBar && configuration.minimize.direction != nil }
    private var minimized: Bool { canMinimize && minimization.minimized }

    var body: some View {
        let customization = configuration.customization?.wrappedValue ?? TabViewCustomization()
        let visible = arranged(nodes, using: customization)
        let tabs = visible.flatMap(\.tabs)
        let selected = tabs.first { tab in
            if let selection { return selection.isSelected(tab.value) }
            return tab.id == selectedID
        } ?? tabs.first
        let search = tabs.first { $0.role == .search }
        let route = TabSearchRoute(selected: selected?.id, hasSearchTab: search != nil,
                                   showsInSelectedTab: search == nil || search?.id == selected?.id,
                                   activation: configuration.searchActivation)
        let page = pages(tabs, selected: selected?.id)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .modifier(ScrollOffsetObserver<ScrollOffsetKey> { y in if let y { recordScroll(y) } })
        .modifier(ScrollOffsetObserver<TabScrollOffsetKey> { y in if let y { recordScroll(y) } })

        return Group {
            switch placement {
            case .sidebar:
                HStack(spacing: 0) {
                    VStack(alignment: .leading, spacing: 8) {
                        if let toolbar = sidebarExtras.toolbar { toolbar }
                        if let header = sidebarExtras.header { header }
                        ScrollView {
                            TabSidebar(nodes: visible, selected: selected?.id, select: select)
                        }
                        if let footer = sidebarExtras.footer { footer }
                        if let binding = configuration.customization { TabCustomizationMenu(nodes: nodes, binding: binding, placement: .sidebar) }
                        if let bottom = sidebarExtras.bottomBar { bottom }
                    }
                    .padding(10)
                    .frame(width: 180, alignment: .topLeading)
                    Divider()
                    pageWithAccessory(page)
                }
            case .bottomBar:
                page.safeAreaInset(edge: .bottom, spacing: 0) {
                    phoneBar(tabs: tabs, selected: selected, search: search)
                }
            case .pageIndicator:
                pageWithAccessory(pager(tabs: tabs, selected: selected))
            case .topBar, .ornament:
                VStack(spacing: 0) {
                    HStack(spacing: 4) {
                        ForEach(tabs) { tab in tabButton(tab, selected: selected?.id, sidebar: false) }
                        if let binding = configuration.customization { TabCustomizationMenu(nodes: nodes, binding: binding, placement: .tabBar) }
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, style == .grouped ? 4 : 0)
                    .background(style == .grouped ? RoundedRectangle(cornerRadius: 8).fill(Color.gray.opacity(0.12)) : nil)
                    .padding(.top, style == .grouped ? 6 : 0)
                    if style != .grouped { Divider() }
                    pageWithAccessory(page)
                }
            }
        }
        .environment(\.tabBarPlacement, placement)
        .environment(\.isTabBarShowingSections, placement == .sidebar && visible.contains { if case .section = $0 { return true }; return false })
        .environment(\.tabViewConfiguration, TabViewConfiguration())
        .preference(key: TabSearchRouteKey.self, value: route)
        .transformPreference(ScrollOffsetKey.self) { $0 = nil }
        .transformPreference(TabScrollOffsetKey.self) { $0 = nil }
        .onChange(of: selected?.id, initial: true) { _, selected in
            if let selected, case .structure = selected { visited.insert(selected) }
            lastOffset = nil
            minimization = BarScrollMinimization()
        }
        .onChange(of: configuration.minimize) { _, _ in recordScroll(lastOffset) }
        ._unsupported(configuration.minimize.direction != nil && placement != .bottomBar, "tabBarMinimizeBehavior requires a phone bottom tab bar")
    }

    private func pages(_ tabs: [TabEntry], selected: TabIdentity?) -> some View {
        let mounted = tabs.filter { $0.id == selected || visited.contains($0.id) }
        let layout = AnyLayout(TabPagesLayout(selected: mounted.firstIndex { $0.id == selected }))
        return layout {
            ForEach(mounted) { tab in
                pageContent(tab, active: tab.id == selected)
            }
        }
    }

    private func pageContent(_ tab: TabEntry, active: Bool) -> some View {
        VStack(alignment: .leading, spacing: 0) { tab.content }
            .modifier(TabPageActivityModifier(visible: active))
            .allowsHitTesting(active)
            .accessibilityHidden(!active)
            .transformPreference(NavigationTitleKey.self) { if !active { $0 = nil } }
            .transformPreference(NavigationSubtitleKey.self) { if !active { $0 = nil } }
            .transformPreference(NavigationChromeKey.self) { if !active { $0 = NavigationChrome() } }
            .transformPreference(ToolbarItemsKey.self) { if !active { $0 = [] } }
            .transformPreference(NavigationBackKey.self) { if !active { $0 = [] } }
            .transformPreference(WindowConfigurationKey.self) { if !active { $0 = WindowConfigurationKey.defaultValue } }
            .transformPreference(PreferredColorSchemeKey.self) { if !active { $0 = nil } }
            .transformPreference(ScrollOffsetKey.self) { if !active { $0 = nil } }
            .transformPreference(TabScrollOffsetKey.self) { if !active { $0 = nil } }
            .transformPreference(TabSearchRouteKey.self) { if !active { $0 = nil } }
    }

    private func recordScroll(_ offset: CGFloat?) {
        guard canMinimize else { return }
        if lastOffset != offset { lastOffset = offset }
        var next = minimization
        next.update(offset: offset, direction: configuration.minimize.direction)
        if next != minimization { minimization = next }
    }

    private func select(_ tab: TabEntry) {
        guard !tab.disabled else { return }
        if let selection { selection.select(tab.value) } else { selectedID = tab.id }
    }

    private func tabButton(_ tab: TabEntry, selected: TabIdentity?, sidebar: Bool) -> some View {
        TabButton(tab: tab, selected: selected == tab.id, sidebar: sidebar, select: select)
    }

    private func arranged(_ nodes: [TabNode], using customization: TabViewCustomization, order: [String]? = nil) -> [TabNode] {
        func configurationFor(_ node: TabNode) -> TabConfiguration {
            switch node {
            case .tab(let tab): tab.configuration
            case .section(let section): section.configuration
            }
        }
        let placement = customizablePlacement
        let reordered = nodes.enumerated().sorted { a, b in
            let left = configurationFor(a.element), right = configurationFor(b.element)
            if (left.placement == .pinned) != (right.placement == .pinned) { return left.placement == .pinned }
            let leftIndex = left.customizationID.flatMap { order?.firstIndex(of: $0) } ?? Int.max
            let rightIndex = right.customizationID.flatMap { order?.firstIndex(of: $0) } ?? Int.max
            return leftIndex == rightIndex ? a.offset < b.offset : leftIndex < rightIndex
        }
        return reordered.compactMap { item in
            let node = item.element
            let config = configurationFor(node)
            guard config.placement != .sidebarOnly || placement == .sidebar else { return nil }
            let behavior = config.customization[placement] ?? config.customization[.automatic]
            let custom = behavior == .disabled ? nil : config.customizationID.map { customization[tab: $0] }
            let persisted = placement == .sidebar ? custom?.sidebarVisibility : custom?.tabBarVisibility
            let defaultVisibility = config.visibility[placement] ?? config.visibility[.automatic]
            let visibility = persisted == nil || persisted == .automatic ? defaultVisibility : persisted
            guard visibility != .hidden || config.placement == .pinned else { return nil }
            switch node {
            case .tab(let tab): return tab.hidden ? nil : node
            case .section(var section):
                let order = section.configuration.customizationID.flatMap { customization[section: $0].tabOrder }
                section.children = arranged(section.children, using: customization, order: order)
                return section.children.isEmpty ? nil : .section(section)
            }
        }
    }

    private func phoneBar(tabs: [TabEntry], selected: TabEntry?, search: TabEntry?) -> some View {
        let prominent = tabs.first { $0.role == .prominent } ?? search
        let layout = minimized ? AnyLayout(_HStackLayout(spacing: 8)) : AnyLayout(_VStackLayout(spacing: 4))
        return layout {
            accessory(minimized ? .inline : .expanded)
            HStack(spacing: 8) {
                HStack(spacing: 0) {
                    if minimized, let selected {
                        Button {
                            minimization = BarScrollMinimization()
                            recordScroll(lastOffset)
                        } label: {
                            selected.label.labelStyle(.iconOnly).frame(width: 48, height: 48)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Show all tabs")
                    } else {
                        ForEach(tabs.filter { $0.id != prominent?.id }) { tab in
                            tabButton(tab, selected: selected?.id, sidebar: false)
                                .frame(maxWidth: .infinity)
                        }
                        if let binding = configuration.customization {
                            TabCustomizationMenu(nodes: nodes, binding: binding, placement: .tabBar)
                                .padding(.horizontal, 4)
                        }
                    }
                }
                .background { PhoneBarCapsule() }
                if let prominent, !minimized || prominent.id != selected?.id {
                    tabButton(prominent, selected: selected?.id, sidebar: false)
                        .frame(minWidth: 48, minHeight: 48)
                        .background { PhoneBarCapsule() }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 4)
    }

    @ViewBuilder private func accessory(_ placement: TabViewBottomAccessoryPlacement) -> some View {
        if let accessory = configuration.accessory {
            accessory
                .environment(\.tabViewBottomAccessoryPlacement, placement)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background { PhoneBarCapsule() }
        }
    }

    private func pageWithAccessory<Page: View>(_ page: Page) -> some View {
        page.safeAreaInset(edge: .bottom, spacing: 0) { accessory(.expanded).padding(.horizontal, 16) }
    }

    private func pager(tabs: [TabEntry], selected: TabEntry?) -> some View {
        let ordered = direction == .rightToLeft ? Array(tabs.reversed()) : tabs
        let position = Binding<TabIdentity?>(get: { selected?.id }, set: { id in
            if let tab = tabs.first(where: { $0.id == id }), id != selected?.id { select(tab) }
        })
        return GeometryReader { proxy in
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(ordered) { tab in
                        pageContent(tab, active: tab.id == selected?.id)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                            .id(tab.id)
                    }
                }
                .scrollTargetLayout()
            }
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: position, anchor: .center)
        }
            .overlay(alignment: .bottom) {
                if pageIndexMode == .always || (pageIndexMode == .automatic && tabs.count > 1) {
                    TabPageIndex(tabs: tabs, selected: selected?.id, backgroundMode: pageBackgroundMode, select: select)
                        .padding(.bottom, 10)
                }
            }
    }
}

private struct TabPageActivityModifier: ViewModifier {
    let visible: Bool
    typealias Body = Never

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
                          body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let parent = AnyAttribute.withoutDependencies { inputs.environment.value.tabPageActivity }
        let active = Attribute(inputs.subgraph, isEqual: { $0 == $1 }) { modifier.value.visible && parent?.value != false }
        var child = inputs
        child.environment = inputs.environment.map(inputs.subgraph) { environment in
            var environment = environment
            environment.tabPageActivity = active
            return environment
        }
        return body(child)
    }
}

private struct TabPagesLayout: Layout {
    let selected: Int?

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let ideal = selected.flatMap { subviews.indices.contains($0) ? subviews[$0].sizeThatFits(proposal) : nil } ?? .zero
        return proposal.replacingUnspecifiedDimensions(by: ideal)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        for index in subviews.indices {
            if index == selected {
                subviews[index].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
            } else {
                subviews[index].hide()
            }
        }
    }
}

private struct TabButton: View {
    let tab: TabEntry
    let selected: Bool
    let sidebar: Bool
    let select: @MainActor (TabEntry) -> Void
    @Environment(\.interfaceFamily) private var family

    var body: some View {
        let vertical = family == .phone && !sidebar
        let label = tab.label
            .labelStyle(vertical ? AnyTabLabelStyle(VerticalTabLabelStyle()) : AnyTabLabelStyle(TitleAndIconLabelStyle()))
            .frame(maxWidth: sidebar ? .infinity : nil, minHeight: vertical ? 48 : nil, alignment: sidebar ? .leading : .center)
            .padding(.horizontal, sidebar ? 8 : 10)
            .padding(.vertical, vertical ? 0 : 4)
            .overlay(alignment: .topTrailing) {
                if let badge = tab.badge {
                    badge.font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.white)
                        .padding(.horizontal, 4)
                        .background(Capsule().fill(Color.red))
                }
            }
        let button = Button { select(tab) } label: { label }
            .buttonStyle(.plain)
            .environment(\._springLoadsAutomatically, true)
            .foregroundStyle(selected && !sidebar ? Color.accentColor : Color.primary)
            .background(RoundedRectangle(cornerRadius: 6).fill(selected ? (sidebar ? Color.listSelection : Color.accentColor.opacity(0.16)) : Color.clear))
            .accessibilityAddTraits(selected ? .isSelected : [])
            .disabled(tab.disabled)
        if let decorate = tab.decorateButton {
            let decorated = decorate(AnyView(button))
            if let menu = tab.contextMenu { decorated.contextMenu { menu } } else { decorated }
        } else if let menu = tab.contextMenu {
            button.contextMenu { menu }
        } else {
            button
        }
    }
}

private struct TabCustomizationMenu: View {
    let nodes: [TabNode]
    let binding: Binding<TabViewCustomization>
    let placement: AdaptableTabBarPlacement

    var body: some View {
        let available = nodes.flatMap(\.tabs).filter { tab in
            tab.configuration.customizationID != nil && !tab.hidden && tab.configuration.placement != .pinned
                && (tab.configuration.placement != .sidebarOnly || placement == .sidebar)
                && behavior(tab.configuration) != .disabled
        }
        if !available.isEmpty {
            Menu {
                ForEach(available) { tab in
                    if let id = tab.configuration.customizationID, behavior(tab.configuration) != .reorderable {
                        let name = displayName(of: tab.label)
                        Toggle(isOn: visibility(of: tab, id: id)) { Text(name) }
                            .menuActionDismissBehavior(.disabled)
                    }
                }
                ForEach(Array(nodes.enumerated()), id: \.offset) { _, node in
                    if case .section(let section) = node, let id = section.configuration.customizationID,
                       behavior(section.configuration) != .disabled {
                        let candidates = section.children.flatMap(\.tabs).filter { tab in available.contains { $0.id == tab.id } }
                        if candidates.count > 1 {
                            Section {
                                ForEach(candidates) { tab in
                                    if let tabID = tab.configuration.customizationID {
                                        let name = displayName(of: tab.label)
                                        Button("Move \(name) to start") { move(tabID, toStartOf: id, candidates: candidates) }
                                    }
                                }
                            } header: { Text(displayName(of: section.header)) }
                        }
                    }
                }
                Divider()
                Button("Reset tab customization") {
                    binding.wrappedValue.resetVisibility()
                    binding.wrappedValue.resetSectionOrder()
                }
            } label: {
                Label("Customize tabs", systemImage: "ellipsis")
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.plain)
            .frame(minWidth: 32, minHeight: 36)
            .accessibilityLabel("Customize tabs")
        }
    }

    private func behavior(_ configuration: TabConfiguration) -> TabCustomizationBehavior {
        configuration.customization[placement] ?? configuration.customization[.automatic] ?? .automatic
    }

    private func displayName(of label: AnyView) -> String {
        if let defaultLabel = label.storage.anyView as? DefaultTabLabel, !defaultLabel.title.isEmpty { return defaultLabel.title }
        let title = MenuItems.title(of: label).0
        return title.isEmpty ? "Tab" : title
    }

    private func visibility(of tab: TabEntry, id: String) -> Binding<Bool> {
        Binding {
            let customized = binding.wrappedValue[tab: id]
            let current = placement == .sidebar ? customized.sidebarVisibility : customized.tabBarVisibility
            if current != .automatic { return current != .hidden }
            return (tab.configuration.visibility[placement] ?? tab.configuration.visibility[.automatic]) != .hidden
        } set: { visible in
            if placement == .sidebar { binding.wrappedValue[tab: id].sidebarVisibility = visible ? .visible : .hidden }
            else { binding.wrappedValue[tab: id].tabBarVisibility = visible ? .visible : .hidden }
        }
    }

    private func move(_ tabID: String, toStartOf sectionID: String, candidates: [TabEntry]) {
        let defaults = candidates.compactMap(\.configuration.customizationID)
        let saved = binding.wrappedValue[section: sectionID].tabOrder ?? []
        let existing = saved + defaults.filter { !saved.contains($0) }
        binding.wrappedValue[section: sectionID].tabOrder = [tabID] + existing.filter { $0 != tabID }
    }
}

private struct VerticalTabLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        VStack(spacing: 2) {
            configuration.icon.font(.system(size: 19))
            configuration.title.font(.system(size: 10, weight: .medium)).lineLimit(1)
        }
    }
}

private struct AnyTabLabelStyle: LabelStyle {
    let make: @MainActor (Configuration) -> AnyView

    init<S: LabelStyle>(_ style: S) { make = { AnyView(style.makeBody(configuration: $0)) } }
    func makeBody(configuration: Configuration) -> some View { make(configuration) }
}

private struct TabSidebar: View {
    let nodes: [TabNode]
    let selected: TabIdentity?
    let select: @MainActor (TabEntry) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(Array(nodes.enumerated()), id: \.offset) { _, node in
                switch node {
                case .tab(let tab): TabButton(tab: tab, selected: tab.id == selected, sidebar: true, select: select)
                case .section(let section):
                    TabSidebarSection(section: section, selected: selected, select: select).id(section.id)
                }
            }
        }
    }
}

private struct TabSidebarSection: View {
    let section: TabGroup
    let selected: TabIdentity?
    let select: @MainActor (TabEntry) -> Void
    @State private var expanded: Bool

    init(section: TabGroup, selected: TabIdentity?, select: @escaping @MainActor (TabEntry) -> Void) {
        self.section = section
        self.selected = selected
        self.select = select
        _expanded = State(initialValue: section.configuration.expansion != .collapsed)
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            TabSidebar(nodes: section.children, selected: selected, select: select)
            section.footer
        } label: {
            if let actions = section.actions {
                HStack {
                    section.header.accessibilityAddTraits(.isHeader)
                    Spacer()
                    actions
                }
            } else {
                section.header.accessibilityAddTraits(.isHeader)
            }
        }
    }
}

private struct TabPageIndex: View {
    let tabs: [TabEntry]
    let selected: TabIdentity?
    let backgroundMode: PageIndexViewStyle.BackgroundDisplayMode
    let select: @MainActor (TabEntry) -> Void
    @GestureState private var interacting = false

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(tabs.enumerated()), id: \.element.id) { index, tab in
                Button { select(tab) } label: {
                    Circle().fill(tab.id == selected ? Color.primary : Color.secondary.opacity(0.5))
                        .frame(width: 7, height: 7)
                        .frame(width: 21, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Page \(index + 1) of \(tabs.count)")
                .accessibilityAddTraits(tab.id == selected ? .isSelected : [])
            }
        }
        .padding(.horizontal, 6)
        .background {
            if backgroundMode == .always || (backgroundMode == .interactive && interacting) {
                Capsule().fill(Color.controlBackground.opacity(0.82))
            }
        }
        .simultaneousGesture(DragGesture(minimumDistance: 0).updating($interacting) { _, value, _ in value = true })
    }
}
