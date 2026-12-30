import Foundation

public enum TabRole: Hashable, Sendable { case search, prominent }
public enum TabPlacement: Hashable, Sendable { case automatic, pinned, sidebarOnly }
public enum TabSectionExpansion: Hashable, Sendable { case automatic, collapsed, expanded }
public enum TabCustomizationBehavior: Hashable, Sendable { case automatic, disabled, reorderable }

@MainActor @preconcurrency public protocol TabContent<TabValue> {
    associatedtype TabValue: Hashable
    associatedtype Body: TabContent
    var body: Body { get }
}

extension TabContent where Body == Never {
    public var body: Never { fatalError("A primitive tab has no body") }
}

extension Never: TabContent {
    public typealias TabValue = Never
}

enum TabIdentity: Hashable {
    case structure([TabPathComponent])
    case legacy(Subview.ID)
}

enum TabPathComponent: Hashable {
    case position(Int)
    case data(AnyHashable)
}

struct TabConfiguration {
    var customizationID: String?
    var placement = TabPlacement.automatic
    var expansion = TabSectionExpansion.automatic
    var visibility: [AdaptableTabBarPlacement: Visibility] = [:]
    var customization: [AdaptableTabBarPlacement: TabCustomizationBehavior] = [:]
}

struct TabEntry: Identifiable {
    let id: TabIdentity
    let value: AnyHashable?
    let role: TabRole?
    let content: AnyView
    let label: AnyView
    var configuration = TabConfiguration()
    var badge: Text?
    var contextMenu: AnyView?
    var disabled = false
    var hidden = false
}

struct TabGroup: Identifiable {
    let id: TabIdentity
    let header: AnyView
    let footer: AnyView
    var children: [TabNode]
    var configuration = TabConfiguration()
}

enum TabNode {
    case tab(TabEntry)
    case section(TabGroup)

    mutating func configure(_ update: (inout TabConfiguration) -> Void) {
        switch self {
        case .tab(var tab): update(&tab.configuration); self = .tab(tab)
        case .section(var section): update(&section.configuration); self = .section(section)
        }
    }

    var tabs: [TabEntry] {
        switch self {
        case .tab(let tab): [tab]
        case .section(let section): section.children.flatMap(\.tabs)
        }
    }
}

@MainActor private protocol TabContentPrimitive {
    func tabNodes(at path: [TabPathComponent]) -> [TabNode]
}

@MainActor private func resolveTabs(_ content: some TabContent, at path: [TabPathComponent]) -> [TabNode] {
    if let primitive = content as? any TabContentPrimitive { return primitive.tabNodes(at: path) }
    return resolveTabs(content.body, at: path)
}

public struct AnyTabContent<TabValue: Hashable>: TabContent, TabContentPrimitive {
    public typealias Body = Never
    fileprivate let resolve: @MainActor ([TabPathComponent]) -> [TabNode]

    fileprivate init(resolve: @escaping @MainActor ([TabPathComponent]) -> [TabNode]) { self.resolve = resolve }

    public init<T: TabContent>(_ content: T) where T.TabValue == TabValue {
        resolve = { resolveTabs(content, at: $0) }
    }

    fileprivate func tabNodes(at path: [TabPathComponent]) -> [TabNode] { resolve(path) }
}

@MainActor @resultBuilder public struct TabContentBuilder<TabValue: Hashable> {
    public static func buildExpression<T: TabContent>(_ content: T) -> AnyTabContent<TabValue> where T.TabValue == TabValue {
        AnyTabContent(content)
    }

    public static func buildBlock(_ parts: AnyTabContent<TabValue>...) -> AnyTabContent<TabValue> {
        AnyTabContent { path in
            parts.enumerated().flatMap { index, part in part.resolve(path + [.position(index)]) }
        }
    }

    public static func buildIf(_ content: AnyTabContent<TabValue>?) -> AnyTabContent<TabValue> {
        content ?? AnyTabContent { _ in [] }
    }

    public static func buildEither(first content: AnyTabContent<TabValue>) -> AnyTabContent<TabValue> {
        AnyTabContent { content.resolve($0 + [.position(0)]) }
    }

    public static func buildEither(second content: AnyTabContent<TabValue>) -> AnyTabContent<TabValue> {
        AnyTabContent { content.resolve($0 + [.position(1)]) }
    }

    public static func buildArray(_ parts: [AnyTabContent<TabValue>]) -> AnyTabContent<TabValue> {
        AnyTabContent { path in parts.enumerated().flatMap { index, part in part.resolve(path + [.position(index)]) } }
    }

    public static func buildLimitedAvailability(_ content: AnyTabContent<TabValue>) -> AnyTabContent<TabValue> { content }

    public struct Content<T: TabContent>: View, TabViewContentProvider where T.TabValue == TabValue {
        let content: T
        func tabNodes() -> [TabNode] { resolveTabs(content, at: []) }

        public var body: some View {
            ForEach(tabNodes().flatMap(\.tabs)) { $0.content }
        }
    }
}

@MainActor protocol TabViewContentProvider {
    func tabNodes() -> [TabNode]
}

extension Group: TabContent, TabContentPrimitive where Content: TabContent {
    public typealias TabValue = Content.TabValue

    public init(@TabContentBuilder<Content.TabValue> content: () -> Content) { self.content = content() }
    public var body: Never { fatalError("A primitive tab group has no body") }

    fileprivate func tabNodes(at path: [TabPathComponent]) -> [TabNode] { resolveTabs(content, at: path) }
}

extension ForEach: TabContent, TabContentPrimitive where Content: TabContent {
    public typealias TabValue = Content.TabValue

    public init(_ data: Data, @TabContentBuilder<TabValue> content: @escaping (Data.Element) -> Content)
    where ID == Data.Element.ID, Data.Element: Identifiable {
        self.data = data
        self.content = content
        self.identify = { $0.id }
    }

    public init(_ data: Data, id: KeyPath<Data.Element, ID>, @TabContentBuilder<TabValue> content: @escaping (Data.Element) -> Content) {
        self.init(_unchecked: data, id: id, content: content)
    }

    public var body: Never { fatalError("A primitive tab collection has no body") }

    fileprivate func tabNodes(at path: [TabPathComponent]) -> [TabNode] {
        data.flatMap { element in resolveTabs(content(element), at: path + [.data(AnyHashable(identify(element)))]) }
    }
}

public struct Tab<Value: Hashable, Content: View, Label: View>: TabContent, TabContentPrimitive {
    public typealias TabValue = Value
    public typealias Body = Never
    let value: Value?
    let role: TabRole?
    let content: Content
    let label: Label

    private init(value: Value?, role: TabRole?, content: Content, label: Label) {
        self.value = value
        self.role = role
        self.content = content
        self.label = label
    }

    public init(value: Value, role: TabRole? = nil, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.init(value: value, role: role, content: content(), label: label())
    }

    fileprivate func tabNodes(at path: [TabPathComponent]) -> [TabNode] {
        [.tab(TabEntry(id: .structure(path), value: value.map { AnyHashable($0) }, role: role,
                       content: AnyView(content), label: AnyView(label)))]
    }
}

extension Tab where Value == Never {
    public init(role: TabRole? = nil, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.init(value: nil, role: role, content: content(), label: label())
    }
}

extension Tab where Label == DefaultTabLabel {
    public init(value: Value, role: TabRole? = nil, @ViewBuilder content: () -> Content) {
        self.init(value: value, role: role, content: content(), label: DefaultTabLabel(
            title: role == .search ? "Search" : "", systemImage: role == .search ? "magnifyingglass" : nil))
    }

    public init(role: TabRole? = nil, @ViewBuilder content: () -> Content) where Value == Never {
        self.init(value: nil, role: role, content: content(), label: DefaultTabLabel(
            title: role == .search ? "Search" : "", systemImage: role == .search ? "magnifyingglass" : nil))
    }
}

extension Tab where Label == _SwiftUICore.Label<Text, Image> {
    public init(_ titleKey: LocalizedStringKey, systemImage: String, value: Value, role: TabRole? = nil, @ViewBuilder content: () -> Content) {
        self.init(value: value, role: role, content: content(), label: Label(titleKey, systemImage: systemImage))
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, systemImage: String, value: Value, role: TabRole? = nil, @ViewBuilder content: () -> Content) {
        self.init(value: value, role: role, content: content(), label: Label(title, systemImage: systemImage))
    }

    public init(_ titleKey: LocalizedStringKey, image: String, value: Value, role: TabRole? = nil, @ViewBuilder content: () -> Content) {
        self.init(value: value, role: role, content: content(), label: Label { Text(titleKey) } icon: { Image(image) })
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, image: String, value: Value, role: TabRole? = nil, @ViewBuilder content: () -> Content) {
        self.init(value: value, role: role, content: content(), label: Label { Text(title) } icon: { Image(image) })
    }

    public init(_ titleKey: LocalizedStringKey, systemImage: String, role: TabRole? = nil, @ViewBuilder content: () -> Content) where Value == Never {
        self.init(value: nil, role: role, content: content(), label: Label(titleKey, systemImage: systemImage))
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, systemImage: String, role: TabRole? = nil, @ViewBuilder content: () -> Content) where Value == Never {
        self.init(value: nil, role: role, content: content(), label: Label(title, systemImage: systemImage))
    }

    public init(_ titleKey: LocalizedStringKey, image: String, role: TabRole? = nil, @ViewBuilder content: () -> Content) where Value == Never {
        self.init(value: nil, role: role, content: content(), label: Label { Text(titleKey) } icon: { Image(image) })
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, image: String, role: TabRole? = nil, @ViewBuilder content: () -> Content) where Value == Never {
        self.init(value: nil, role: role, content: content(), label: Label { Text(title) } icon: { Image(image) })
    }
}

public struct TabSection<Header: View, Content: TabContent, Footer: View, SelectionValue: Hashable>: TabContent, TabContentPrimitive
where Content.TabValue == SelectionValue {
    public typealias TabValue = SelectionValue
    public typealias Body = Never
    let header: Header
    let content: Content
    let footer: Footer

    public init(@TabContentBuilder<SelectionValue> content: () -> Content, @ViewBuilder header: () -> Header, @ViewBuilder footer: () -> Footer) {
        self.header = header()
        self.content = content()
        self.footer = footer()
    }

    fileprivate func tabNodes(at path: [TabPathComponent]) -> [TabNode] {
        [.section(TabGroup(id: .structure(path), header: AnyView(header), footer: AnyView(footer),
                           children: resolveTabs(content, at: path + [.position(0)])))]
    }
}

extension TabSection where Footer == EmptyView {
    public init(@TabContentBuilder<SelectionValue> content: () -> Content, @ViewBuilder header: () -> Header) {
        self.init(content: content, header: header, footer: { EmptyView() })
    }
}

extension TabSection where Header == EmptyView, Footer == EmptyView {
    public init(@TabContentBuilder<SelectionValue> content: () -> Content) {
        self.init(content: content, header: { EmptyView() })
    }
}

extension TabSection where Header == Text, Footer == EmptyView {
    public init(_ titleKey: LocalizedStringKey, @TabContentBuilder<SelectionValue> content: () -> Content) {
        self.init(content: content, header: { Text(titleKey) })
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, @TabContentBuilder<SelectionValue> content: () -> Content) {
        self.init(content: content, header: { Text(title) })
    }
}

extension TabContent {
    private func configure(_ update: @escaping @MainActor (inout TabConfiguration) -> Void) -> AnyTabContent<TabValue> {
        AnyTabContent { path in
            resolveTabs(self, at: path).map { entry in
                var entry = entry
                entry.configure(update)
                return entry
            }
        }
    }

    private func configureTabs(_ update: @escaping @MainActor (inout TabEntry) -> Void) -> AnyTabContent<TabValue> {
        @MainActor func apply(_ node: TabNode) -> TabNode {
            switch node {
            case .tab(var tab): update(&tab); return .tab(tab)
            case .section(var section): section.children = section.children.map(apply); return .section(section)
            }
        }
        return AnyTabContent { resolveTabs(self, at: $0).map(apply) }
    }

    public func customizationID(_ id: String) -> some TabContent<TabValue> { configure { $0.customizationID = id } }
    public func tabPlacement(_ placement: TabPlacement) -> some TabContent<TabValue> { configure { $0.placement = placement } }
    public func defaultSectionExpansion(_ expansion: TabSectionExpansion) -> some TabContent<TabValue> { configure { $0.expansion = expansion } }

    public func defaultVisibility(_ visibility: Visibility, for placements: AdaptableTabBarPlacement...) -> some TabContent<TabValue> {
        configure { configuration in
            for placement in placements.isEmpty ? [.automatic] : placements { configuration.visibility[placement] = visibility }
        }
    }

    public func customizationBehavior(_ behavior: TabCustomizationBehavior, for placements: AdaptableTabBarPlacement...) -> some TabContent<TabValue> {
        configure { configuration in
            for placement in placements.isEmpty ? [.automatic] : placements { configuration.customization[placement] = behavior }
        }
    }

    public func hidden(_ hidden: Bool = true) -> some TabContent<TabValue> { configureTabs { $0.hidden = hidden } }
    public func disabled(_ disabled: Bool) -> some TabContent<TabValue> { configureTabs { $0.disabled = $0.disabled || disabled } }
    public func badge(_ count: Int) -> some TabContent<TabValue> { badge(count == 0 ? nil : Text(String(count))) }
    public func badge(_ text: Text?) -> some TabContent<TabValue> { configureTabs { $0.badge = text } }
    public func badge(_ titleKey: LocalizedStringKey) -> some TabContent<TabValue> { badge(Text(titleKey)) }
    @_disfavoredOverload public func badge<S: StringProtocol>(_ title: S) -> some TabContent<TabValue> { badge(Text(title)) }

    public func contextMenu<MenuItems: View>(@ViewBuilder menuItems: () -> MenuItems) -> some TabContent<TabValue> {
        let menu = AnyView(menuItems())
        return configureTabs { $0.contextMenu = menu }
    }
}
