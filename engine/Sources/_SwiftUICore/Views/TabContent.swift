import Foundation
#if canImport(CoreTransferable)
import CoreTransferable
#endif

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
    var decorateButton: (@MainActor (AnyView) -> AnyView)?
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
    var actions: AnyView?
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

    public init(value: Value, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.init(value: value, role: nil, content: content, label: label)
    }

    public init(value: Value, role: TabRole?, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.init(value: value, role: role, content: content(), label: label())
    }

    fileprivate func tabNodes(at path: [TabPathComponent]) -> [TabNode] {
        [.tab(TabEntry(id: .structure(path), value: value.map { AnyHashable($0) }, role: role,
                       content: AnyView(content), label: AnyView(label)))]
    }
}

extension Tab where Value == Never {
    public init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.init(role: nil, content: content, label: label)
    }

    public init(role: TabRole?, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        self.init(value: nil, role: role, content: content(), label: label())
    }
}

extension Tab where Label == DefaultTabLabel {
    public init(value: Value, @ViewBuilder content: () -> Content) {
        self.init(value: value, role: nil, content: content)
    }

    public init(value: Value, role: TabRole?, @ViewBuilder content: () -> Content) {
        self.init(value: value, role: role, content: content(), label: DefaultTabLabel(
            title: role == .search ? "Search" : "", systemImage: role == .search ? "magnifyingglass" : nil))
    }

    public init(@ViewBuilder content: () -> Content) where Value == Never {
        self.init(role: nil, content: content)
    }

    public init(role: TabRole?, @ViewBuilder content: () -> Content) where Value == Never {
        self.init(value: nil, role: role, content: content(), label: DefaultTabLabel(
            title: role == .search ? "Search" : "", systemImage: role == .search ? "magnifyingglass" : nil))
    }
}

extension Tab where Label == _SwiftUICore.Label<Text, Image> {
    public init(_ titleKey: LocalizedStringKey, systemImage: String, value: Value, @ViewBuilder content: () -> Content) {
        self.init(titleKey, systemImage: systemImage, value: value, role: nil, content: content)
    }

    public init(_ titleKey: LocalizedStringKey, systemImage: String, value: Value, role: TabRole?, @ViewBuilder content: () -> Content) {
        self.init(value: value, role: role, content: content(), label: Label(titleKey, systemImage: systemImage))
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, systemImage: String, value: Value, @ViewBuilder content: () -> Content) {
        self.init(title, systemImage: systemImage, value: value, role: nil, content: content)
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, systemImage: String, value: Value, role: TabRole?, @ViewBuilder content: () -> Content) {
        self.init(value: value, role: role, content: content(), label: Label(title, systemImage: systemImage))
    }

    public init(_ titleKey: LocalizedStringKey, image: String, value: Value, @ViewBuilder content: () -> Content) {
        self.init(titleKey, image: image, value: value, role: nil, content: content)
    }

    public init(_ titleKey: LocalizedStringKey, image: String, value: Value, role: TabRole?, @ViewBuilder content: () -> Content) {
        self.init(value: value, role: role, content: content(), label: Label { Text(titleKey) } icon: { Image(image) })
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, image: String, value: Value, @ViewBuilder content: () -> Content) {
        self.init(title, image: image, value: value, role: nil, content: content)
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, image: String, value: Value, role: TabRole?, @ViewBuilder content: () -> Content) {
        self.init(value: value, role: role, content: content(), label: Label { Text(title) } icon: { Image(image) })
    }

    public init(_ titleKey: LocalizedStringKey, systemImage: String, @ViewBuilder content: () -> Content) where Value == Never {
        self.init(titleKey, systemImage: systemImage, role: nil, content: content)
    }

    public init(_ titleKey: LocalizedStringKey, systemImage: String, role: TabRole?, @ViewBuilder content: () -> Content) where Value == Never {
        self.init(value: nil, role: role, content: content(), label: Label(titleKey, systemImage: systemImage))
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, systemImage: String, @ViewBuilder content: () -> Content) where Value == Never {
        self.init(title, systemImage: systemImage, role: nil, content: content)
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, systemImage: String, role: TabRole?, @ViewBuilder content: () -> Content) where Value == Never {
        self.init(value: nil, role: role, content: content(), label: Label(title, systemImage: systemImage))
    }

    public init(_ titleKey: LocalizedStringKey, image: String, @ViewBuilder content: () -> Content) where Value == Never {
        self.init(titleKey, image: image, role: nil, content: content)
    }

    public init(_ titleKey: LocalizedStringKey, image: String, role: TabRole?, @ViewBuilder content: () -> Content) where Value == Never {
        self.init(value: nil, role: role, content: content(), label: Label { Text(titleKey) } icon: { Image(image) })
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, image: String, @ViewBuilder content: () -> Content) where Value == Never {
        self.init(title, image: image, role: nil, content: content)
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, image: String, role: TabRole?, @ViewBuilder content: () -> Content) where Value == Never {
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

    // Keep the original label available to customization and accessibility.
    // Apply interactions to the whole button, including its padding and badge.
    private func decorate<V: View>(_ transform: @escaping @MainActor (AnyView) -> V) -> some TabContent<TabValue> {
        configureTabs { tab in
            let previous = tab.decorateButton
            tab.decorateButton = { AnyView(transform(previous?($0) ?? $0)) }
        }
    }

    public func accessibilityIdentifier(_ identifier: String, isEnabled: Bool = true) -> some TabContent<TabValue> {
        decorate { $0.accessibilityIdentifier(identifier, isEnabled: isEnabled) }
    }

    public func accessibilityLabel(_ value: Text, isEnabled: Bool = true) -> some TabContent<TabValue> {
        decorate { $0.accessibilityLabel(value, isEnabled: isEnabled) }
    }

    public func accessibilityLabel(_ value: LocalizedStringKey, isEnabled: Bool = true) -> some TabContent<TabValue> {
        decorate { $0.accessibilityLabel(value, isEnabled: isEnabled) }
    }

    @_disfavoredOverload public func accessibilityLabel(_ value: some StringProtocol, isEnabled: Bool = true) -> some TabContent<TabValue> {
        decorate { $0.accessibilityLabel(value, isEnabled: isEnabled) }
    }

    public func accessibilityHint(_ value: Text, isEnabled: Bool = true) -> some TabContent<TabValue> {
        decorate { $0.accessibilityHint(value, isEnabled: isEnabled) }
    }

    public func accessibilityHint(_ value: LocalizedStringKey, isEnabled: Bool = true) -> some TabContent<TabValue> {
        decorate { $0.accessibilityHint(value, isEnabled: isEnabled) }
    }

    @_disfavoredOverload public func accessibilityHint(_ value: some StringProtocol, isEnabled: Bool = true) -> some TabContent<TabValue> {
        decorate { $0.accessibilityHint(value, isEnabled: isEnabled) }
    }

    public func accessibilityValue(_ value: Text, isEnabled: Bool = true) -> some TabContent<TabValue> {
        decorate { $0.accessibilityValue(value, isEnabled: isEnabled) }
    }

    public func accessibilityValue(_ value: LocalizedStringKey, isEnabled: Bool = true) -> some TabContent<TabValue> {
        decorate { $0.accessibilityValue(value, isEnabled: isEnabled) }
    }

    @_disfavoredOverload public func accessibilityValue(_ value: some StringProtocol, isEnabled: Bool = true) -> some TabContent<TabValue> {
        decorate { $0.accessibilityValue(value, isEnabled: isEnabled) }
    }

    public func accessibilityInputLabels(_ value: [Text], isEnabled: Bool = true) -> some TabContent<TabValue> {
        decorate { $0.accessibilityInputLabels(value, isEnabled: isEnabled) }
    }

    public func accessibilityInputLabels(_ value: [LocalizedStringKey], isEnabled: Bool = true) -> some TabContent<TabValue> {
        decorate { $0.accessibilityInputLabels(value, isEnabled: isEnabled) }
    }

    @_disfavoredOverload public func accessibilityInputLabels(_ value: [some StringProtocol], isEnabled: Bool = true) -> some TabContent<TabValue> {
        decorate { $0.accessibilityInputLabels(value, isEnabled: isEnabled) }
    }

    public func help(_ value: Text) -> some TabContent<TabValue> {
        decorate { $0.help(value) }
    }

    public func help(_ value: LocalizedStringKey) -> some TabContent<TabValue> {
        decorate { $0.help(value) }
    }

    @_disfavoredOverload public func help(_ value: some StringProtocol) -> some TabContent<TabValue> {
        decorate { $0.help(String(value)) }
    }

    public func popover<Content: View>(isPresented: Binding<Bool>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds),
                                       arrowEdge: Edge = .top, @ViewBuilder content: @escaping () -> Content) -> some TabContent<TabValue> {
        decorate { $0.popover(isPresented: isPresented, attachmentAnchor: attachmentAnchor, arrowEdge: arrowEdge, content: content) }
    }

    public func popover<Item: Identifiable, Content: View>(item: Binding<Item?>, attachmentAnchor: PopoverAttachmentAnchor = .rect(.bounds),
                                                           arrowEdge: Edge = .top, @ViewBuilder content: @escaping (Item) -> Content) -> some TabContent<TabValue> {
        decorate { $0.popover(item: item, attachmentAnchor: attachmentAnchor, arrowEdge: arrowEdge, content: content) }
    }

    public func draggable<T: Transferable>(_ payload: @autoclosure @escaping () -> T) -> some TabContent<TabValue> {
        decorate { $0.draggable(payload()) }
    }

    public func dropDestination<T: Transferable>(for type: T.Type, action: @escaping @MainActor ([T]) -> Void) -> some TabContent<TabValue> {
        decorate { $0.dropDestination(for: type, isEnabled: true) { values, _ in action(values) } }
    }

    public func springLoadingBehavior(_ behavior: SpringLoadingBehavior) -> some TabContent<TabValue> {
        decorate { $0.springLoadingBehavior(behavior) }
    }

    public func sectionActions<Actions: View>(@ViewBuilder content: () -> Actions) -> some TabContent<TabValue> {
        let actions = AnyView(content())
        return AnyTabContent<TabValue> { path in
            resolveTabs(self, at: path).map { node in
                guard case .section(var section) = node else { return node }
                section.actions = actions
                return .section(section)
            }
        }
    }
}
