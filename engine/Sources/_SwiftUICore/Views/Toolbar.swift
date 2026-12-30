import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Toolbars. `.toolbar { ... }` splits its content into items (ToolbarItem / ToolbarItemGroup /
// plain views) that flow up as a preference. Navigation containers and the root collect them into
// the window's toolbar: hosts show plain buttons as native toolbar items (`ToolbarButton`) and
// embed anything else as a view rendered with the environment captured at the `.toolbar` site.

public enum ToolbarItemPlacement: Hashable, Sendable {
    case automatic, principal, navigation, primaryAction, secondaryAction, status, confirmationAction, cancellationAction, destructiveAction, keyboard, bottomBar, topBarLeading, topBarTrailing
}

public struct ToolbarPlacement: Hashable, Sendable {
    let id: Int
    public static let automatic = ToolbarPlacement(id: 0)
    public static let windowToolbar = ToolbarPlacement(id: 1)
    public static let navigationBar = ToolbarPlacement(id: 2)
    public static let bottomBar = ToolbarPlacement(id: 3)
    public static let tabBar = ToolbarPlacement(id: 4)
}

public enum ContentToolbarPlacement: Hashable, Sendable { case tabViewSidebar }

/// A native toolbar button description (title and/or SF Symbol, action).
public struct ToolbarButton {
    public var title: String?
    public var systemImage: String?
    public var help: String?
    public var isEnabled = true
    public var isDestructive = false
    public var action: @MainActor () -> Void
}

/// One toolbar item.
public struct ToolbarEntry {
    /// Stable identity (the `.toolbar` site and the item's index in it).
    public let id: String
    public internal(set) var placement: ToolbarItemPlacement
    public let content: AnyView
    /// Environment at the `.toolbar` site (hosted item views render with it).
    public let environment: EnvironmentValues
    /// Native representation for plain buttons; nil for other content.
    public let button: ToolbarButton?
    public internal(set) var visibilityPriority: ToolbarItemVisibilityPriority?
    package var spacerSizing: SpacerSizing?
    package var customization: ToolbarItemCustomization?
    package var defaultItemKind: ToolbarDefaultItemKind?
    /// Item of a split view's sidebar column.
    public var isSidebarItem = false
    /// The window's search field (`searchable`); `content` renders it.
    public var search: ToolbarSearchField?
    /// Marks a sidebar-placed search field as hosted by a list (never reaches the window).
    var hostedSearch: ObjectIdentifier?
    var isOverflowMenu = false
    var overflowItems: ToolbarMenuContent?
    var isPhoneToolbarSearch = false
}

extension ToolbarEntry {
    enum PhonePlacement { case leading, principal, trailing, bottom, unsupported }

    var phonePlacement: PhonePlacement {
        if isPhoneToolbarSearch { return placement == .bottomBar ? .bottom : .principal }
        if search != nil { return .unsupported }
        switch placement {
        case .navigation, .topBarLeading, .cancellationAction: return .leading
        case .principal: return .principal
        case .bottomBar, .status: return .bottom
        case .keyboard: return .unsupported
        case .automatic, .topBarTrailing, .primaryAction, .secondaryAction, .confirmationAction, .destructiveAction: return .trailing
        }
    }
}

/// A `searchable` field shown in the window toolbar.
public struct ToolbarSearchField {
    public var prompt: String
    /// The current text (so the toolbar refreshes when it changes).
    public var text: String
}

extension ToolbarEntry: Equatable {
    public static func == (lhs: ToolbarEntry, rhs: ToolbarEntry) -> Bool {
        lhs.id == rhs.id && lhs.placement == rhs.placement && lhs.isSidebarItem == rhs.isSidebarItem
            && GraphComparison.isIdentical(lhs.content, rhs.content)
            && lhs.button?.title == rhs.button?.title && lhs.button?.systemImage == rhs.button?.systemImage
            && lhs.button?.isEnabled == rhs.button?.isEnabled && lhs.button?.help == rhs.button?.help
            && (lhs.button == nil) == (rhs.button == nil)
            && lhs.search?.text == rhs.search?.text && lhs.search?.prompt == rhs.search?.prompt
            && lhs.hostedSearch == rhs.hostedSearch
            && lhs.isOverflowMenu == rhs.isOverflowMenu
            && lhs.visibilityPriority == rhs.visibilityPriority
            && lhs.spacerSizing == rhs.spacerSizing && lhs.customization == rhs.customization
            && lhs.defaultItemKind == rhs.defaultItemKind
            && lhs.isPhoneToolbarSearch == rhs.isPhoneToolbarSearch
            && lhs.environment.navigationPageCovered == rhs.environment.navigationPageCovered
            && lhs.environment.toolbarLabelStyle == rhs.environment.toolbarLabelStyle
            && (lhs.environment.windowToolbarLabelSource?.binding == nil) == (rhs.environment.windowToolbarLabelSource?.binding == nil)
    }
}

public struct ToolbarItemsKey: PreferenceKey {
    public static var defaultValue: [ToolbarEntry] { [] }
    public static func reduce(value: inout [ToolbarEntry], nextValue: () -> [ToolbarEntry]) {
        value.append(contentsOf: nextValue())
    }
}

/// Window chrome requested by navigation containers.
public struct NavigationChrome: Equatable {
    /// A split view with a collapsible sidebar is present.
    public var hasSidebar = false
    /// Current sidebar column width (toolbar items after the sidebar line up with the detail).
    public var sidebarWidth: CGFloat = 0
    public var isSidebarVisible = true
    /// Toggles the sidebar (the toolbar's sidebar button).
    public var toggleSidebar: (@MainActor () -> Void)?
    /// Navigation containers use the unified window toolbar even without items.
    public var wantsToolbar = false
    /// `toolbar(removing: .sidebarToggle)`.
    public var removesSidebarToggle = false
    /// `toolbar(removing: .title)`: the window shows no title of its own (the content names itself).
    public var removesTitle = false

    public init() {}

    public static func == (lhs: NavigationChrome, rhs: NavigationChrome) -> Bool {
        lhs.hasSidebar == rhs.hasSidebar && lhs.sidebarWidth == rhs.sidebarWidth && lhs.isSidebarVisible == rhs.isSidebarVisible
            && lhs.wantsToolbar == rhs.wantsToolbar && (lhs.toggleSidebar == nil) == (rhs.toggleSidebar == nil)
            && lhs.removesSidebarToggle == rhs.removesSidebarToggle && lhs.removesTitle == rhs.removesTitle
    }
}

public struct NavigationChromeKey: PreferenceKey {
    public static var defaultValue: NavigationChrome { NavigationChrome() }
    public static func reduce(value: inout NavigationChrome, nextValue: () -> NavigationChrome) {
        let next = nextValue()
        if next.hasSidebar {
            value.hasSidebar = true
            value.sidebarWidth = next.sidebarWidth
            value.isSidebarVisible = next.isSidebarVisible
            value.toggleSidebar = next.toggleSidebar
        }
        value.wantsToolbar = value.wantsToolbar || next.wantsToolbar
        value.removesSidebarToggle = value.removesSidebarToggle || next.removesSidebarToggle
        value.removesTitle = value.removesTitle || next.removesTitle
    }
}

/// The window toolbar the root reports to its host.
public struct WindowToolbar: Equatable {
    public var items: [ToolbarEntry] = []
    public var chrome = NavigationChrome()
    public var isEmpty: Bool { items.isEmpty && !chrome.wantsToolbar && !chrome.hasSidebar }
    public var labelStyle: ToolbarLabelStyle? {
        items.first { $0.environment.windowToolbarLabelSource != nil }?.environment.toolbarLabelStyle
    }
    public var labelStyleSelection: Binding<ToolbarLabelStyle>? {
        items.first { $0.environment.windowToolbarLabelSource != nil }?.environment.windowToolbarLabelSource?.binding
    }
    public init(items: [ToolbarEntry] = [], chrome: NavigationChrome = NavigationChrome()) {
        self.items = items
        self.chrome = chrome
    }
}

// MARK: - Items

/// Mirrors `SwiftUI.ToolbarContent`: toolbar items built with `@ToolbarContentBuilder`.
@MainActor @preconcurrency
public protocol ToolbarContent {
    associatedtype Body: ToolbarContent
    @ToolbarContentBuilder var body: Body { get }
    func _toolbarItems(into items: inout [(ToolbarItemPlacement, any View)])
}

extension ToolbarContent {
    /// The toolbar's shared glass is the platform's; items draw as given.
    public func sharedBackgroundVisibility(_ visibility: Visibility) -> some ToolbarContent { _noteUnsupported(self, visibility != .automatic) }

    public func visibilityPriority(_ priority: ToolbarItemVisibilityPriority) -> some ToolbarContent {
        ConfiguredToolbarContent(content: self) { $0.priority = priority }
    }

    public func customizationBehavior(_ behavior: ToolbarCustomizationBehavior) -> some CustomizableToolbarContent {
        ConfiguredToolbarContent(content: self) { $0.behavior = behavior }
    }

    public func defaultCustomization(_ defaultVisibility: Visibility = .automatic,
                                     options: ToolbarCustomizationOptions = []) -> some CustomizableToolbarContent {
        ConfiguredToolbarContent(content: self) { item in
            item.defaultVisibility = defaultVisibility
            item.options = options
        }
    }

    public func _toolbarItems(into items: inout [(ToolbarItemPlacement, any View)]) {
        body._toolbarItems(into: &items)
    }
}

private struct ConfiguredToolbarContent<Content: ToolbarContent>: ToolbarContent, ToolbarParts {
    let content: Content
    let configure: @MainActor (inout ConfiguredToolbarItem) -> Void
    var body: Never { primitiveBody(Self.self) }

    var toolbarParts: [ToolbarPart] {
        let parts = (content as? any ToolbarParts)?.toolbarParts ?? [content._toolbarItems]
        return parts.map { collect in
            { items in
                let start = items.endIndex
                collect(&items)
                for index in start..<items.endIndex {
                    let view = items[index].1
                    var item = view as? ConfiguredToolbarItem ?? ConfiguredToolbarItem(content: view)
                    configure(&item)
                    items[index].1 = item
                }
            }
        }
    }

    func _toolbarItems(into items: inout [(ToolbarItemPlacement, any View)]) {
        for collect in toolbarParts { collect(&items) }
    }
}

private struct ConfiguredToolbarItem: View {
    let content: any View
    var persistentID: String?
    var priority: ToolbarItemVisibilityPriority?
    var behavior = ToolbarCustomizationBehavior.default
    var defaultVisibility = Visibility.automatic
    var options: ToolbarCustomizationOptions = []
    var body: some View { AnyView(erasing: content) }
}

/// Content that can participate in an identified toolbar.
public typealias CustomizableToolbarContent = ToolbarContent

extension Never: ToolbarContent {
    public func _toolbarItems(into items: inout [(ToolbarItemPlacement, any View)]) {}
}

public struct ToolbarItem<ID, Content: View>: ToolbarContent {
    let placement: ToolbarItemPlacement
    let content: Content
    private let persistentID: String?
    public init(placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Content) where ID == () {
        self.placement = placement
        self.content = content()
        self.persistentID = nil
    }
    public init(id: String, placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Content) where ID == String {
        self.placement = placement
        self.content = content()
        self.persistentID = id
    }
    public var body: Never { fatalError("ToolbarItem has no body") }

    public func _toolbarItems(into items: inout [(ToolbarItemPlacement, any View)]) {
        // A missing (nil / empty) item is not shown at all.
        var inner: [(ToolbarItemPlacement, any View)] = []
        _collectToolbarItems(content, placement: placement, into: &inner)
        if !inner.isEmpty {
            if let persistentID { items.append((placement, ConfiguredToolbarItem(content: content, persistentID: persistentID))) }
            else { items.append((placement, content)) }
        }
    }
}

/// Labeled toolbar actions stay together so they can share a single menu.
public struct LabeledToolbarItemGroupContent<Content: View, Label: View>: View {
    let content: Content
    let label: Label

    public var body: some View {
        ControlGroup { content } label: { label }
    }
}

public struct ToolbarItemGroup<Content: View>: ToolbarContent {
    let placement: ToolbarItemPlacement
    let content: Content
    public init(placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> Content) {
        self.placement = placement
        self.content = content()
    }
    public init<C: View, L: View>(placement: ToolbarItemPlacement = .automatic, @ViewBuilder content: () -> C,
                                  @ViewBuilder label: () -> L) where Content == LabeledToolbarItemGroupContent<C, L> {
        self.placement = placement
        self.content = LabeledToolbarItemGroupContent(content: content(), label: label())
    }

    public var body: Never { fatalError("ToolbarItemGroup has no body") }

    public func _toolbarItems(into items: inout [(ToolbarItemPlacement, any View)]) {
        _collectToolbarItems(content, placement: placement, into: &items)
    }
}

/// Fixed or flexible space between toolbar items (macOS 26 `ToolbarSpacer`).
public struct ToolbarSpacer: ToolbarContent {
    public typealias Sizing = SpacerSizing
    let sizing: SpacerSizing
    let placement: ToolbarItemPlacement

    public nonisolated init(_ sizing: SpacerSizing = .fixed, placement: ToolbarItemPlacement = .automatic) {
        self.sizing = sizing
        self.placement = placement
    }

    public var body: Never { primitiveBody(Self.self) }
    public func _toolbarItems(into items: inout [(ToolbarItemPlacement, any View)]) {
        items.append((placement, ToolbarSpacerView(sizing: sizing)))
    }
}

public struct ToolbarTitleMenu<Content: View>: ToolbarContent {
    let content: Content
    var usesCommands = false

    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    public init() where Content == EmptyView {
        content = EmptyView()
        usesCommands = true
    }

    public var body: Never { fatalError("ToolbarTitleMenu is primitive toolbar content") }

    public func _toolbarItems(into items: inout [(ToolbarItemPlacement, any View)]) {
        let resolved: AnyView
        if usesCommands {
            let commands = AppRuntime.commandEntries().flatMap { entry -> [MenuItem] in
                if case .group(let placement, _, let items) = entry, placement == .saveItem || placement == .printItem { return items() }
                return []
            }
            guard !commands.isEmpty else { return }
            resolved = AnyView(ToolbarCommandMenuItems(items: commands))
        } else {
            resolved = AnyView(content)
        }
        items.append((.principal, ToolbarSpecialMenu(kind: .title, content: resolved)))
    }
}

public struct ToolbarOverflowMenu<Content: View>: ToolbarContent {
    let content: Content

    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    public var body: Never { fatalError("ToolbarOverflowMenu is primitive toolbar content") }

    public func _toolbarItems(into items: inout [(ToolbarItemPlacement, any View)]) {
        if Content.self != EmptyView.self {
            items.append((.topBarTrailing, ToolbarSpecialMenu(kind: .overflow, content: AnyView(content))))
        }
    }
}

private struct ToolbarSpecialMenu: View {
    enum Kind { case title, overflow }
    let kind: Kind
    let content: AnyView

    var body: some View { content }
}

private struct ToolbarCommandMenuItems: View {
    let items: [MenuItem]

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.offset) { _, item in
            switch item {
            case .button(let title, let image, _, let enabled, let destructive, let action):
                Button(role: destructive ? .destructive : nil, action: action) {
                    if let image { Label(title, systemImage: image) } else { Text(title) }
                }
                .disabled(!enabled)
            case .toggle(let title, let on, _, let enabled, let set):
                Toggle(title, isOn: Binding(get: { on }, set: set)).disabled(!enabled)
            case .submenu(let title, _, let children):
                Menu(title) { ToolbarCommandMenuItems(items: children) }
            case .section(let title, let children):
                Section { ToolbarCommandMenuItems(items: children) } header: { if let title { Text(title) } }
            case .label(let text): Text(text)
            case .divider: Divider()
            }
        }
    }
}

struct ToolbarOverflowButton<Items: View>: View {
    let items: Items
    @Environment(\.toolbarLabelStyle) private var labelStyle

    var body: some View {
        Menu { items } label: { Label("More", systemImage: "ellipsis") }
            .modifier(ToolbarItemLabelAppearance(style: labelStyle, automatic: .iconOnly))
            .accessibilityLabel("More")
    }
}

public struct _TupleToolbarContent: ToolbarContent {
    let parts: [@MainActor (inout [(ToolbarItemPlacement, any View)]) -> Void]
    public var body: Never { fatalError() }
    public func _toolbarItems(into items: inout [(ToolbarItemPlacement, any View)]) { for part in parts { part(&items) } }
}

public struct _EmptyToolbarContent: ToolbarContent {
    public var body: Never { fatalError() }
    public func _toolbarItems(into items: inout [(ToolbarItemPlacement, any View)]) {}
}

extension Optional: ToolbarContent where Wrapped: ToolbarContent {
    public var body: Never { fatalError() }
    public func _toolbarItems(into items: inout [(ToolbarItemPlacement, any View)]) { self?._toolbarItems(into: &items) }
}

extension _ConditionalContent: ToolbarContent where TrueContent: ToolbarContent, FalseContent: ToolbarContent {
    public var body: Never { fatalError() }
    public func _toolbarItems(into items: inout [(ToolbarItemPlacement, any View)]) {
        switch storage {
        case .trueContent(let content): content._toolbarItems(into: &items)
        case .falseContent(let content): content._toolbarItems(into: &items)
        }
    }
}

extension Group: ToolbarContent where Content: ToolbarContent {
    public var body: Never { fatalError() }
    public init(@ToolbarContentBuilder content: () -> Content) { self.content = content() }
    public func _toolbarItems(into items: inout [(ToolbarItemPlacement, any View)]) { content._toolbarItems(into: &items) }
}

@resultBuilder @MainActor
public enum ToolbarContentBuilder {
    public static func buildExpression<C: ToolbarContent>(_ content: C) -> C { content }
    public static func buildBlock() -> _EmptyToolbarContent { _EmptyToolbarContent() }
    public static func buildBlock<C: ToolbarContent>(_ content: C) -> C { content }
    public static func buildBlock<each C: ToolbarContent>(_ content: repeat each C) -> _TupleToolbarContent {
        var parts: [@MainActor (inout [(ToolbarItemPlacement, any View)]) -> Void] = []
        repeat parts.append({ items in (each content)._toolbarItems(into: &items) })
        return _TupleToolbarContent(parts: parts)
    }
    public static func buildOptional<C: ToolbarContent>(_ content: C?) -> C? { content }
    public static func buildEither<T: ToolbarContent, F: ToolbarContent>(first: T) -> _ConditionalContent<T, F> { _ConditionalContent(storage: .trueContent(first)) }
    public static func buildEither<T: ToolbarContent, F: ToolbarContent>(second: F) -> _ConditionalContent<T, F> { _ConditionalContent(storage: .falseContent(second)) }
    public static func buildLimitedAvailability<C: ToolbarContent>(_ content: C) -> C { content }
}

/// Splits view-built toolbar content into items.
@MainActor
protocol _ToolbarItemsProvider {
    func _toolbarItems(placement: ToolbarItemPlacement, into items: inout [(ToolbarItemPlacement, any View)])
}

@MainActor
func _collectToolbarItems(_ view: any View, placement: ToolbarItemPlacement, into items: inout [(ToolbarItemPlacement, any View)]) {
    if let provider = view as? _ToolbarItemsProvider {
        provider._toolbarItems(placement: placement, into: &items)
    } else if !(view is EmptyView) {
        items.append((placement, view))
    }
}

extension TupleView: _ToolbarItemsProvider {
    func _toolbarItems(placement: ToolbarItemPlacement, into items: inout [(ToolbarItemPlacement, any View)]) {
        for child in Mirror(reflecting: value).children {
            if let view = child.value as? any View { _collectToolbarItems(view, placement: placement, into: &items) }
        }
    }
}

extension Optional: _ToolbarItemsProvider where Wrapped: View {
    func _toolbarItems(placement: ToolbarItemPlacement, into items: inout [(ToolbarItemPlacement, any View)]) {
        if let self { _collectToolbarItems(self, placement: placement, into: &items) }
    }
}

extension _ConditionalContent: _ToolbarItemsProvider where TrueContent: View, FalseContent: View {
    func _toolbarItems(placement: ToolbarItemPlacement, into items: inout [(ToolbarItemPlacement, any View)]) {
        switch storage {
        case .trueContent(let view): _collectToolbarItems(view, placement: placement, into: &items)
        case .falseContent(let view): _collectToolbarItems(view, placement: placement, into: &items)
        }
    }
}

extension Group: _ToolbarItemsProvider where Content: View {
    func _toolbarItems(placement: ToolbarItemPlacement, into items: inout [(ToolbarItemPlacement, any View)]) {
        _collectToolbarItems(content, placement: placement, into: &items)
    }
}

// MARK: - Native buttons

@MainActor
protocol _ToolbarButtonConvertible {
    func _toolbarButton(environment: EnvironmentValues) -> ToolbarButton?
}

@MainActor
func _toolbarButton(for view: any View, environment: EnvironmentValues) -> ToolbarButton? {
    (view as? _ToolbarButtonConvertible)?._toolbarButton(environment: environment)
}

extension Button: _ToolbarButtonConvertible {
    func _toolbarButton(environment: EnvironmentValues) -> ToolbarButton? {
        var title: String?
        var image: String?
        if let text = label as? Text {
            title = text.plainString
        } else if let icon = label as? Image, case .system(let name) = icon.source {
            image = name
        } else if let both = label as? _SwiftUICore.Label<Text, Image>, case .system(let name) = both.icon.source {
            title = both.title.plainString
            image = name
        } else {
            return nil
        }
        return ToolbarButton(title: title, systemImage: image, isEnabled: environment.isEnabled, isDestructive: role == .destructive, action: action)
    }
}

extension ModifiedContent: _ToolbarButtonConvertible where Content: View, Modifier: ViewModifier {
    func _toolbarButton(environment: EnvironmentValues) -> ToolbarButton? {
        var environment = environment
        if let writer = modifier as? _EnvironmentApplying { writer._apply(to: &environment) }
        guard var button = _SwiftUICore._toolbarButton(for: content, environment: environment) else { return nil }
        if let help = modifier as? _HelpModifier, button.help == nil { button.help = help.text }
        return button
    }
}

extension Optional: _ToolbarButtonConvertible where Wrapped: View {
    func _toolbarButton(environment: EnvironmentValues) -> ToolbarButton? {
        self.flatMap { _SwiftUICore._toolbarButton(for: $0, environment: environment) }
    }
}

extension _ConditionalContent: _ToolbarButtonConvertible where TrueContent: View, FalseContent: View {
    func _toolbarButton(environment: EnvironmentValues) -> ToolbarButton? {
        switch storage {
        case .trueContent(let view): _SwiftUICore._toolbarButton(for: view, environment: environment)
        case .falseContent(let view): _SwiftUICore._toolbarButton(for: view, environment: environment)
        }
    }
}

/// Environment modifiers that can be applied to plain values (toolbar button introspection).
@MainActor
protocol _EnvironmentApplying {
    func _apply(to environment: inout EnvironmentValues)
}

extension _EnvironmentKeyWritingModifier: _EnvironmentApplying {
    func _apply(to environment: inout EnvironmentValues) { environment[keyPath: keyPath] = value }
}

// MARK: - .toolbar

private typealias ToolbarPart = @MainActor (inout [(ToolbarItemPlacement, any View)]) -> Void

/// Preserve the builder's slots even when an optional sibling produces no items.
@MainActor
private protocol ToolbarParts {
    var toolbarParts: [ToolbarPart] { get }
}

extension _TupleToolbarContent: ToolbarParts {
    fileprivate var toolbarParts: [ToolbarPart] { parts }
}

extension TupleContent: _ToolbarItemsProvider, ToolbarParts where repeat each Content: View {
    func _toolbarItems(placement: ToolbarItemPlacement, into items: inout [(ToolbarItemPlacement, any View)]) {
        repeat _collectToolbarItems(each content, placement: placement, into: &items)
    }

    fileprivate var toolbarParts: [ToolbarPart] {
        _children.map { view in { _collectToolbarItems(view, placement: .automatic, into: &$0) } }
    }
}

extension TupleView: ToolbarParts {
    fileprivate var toolbarParts: [ToolbarPart] {
        Mirror(reflecting: value).children.compactMap { child in
            guard let view = child.value as? any View else { return nil }
            return { _collectToolbarItems(view, placement: .automatic, into: &$0) }
        }
    }
}

private struct _ToolbarModifier: ViewModifier {
    let parts: [ToolbarPart]
    let site: Int
    let toolbarID: String?
    @State var phoneSite: Int
    @Environment(\.self) private var environment

    init(_ items: Any, toolbarID: String? = nil, collect: @escaping ToolbarPart) {
        toolbarSiteCounter += 1
        site = toolbarSiteCounter
        _phoneSite = State(initialValue: site)
        self.toolbarID = toolbarID
        parts = (items as? any ToolbarParts)?.toolbarParts ?? [collect]
    }

    func body(content: Content) -> some View {
        var entries: [ToolbarEntry] = []
        var titleMenu: ToolbarMenuContent?
        var hasPriorityOnMenu = false
        var hasUnsupportedCustomization = false
        var hasUnsupportedDefaultItem = false
        var phoneSearchPlacement: ToolbarItemPlacement?
        let labelSource = environment.windowToolbarLabelSource
        var toolbarEnvironment = environment
        toolbarEnvironment.toolbarLabelStyle = labelSource?.style ?? .automatic
        for (slot, collect) in parts.enumerated() {
            var collected: [(ToolbarItemPlacement, any View)] = []
            collect(&collected)
            for (index, item) in collected.enumerated() {
                let configured = item.1 as? ConfiguredToolbarItem
                let view = configured?.content ?? item.1
                let generated = environment.interfaceFamily == .phone ? "\(phoneSite).\(slot).\(index)" : "\(site).\(entries.count)"
                let id: String
                if let toolbarID, let itemID = configured?.persistentID { id = "\(toolbarID.count):\(toolbarID)\(itemID)" }
                else { id = generated }
                var itemEnvironment = toolbarEnvironment
                if item.0 == .keyboard {
                    itemEnvironment.toolbarLabelStyle = nil
                    itemEnvironment.windowToolbarLabelSource = nil
                }
                if let menu = view as? ToolbarSpecialMenu {
                    hasPriorityOnMenu = hasPriorityOnMenu || configured?.priority != nil
                    let payload = ToolbarMenuContent(content: menu.content, environment: environment)
                    if menu.kind == .title {
                        titleMenu = titleMenu ?? payload
                    } else {
                        var entry = ToolbarEntry(id: id, placement: item.0, content: AnyView(ToolbarOverflowButton(items: menu.content)),
                                                 environment: itemEnvironment, button: nil)
                        entry.isOverflowMenu = true
                        entry.overflowItems = payload
                        entries.append(entry)
                    }
                } else {
                    let itemContent = AnyView(erasing: view)
                    let displayed = environment.interfaceFamily == .desktop && itemEnvironment.windowToolbarLabelSource != nil
                        ? AnyView(itemContent.modifier(ToolbarItemLabelAppearance(style: itemEnvironment.toolbarLabelStyle))) : itemContent
                    var entry = ToolbarEntry(id: id, placement: item.0, content: displayed, environment: itemEnvironment,
                                             button: _toolbarButton(for: view, environment: environment))
                    entry.visibilityPriority = configured?.priority
                    entry.spacerSizing = (view as? ToolbarSpacerView)?.sizing
                    entry.defaultItemKind = (view as? DefaultToolbarItemRequest)?.kind
                    if let kind = entry.defaultItemKind, environment.interfaceFamily == .phone {
                        if kind == .search, let placement = PhoneToolbarSearchPlacement.placement(for: item.0) {
                            phoneSearchPlacement = phoneSearchPlacement ?? placement
                        } else if kind != .title || !isPhoneTitlePlacement(item.0) {
                            hasUnsupportedDefaultItem = true
                        }
                        if environment.phoneBarMode == nil { hasUnsupportedDefaultItem = true }
                    }
                    if let toolbarID, let configured, configured.persistentID != nil {
                        entry.customization = ToolbarItemCustomization(toolbarID: toolbarID, behavior: configured.behavior,
                                                                      defaultVisibility: configured.defaultVisibility, options: configured.options)
                    } else if let toolbarID, entry.spacerSizing != nil {
                        entry.customization = ToolbarItemCustomization(toolbarID: toolbarID)
                    } else if let configured, configured.behavior != .default || configured.defaultVisibility != .automatic || !configured.options.isEmpty {
                        hasUnsupportedCustomization = true
                    }
                    if environment.interfaceFamily == .phone, let customization = entry.customization, !customization.isInitiallyVisible {
                        if customization.options.contains(.alwaysAvailable), entry.phoneOverflowTitle != nil {
                            entry.isOverflowMenu = true
                            entry.overflowItems = ToolbarMenuContent(content: itemContent, environment: itemEnvironment)
                            entries.append(entry)
                        }
                        continue
                    }
                    entries.append(entry)
                }
            }
        }
        let unsupportedPhonePriority = environment.interfaceFamily == .phone && entries.contains { entry in
            guard entry.visibilityPriority != nil else { return false }
            return environment.phoneBarMode == nil || entry.phoneOverflowTitle == nil
                || (entry.phonePlacement != .leading && entry.phonePlacement != .trailing)
        }
        // Items of this `.toolbar` come before those of `.toolbar`s inside the content.
        let keyboard = environment.interfaceFamily == .phone ? entries.filter { $0.placement == .keyboard } : []
        if !keyboard.isEmpty { entries.removeAll { $0.placement == .keyboard } }
        return content
            .transformEnvironment(\.keyboardItems) { $0 += keyboard }
            .transformEnvironment(\._phoneToolbarSearchPlacement) { $0 = phoneSearchPlacement ?? $0 }
            .transformPreference(PhoneToolbarSearchPlacement.self) { $0 = phoneSearchPlacement ?? $0 }
            .transformPreference(ToolbarItemsKey.self) { items in items = entries + items }
            .transformPreference(PhoneToolbarConfigurationKey.self) { $0.titleMenu = $0.titleMenu ?? titleMenu }
            ._unsupported(environment.interfaceFamily == .phone && labelSource?.binding != nil && !entries.isEmpty,
                          "windowToolbarLabelStyle system customization")
            ._unsupported(hasPriorityOnMenu, "visibilityPriority on a toolbar menu container")
            ._unsupported(unsupportedPhonePriority, "visibilityPriority outside phone navigation bar actions with titles")
            ._unsupported(hasUnsupportedCustomization, "toolbar customization requires an identified toolbar and item")
            ._unsupported(environment.interfaceFamily == .phone && toolbarID != nil, "toolbar customization editor")
            ._unsupported(hasUnsupportedDefaultItem, "DefaultToolbarItem placement or kind in phone navigation chrome")
    }
}

@MainActor private var toolbarSiteCounter = 0

extension View {
    public func toolbar<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        let items = content()
        return modifier(_ToolbarModifier(items) { _collectToolbarItems(items, placement: .automatic, into: &$0) })
    }

    public func toolbar<Content: ToolbarContent>(@ToolbarContentBuilder content: () -> Content) -> some View {
        let items = content()
        return modifier(_ToolbarModifier(items) { items._toolbarItems(into: &$0) })
    }

    public func toolbar<Content: ToolbarContent>(id: String, @ToolbarContentBuilder content: () -> Content) -> some View {
        let items = content()
        return modifier(_ToolbarModifier(items, toolbarID: id) { items._toolbarItems(into: &$0) })
    }

    public func contentToolbar<C: View>(for placement: ContentToolbarPlacement, @ViewBuilder content: () -> C) -> some View {
        var items: [(ToolbarItemPlacement, any View)] = []
        _collectToolbarItems(content(), placement: .automatic, into: &items)
        return sidebarContentToolbar(items)
    }

    public func contentToolbar<C: ToolbarContent>(for placement: ContentToolbarPlacement, @ToolbarContentBuilder content: () -> C) -> some View {
        var items: [(ToolbarItemPlacement, any View)] = []
        content()._toolbarItems(into: &items)
        return sidebarContentToolbar(items)
    }

    private func sidebarContentToolbar(_ items: [(ToolbarItemPlacement, any View)]) -> some View {
        let unsupported = items.contains { $0.0 == .keyboard || $0.0 == .bottomBar }
        let supported = items.filter { $0.0 != .keyboard && $0.0 != .bottomBar }
        func erase<V: View>(_ view: V) -> AnyView { AnyView(erasing: view) }
        var sidebarItems: [(ToolbarItemPlacement, AnyView)] = []
        for (placement, view) in supported { sidebarItems.append((placement, erase(view))) }
        let content = AnyView(SidebarToolbarContent(items: sidebarItems))
        return transformEnvironment(\._tabSidebarExtras) { $0.toolbar = content }
            ._unsupported(unsupported, "contentToolbar placement inside a tab sidebar")
            ._unsupported(items.contains { ($0.1 as? ConfiguredToolbarItem)?.priority != nil }, "visibilityPriority inside a tab sidebar")
    }

    public func toolbarRole(_ role: ToolbarRole) -> some View {
        modifier(PhoneToolbarConfigurationModifier(configuration: .init(role: role), supported: true,
                                                    api: "toolbarRole", reportsOnDesktop: role != .automatic))
    }

    public func toolbarOverflowMenu<C: View>(@ViewBuilder content: () -> C) -> some View {
        toolbar { ToolbarOverflowMenu(content: content) }
    }
    public func toolbarTitleDisplayMode(_ mode: ToolbarTitleDisplayMode) -> some View {
        let display: NavigationBarItem.TitleDisplayMode = mode == .inline ? .inline : mode == .large ? .large : .automatic
        return modifier(_NavigationBarOptions(mode: display, api: "toolbarTitleDisplayMode"))
            ._unsupported(mode == .inlineLarge)
    }
}

private struct SidebarToolbarContent: View {
    let items: [(ToolbarItemPlacement, AnyView)]

    var body: some View {
        let trailing = items.filter { $0.0 == .topBarTrailing || $0.0 == .primaryAction }
        let leading = items.filter { $0.0 != .topBarTrailing && $0.0 != .primaryAction }
        if !items.isEmpty {
            HStack(spacing: 8) {
                ForEach(Array(leading.enumerated()), id: \.offset) { $0.element.1 }
                if !trailing.isEmpty { Spacer(minLength: 0) }
                ForEach(Array(trailing.enumerated()), id: \.offset) { $0.element.1 }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

public enum ToolbarRole: Equatable, Sendable { case automatic, navigationStack, browser, editor }
public enum ToolbarTitleDisplayMode: Sendable { case automatic, large, inline, inlineLarge }

// MARK: - help

/// `.help(_:)` — a tooltip on AppKit.
struct _HelpModifier: PlatformEffectModifier {
    static var hasActions: Bool { true }
    let text: String
    static var pathComponent: String { "help" }
    func effect(size: CGSize) -> DisplayEffect { .opacity(1) }
    func actions(modifier: Attribute<Self>) -> RenderActions {
        var actions = RenderActions()
        actions.toolTip = AnyAttribute.withoutDependencies { modifier.value.text }
        return actions
    }
}

// MARK: - @ContentBuilder

/// The unified content builder (macOS 27 SDK): builds views or toolbar content, chosen by the
/// declared result type.
@resultBuilder @MainActor
public enum ContentBuilder {
    // Toolbar content.
    public static func buildExpression<C: ToolbarContent>(_ content: C) -> C { content }
    public static func buildBlock<C: ToolbarContent>(_ content: C) -> C { content }
    public static func buildBlock<each C: ToolbarContent>(_ content: repeat each C) -> _TupleToolbarContent {
        ToolbarContentBuilder.buildBlock(repeat each content)
    }
    public static func buildOptional<C: ToolbarContent>(_ content: C?) -> C? { content }
    public static func buildEither<T: ToolbarContent, F: ToolbarContent>(first: T) -> _ConditionalContent<T, F> { _ConditionalContent(storage: .trueContent(first)) }
    public static func buildEither<T: ToolbarContent, F: ToolbarContent>(second: F) -> _ConditionalContent<T, F> { _ConditionalContent(storage: .falseContent(second)) }

    // Views.
    public static func buildExpression<V: View>(_ content: V) -> V { content }
    public static func buildBlock() -> EmptyView { EmptyView() }
    public static func buildBlock<V: View>(_ content: V) -> V { content }
    public static func buildBlock<each V: View>(_ content: repeat each V) -> TupleView<(repeat each V)> { TupleView((repeat each content)) }
    public static func buildOptional<V: View>(_ content: V?) -> V? { content }
    public static func buildEither<T: View, F: View>(first: T) -> _ConditionalContent<T, F> { _ConditionalContent(storage: .trueContent(first)) }
    public static func buildEither<T: View, F: View>(second: F) -> _ConditionalContent<T, F> { _ConditionalContent(storage: .falseContent(second)) }
}
