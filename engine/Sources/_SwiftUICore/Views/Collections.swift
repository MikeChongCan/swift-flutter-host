import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Wrapping list elements

extension ViewList {
    /// Wraps every element with a modifier built from the element's traits (selection chrome,
    /// segments, tab bar items...).
    @MainActor
    func wrapped<M: ViewModifier>(in subgraph: Subgraph, _ makeModifier: @escaping @MainActor (ViewTraits, Subgraph) -> Attribute<M>) -> ViewList {
        mapElements(in: subgraph) { element in
            var copy = element
            copy.make = { placement in
                let modifier = makeModifier(element.traits, placement.subgraph)
                return M._makeView(modifier: _GraphValue(modifier), inputs: placement) { element.make($0) }
            }
            return copy
        }
    }
}

/// Builds a container from a content view's list, transforming the list first.
struct _ListTransformView<Content: View>: View {
    let content: Content
    let transform: @MainActor (ViewList, _ViewListInputs) -> ViewList
    let layout: AnyLayout

    var body: Never { primitiveBody(Self.self) }

    static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let list = Content._makeViewList(view: view.project(inputs) { $0.content }, inputs: inputs.listInputs).list
        let transform = AnyAttribute.withoutDependencies { view.attribute.value.transform }
        let transformed = transform(list, inputs.listInputs)
        let layout = view.project(inputs) { $0.layout }
        return inputs.makeLayoutContainer(layout: layout.attribute, list: transformed)
    }
}

extension _ListTransformView: _GraphComparable {
    nonisolated static func _isIdentical(_ lhs: _ListTransformView, _ rhs: _ListTransformView) -> Bool {
        _onMainActor { GraphComparison.isIdentical(lhs.content, rhs.content) }
    }
}

// MARK: - Selection

/// A type-erased selection binding shared by List / Picker / TabView.
@MainActor
struct SelectionContext {
    let isSelected: @MainActor (AnyHashable?) -> Bool
    let select: @MainActor (AnyHashable?) -> Void
    let id: ObjectIdentifier?
    /// The selected values (context menus act on them).
    var current: @MainActor () -> [AnyHashable] = { [] }
    /// A multiple selection only offers an edit control for a matching tag.
    var toggleAction: (@MainActor (AnyHashable?) -> (@MainActor () -> Void)?)?

    static func single<V: Hashable>(_ binding: Binding<V>) -> SelectionContext {
        SelectionContext(
            isSelected: { selectionMatches(AnyHashable(binding.wrappedValue), $0) },
            select: { tag in
                if let value = tag?.base as? V { binding.wrappedValue = value }
                else if let unwrapped = (tag?.base as Any?).flatMap({ $0 as? V }) { binding.wrappedValue = unwrapped }
            },
            id: nil,
            current: { [AnyHashable(binding.wrappedValue)] }
        )
    }

    static func optional<V: Hashable>(_ binding: Binding<V?>) -> SelectionContext {
        SelectionContext(
            isSelected: { tag in binding.wrappedValue.map { selectionMatches(AnyHashable($0), tag) } ?? false },
            select: { tag in binding.wrappedValue = tag?.base as? V },
            id: nil,
            current: { binding.wrappedValue.map { [AnyHashable($0)] } ?? [] }
        )
    }

    static func multiple<V: Hashable>(_ binding: Binding<Set<V>>) -> SelectionContext {
        SelectionContext(
            isSelected: { tag in (tag?.base as? V).map { binding.wrappedValue.contains($0) } ?? false },
            select: { tag in binding.wrappedValue = (tag?.base as? V).map { [$0] } ?? [] },
            id: nil,
            current: { binding.wrappedValue.map { AnyHashable($0) } },
            toggleAction: { tag in
                guard let value = tag?.base as? V else { return nil }
                return {
                    if binding.wrappedValue.contains(value) { binding.wrappedValue.remove(value) }
                    else { binding.wrappedValue.insert(value) }
                }
            }
        )
    }
}

// MARK: - List

public enum ListStyleKind: Hashable, Sendable { case automatic, plain, inset, insetGrouped, grouped, sidebar, bordered }

public protocol ListStyle {}
public struct DefaultListStyle: ListStyle { public init() {} }
public struct PlainListStyle: ListStyle { public init() {} }
public struct InsetListStyle: ListStyle {
    var alternatesRowBackgrounds = false
    public init() {}
    public init(alternatesRowBackgrounds: Bool) { self.alternatesRowBackgrounds = alternatesRowBackgrounds }
}
public struct InsetGroupedListStyle: ListStyle { public init() {} }
public struct SidebarListStyle: ListStyle { public init() {} }
public struct BorderedListStyle: ListStyle { public init() {} }
extension ListStyle where Self == DefaultListStyle { public static var automatic: DefaultListStyle { .init() } }
extension ListStyle where Self == PlainListStyle { public static var plain: PlainListStyle { .init() } }
extension ListStyle where Self == InsetListStyle {
    public static var inset: InsetListStyle { .init() }
    public static func inset(alternatesRowBackgrounds: Bool) -> InsetListStyle { .init(alternatesRowBackgrounds: alternatesRowBackgrounds) }
}
extension ListStyle where Self == InsetGroupedListStyle { public static var insetGrouped: InsetGroupedListStyle { .init() } }
extension ListStyle where Self == SidebarListStyle { public static var sidebar: SidebarListStyle { .init() } }
extension ListStyle where Self == BorderedListStyle { public static var bordered: BorderedListStyle { .init() } }

struct ListContextKey: EnvironmentKey { static let defaultValue: ListContext? = nil }
struct ListStyleKindKey: EnvironmentKey { static let defaultValue = ListStyleKind.automatic }
struct SidebarColumnKey: EnvironmentKey { static let defaultValue = false }
struct DefaultMinListRowHeightKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }
struct DefaultMinListHeaderHeightKey: EnvironmentKey { static let defaultValue: CGFloat? = nil }

extension EnvironmentValues {
    /// Set by `.environment(\.defaultMinListRowHeight, …)`; nil: the list style's own minimum.
    var _defaultMinListRowHeight: CGFloat? {
        get { self[DefaultMinListRowHeightKey.self] }
        set { self[DefaultMinListRowHeightKey.self] = newValue }
    }

    /// The minimum height of a list row (the list style's when unset: 24pt, 28pt in sidebars).
    public var defaultMinListRowHeight: CGFloat {
        get { self[DefaultMinListRowHeightKey.self] ?? 24 }
        set { self[DefaultMinListRowHeightKey.self] = newValue }
    }

    public var defaultMinListHeaderHeight: CGFloat? {
        get { self[DefaultMinListHeaderHeightKey.self] }
        set { self[DefaultMinListHeaderHeightKey.self] = newValue }
    }
}

/// A list style's measured macOS metrics.
enum ResolvedListStyle: Equatable {
    /// The default style: inset rows with separators.
    case automatic
    case inset, plain, bordered, sidebar
    case phoneGrouped, phonePlain, phoneSidebar
    /// The sidebar style inside a split view's sidebar column (no top inset: the column starts
    /// below the toolbar).
    case sidebarColumn

    var hasBackground: Bool { !isSidebar }
    var isSidebar: Bool { self == .sidebar || self == .sidebarColumn || self == .phoneSidebar }
    var usesPhoneCards: Bool { self == .phoneGrouped || self == .phoneSidebar }
    var isPhone: Bool { usesPhoneCards || self == .phonePlain }
    /// Rows are at least this tall (content is centered).
    var minRowHeight: CGFloat {
        if isPhone { return PhoneMetrics.rowContentHeight + 2 * PhoneMetrics.rowInset }
        return isSidebar ? 28 : 24
    }
    /// Desktop sidebars omit separators. Phone sidebars separate rows within a card.
    var showsSeparators: Bool { !isSidebar || self == .phoneSidebar }
    /// Padding around the rows (inside the background / border).
    var contentInsets: EdgeInsets {
        switch self {
        case .automatic, .inset, .sidebar: EdgeInsets(top: 10, leading: 10, bottom: 10, trailing: 10)
        case .sidebarColumn: EdgeInsets(top: 0, leading: 10, bottom: 10, trailing: 10)
        case .plain, .phoneGrouped, .phonePlain, .phoneSidebar: EdgeInsets()
        case .bordered: EdgeInsets(top: 1, leading: 1, bottom: 1, trailing: 1)
        }
    }
    /// Padding inside a row around its content.
    var rowInsets: EdgeInsets {
        switch self {
        case .automatic, .inset, .bordered: EdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)
        case .plain: EdgeInsets(top: 4, leading: 8, bottom: 4, trailing: 8)
        case .phoneGrouped, .phoneSidebar: EdgeInsets(top: PhoneMetrics.rowInset, leading: 20, bottom: PhoneMetrics.rowInset, trailing: 20)
        case .phonePlain: EdgeInsets(top: PhoneMetrics.rowInset, leading: 16, bottom: PhoneMetrics.rowInset, trailing: 16)
        case .sidebar, .sidebarColumn: EdgeInsets(top: 4, leading: 6, bottom: 4, trailing: 6)
        }
    }
}

@MainActor
struct ListContext {
    let selection: SelectionContext?
    let isForm: Bool
    var style: ResolvedListStyle = .automatic
    var gestures: _ListGestureState?
}

extension ListContext: _GraphComparable {
    nonisolated static func _isIdentical(_ lhs: ListContext, _ rhs: ListContext) -> Bool { false }
}

extension EnvironmentValues {
    var listContext: ListContext? {
        get { self[ListContextKey.self] }
        set { self[ListContextKey.self] = newValue }
    }

    /// Controls inside a grouped `Form` use the macOS row style: label leading, control trailing.
    var isInForm: Bool { listContext?.isForm ?? false }

    var listStyleKind: ListStyleKind {
        get { self[ListStyleKindKey.self] }
        set { self[ListStyleKindKey.self] = newValue }
    }

    /// Inside a split view's sidebar column (lists default to the sidebar style).
    var isSidebarColumn: Bool {
        get { self[SidebarColumnKey.self] }
        set { self[SidebarColumnKey.self] = newValue }
    }
}

extension View {
    public func listStyle<S: ListStyle>(_ style: S) -> some View {
        let kind: ListStyleKind
        switch style {
        case is PlainListStyle: kind = .plain
        case is InsetListStyle: kind = .inset
        case is InsetGroupedListStyle: kind = .insetGrouped
        case is GroupedListStyle: kind = .grouped
        case is SidebarListStyle: kind = .sidebar
        case is BorderedListStyle: kind = .bordered
        default: kind = .automatic
        }
        let stripes = (style as? InsetListStyle)?.alternatesRowBackgrounds == true
        return environment(\.listStyleKind, kind).transformEnvironment(\.tableStripes) { if stripes { $0 = .enabled } }
            .modifier(_InsetGroupedSupport(requested: kind == .insetGrouped))
    }
}

public enum VerticalEdge: Int8, CaseIterable, Codable, Hashable, Sendable {
    case top, bottom
    public struct Set: OptionSet, Sendable {
        public let rawValue: Int8
        public init(rawValue: Int8) { self.rawValue = rawValue }
        public static let top = Set(rawValue: 1)
        public static let bottom = Set(rawValue: 2)
        public static let all: Set = [.top, .bottom]
    }
}

public struct FormStyleConfiguration {
    public typealias Content = _StyleContent
    public let content: Content
}

@MainActor @preconcurrency
public protocol FormStyle {
    associatedtype Body: View
    typealias Configuration = FormStyleConfiguration
    @ViewBuilder func makeBody(configuration: Configuration) -> Body
}

/// Sections drawn as rounded groups.
public struct GroupedFormStyle: FormStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { _FormScroll(content: configuration.content, columns: false) }
}

/// Sections without group boxes; rows aligned in a column.
public struct ColumnsFormStyle: FormStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { _FormScroll(content: configuration.content, columns: true) }
}

public struct AutomaticFormStyle: FormStyle {
    public init() {}
    public func makeBody(configuration: Configuration) -> some View { _FormScroll(content: configuration.content, columns: false) }
}

struct _FormScroll<Content: View>: View {
    let content: Content
    let columns: Bool
    @State private var gestures = _ListGestureState()
    @Environment(\.interfaceFamily) private var family

    var body: some View {
        let style: ResolvedListStyle = family == .phone ? (columns ? .phonePlain : .phoneGrouped) : .automatic
        Group {
            if style.isPhone {
                _PhoneListScroll(content: content, style: style)
            } else {
                ScrollView {
                    _FormStack(content: content)
                        .frame(maxWidth: 640, alignment: .leading)
                        .padding(20)
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .environment(\.listContext, ListContext(selection: nil, isForm: true, style: style, gestures: gestures))
        .environment(\.formUsesColumns, columns)
    }
}

struct FormColumnsKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var formUsesColumns: Bool {
        get { self[FormColumnsKey.self] }
        set { self[FormColumnsKey.self] = newValue }
    }
}

extension View {
    public func formStyle<S: FormStyle>(_ style: S) -> some View {
        _setStyle(FormStyleConfiguration.self, _AnyStyle(style) { AnyView(style.makeBody(configuration: $0)) })
    }
}
extension FormStyle where Self == GroupedFormStyle { public static var grouped: GroupedFormStyle { .init() } }
extension FormStyle where Self == ColumnsFormStyle { public static var columns: ColumnsFormStyle { .init() } }
extension FormStyle where Self == AutomaticFormStyle { public static var automatic: AutomaticFormStyle { .init() } }

/// Row chrome: padding, full-width hit area, selection highlight, delete context action.
struct _ListRowModifier: ViewModifier {
    let isSelected: Bool
    let select: (@MainActor () -> Void)?
    let background: AnyView?
    let delete: (@MainActor () -> Void)?
    let isForm: Bool
    var style: ResolvedListStyle = .automatic
    var role: ListElementRole = .row
    var position = ListItemPosition()
    var rowInsets: EdgeInsets?
    var partialInsets = _PartialEdgeInsets()
    var separator = ListRowSeparatorConfiguration()
    var sectionSeparator = ListRowSeparatorConfiguration()
    var badge: Text?
    var itemTint: Color?
    var swipeActions: [AnyView] = []
    var reorder: (token: Int, index: Int, move: @MainActor (IndexSet, Int) -> Void)?
    var moveTarget: _ListMoveTarget?
    var rowDisabled = false
    var typeSelect: String?
    var tag: AnyHashable?
    var sectionActions: AnyView?
    var rowSpacing: CGFloat?
    var sectionSpacing: CGFloat?
    var sectionMargins = _PartialEdgeInsets()
    var outerMargins = EdgeInsets()
    var headerProminence = Prominence.standard
    var hasOutline = false
    var isNavigationLink = false
    var outlineLevel = 0
    var disclosure: Binding<Bool>?
    var showsSelectionControl = false
    var plainFormCell = false
    @Environment(\.tableStripes) private var stripes
    @Environment(\._defaultMinListRowHeight) private var minRowHeight

    /// Row index for alternating backgrounds (headers count; a leading header shifts by one).
    private var stripeIndex: Int { position.index + (position.first == .header ? 1 : 0) }

    /// Striped lists draw no separators.
    private var showsSeparators: Bool { style.showsSeparators && stripes != .enabled }

    func body(content: Content) -> some View {
        if style.isPhone {
            content.modifier(_PhoneListRow(row: self))
        } else if isForm {
            content
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .modifier(_OptionalTap(action: select))
                .modifier(_ListRowInteractions(swipeActions: swipeActions, delete: delete, reorder: reorder, target: moveTarget, rowDisabled: rowDisabled))
        } else if role == .header {
            header(content)
        } else if role == .accessory {
            // The hosted search field: a 28pt row reaching 8pt left of the rows' content and
            // 8pt from the list's trailing edge.
            let insets = contentInsets
            content
                .frame(maxWidth: .infinity)
                .frame(height: style.minRowHeight)
                .padding(.leading, insets.leading - 8)
                .padding(.trailing, -2)
                .padding(.top, position.index == 0 ? style.contentInsets.top : 0)
        } else if role == .sectionGap {
            // Between sections: 20pt; a leading gap stands in for the list's top inset.
            Color.clear.frame(height: position.index == 0 ? style.contentInsets.top : sectionSpacing ?? 20)
        } else {
            let insets = contentInsets
            // Every row but the last gets a separator (also before a section header).
            let showsBottomSeparator = separator.bottomVisibility == .visible
                || (separator.bottomVisibility == .automatic && showsSeparators && role == .row && position.next != nil)
            content
                .tint(itemTint)
                .padding(insets)
                .frame(maxWidth: .infinity, minHeight: minRowHeight ?? style.minRowHeight, alignment: .leading)
                .overlay(alignment: .leading) {
                    if let disclosure {
                        _OutlineDisclosureButton(isExpanded: disclosure).padding(.leading, insets.leading - (style == .plain ? 26 : 13))
                    }
                }
                .overlay(alignment: .trailing) {
                    if let badge { _ListRowBadge(badge: badge, isSidebar: style.isSidebar).padding(.trailing, insets.trailing) }
                }
                .background {
                    if isSelected {
                        RoundedRectangle(cornerRadius: 5).fill(Color.listSelection)
                    } else if let background {
                        background
                    } else if stripes == .enabled, role == .row, stripeIndex % 2 == 1 {
                        RoundedRectangle(cornerRadius: 5).fill(Color.tableStripe)
                    }
                }
                .overlay(alignment: .bottom) {
                    // Like NSTableView, stripes continue below the last row.
                    if stripes == .enabled, position.next == nil {
                        _ListFillerStripes(startIndex: stripeIndex + 1, rowHeight: style.minRowHeight)
                    }
                }
                .overlay(alignment: .bottom) {
                    // Separators between consecutive rows (and below section headers).
                    if showsBottomSeparator {
                        Rectangle().fill(separator.bottomTint ?? Color.separator).frame(height: 1)
                            .padding(.leading, insets.leading).padding(.trailing, style == .plain ? 0 : insets.trailing)
                    }
                }
                .overlay(alignment: .top) {
                    if separator.topVisibility == .visible {
                        Rectangle().fill(separator.topTint ?? Color.separator).frame(height: 1)
                            .padding(.leading, insets.leading).padding(.trailing, style == .plain ? 0 : insets.trailing)
                    }
                }
                .padding(.top, position.index == 0 ? style.contentInsets.top : 0)
                .padding(.bottom, position.next == .row ? rowSpacing ?? 0 : 0)
                .modifier(_OptionalTap(action: select))
                .modifier(_ListRowInteractions(swipeActions: swipeActions, delete: delete, reorder: reorder, target: moveTarget, rowDisabled: rowDisabled))
                .modifier(_TypeSelectRow(text: typeSelect, tag: tag))
        }
    }

    var contentInsets: EdgeInsets {
        var insets = partialInsets.applied(to: rowInsets ?? style.rowInsets)
        if style.isPhone {
            if showsSelectionControl { insets.leading += 40 }
            if hasOutline {
                insets.leading += CGFloat(outlineLevel) * 20
                if disclosure != nil { insets.trailing += 24 }
            }
        } else if hasOutline {
            // Desktop reserves a 13pt disclosure column before every outline row.
            insets.leading += (style == .plain ? 18 : 9) + CGFloat(outlineLevel) * 13
        }
        return insets
    }

    /// Section headers (measured: 11pt semibold; inset lists add 20pt between sections and a
    /// separator below; a leading header is pinned with a full-width line).
    @ViewBuilder private func header(_ content: Content) -> some View {
        headerChrome(content)
            .font(headerProminence == .increased ? .headline : nil)
            .overlay(alignment: .trailing) {
                if let sectionActions {
                    sectionActions.buttonStyle(.borderless).labelStyle(.iconOnly).padding(.trailing, style.rowInsets.trailing)
                }
            }
    }

    @ViewBuilder private func headerChrome(_ content: Content) -> some View {
        let isFirst = position.index == 0
        if style.isSidebar {
            // 19pt group rows; 13pt above every group row but the first.
            content
                .padding(.horizontal, 4)
                .padding(.top, isFirst ? 12.5 : 15.5)
                .padding(.bottom, 2.5)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            // Measured: the header text sits 7pt below the list top (inside a border) and 27pt
            // below the previous row (7 in plain lists); 7pt below it. Inset lists add their 10pt
            // top inset under a leading header, which is pinned with a full-width hairline.
            let isPlain = style == .plain
            let lines = showsSeparators && sectionSeparator.bottomVisibility != .hidden && position.next == .row
            let separatorTint = sectionSeparator.bottomTint ?? Color.separator
            content
                .padding(.horizontal, style.rowInsets.leading)
                .padding(.top, isFirst || isPlain ? 7 : 27)
                .padding(.bottom, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .overlay(alignment: .bottom) {
                    if isFirst, style.hasBackground {
                        VStack(spacing: 0) {
                            if lines && !isPlain {
                                Rectangle().fill(separatorTint).frame(height: 0.5)
                                    .padding(.horizontal, style.rowInsets.leading)
                            }
                            Rectangle().fill(Color.pinnedHeaderLine).frame(height: isPlain ? 1 : 0.5)
                                .padding(.horizontal, -style.contentInsets.leading)
                        }
                    } else if lines || sectionSeparator.bottomVisibility == .visible {
                        Rectangle().fill(separatorTint).frame(height: 1)
                            .padding(.horizontal, isPlain ? -style.contentInsets.leading : style.rowInsets.leading)
                    }
                }
                .padding(.top, isFirst && style == .bordered ? 1 : 0)
                .padding(.bottom, isFirst && (style == .automatic || style == .inset) ? 10 : 0)
        }
    }
}

/// Alternating stripes below a list's last row (zero height: drawn past the row's bottom).
struct _ListFillerStripes: View {
    let startIndex: Int
    let rowHeight: CGFloat

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<80, id: \.self) { offset in
                if (startIndex + offset) % 2 == 1 {
                    RoundedRectangle(cornerRadius: 5).fill(Color.tableStripe).frame(height: rowHeight)
                } else {
                    Color.clear.frame(height: rowHeight)
                }
            }
        }
        .frame(height: 0, alignment: .top)
        .allowsHitTesting(false)
    }
}

/// The disclosure chevron leads a desktop row and trails a phone row.
struct _OutlineDisclosureButton: View {
    let isExpanded: Binding<Bool>
    var phone = false
    var body: some View {
        let isExpanded = self.isExpanded
        let size: CGFloat = phone ? 44 : 13
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { isExpanded.wrappedValue.toggle() }
        } label: {
            Image(systemName: "chevron.right")
                .font(.system(size: phone ? 13 : 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .rotationEffect(.degrees(isExpanded.wrappedValue ? 90 : 0))
                .flipsForRightToLeftLayoutDirection(phone)
                .frame(width: size, height: size)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isExpanded.wrappedValue ? "Collapse" : "Expand")
    }
}

struct _OptionalTap: ViewModifier {
    let action: (@MainActor () -> Void)?
    func body(content: Content) -> some View {
        if let action { content.onTapGesture(perform: action) } else { content }
    }
}

struct _OptionalReorder: ViewModifier {
    let reorder: (token: Int, index: Int, move: @MainActor (IndexSet, Int) -> Void)?
    func body(content: Content) -> some View {
        #if canImport(UniformTypeIdentifiers)
        if let reorder { content.modifier(_RowReorder(token: reorder.token, index: reorder.index, move: reorder.move)) } else { content }
        #else
        content
        #endif
    }
}

struct _OptionalDeleteMenu: ViewModifier {
    let delete: (@MainActor () -> Void)?
    func body(content: Content) -> some View {
        if let delete {
            content.contextMenu { Button("Delete", role: .destructive, action: delete) }
        } else {
            content
        }
    }
}

extension ViewList {
    /// Applies list-row chrome using the environment's list context.
    @MainActor
    func listRows(in subgraph: Subgraph, environment: Attribute<EnvironmentValues>, hasOutline: Attribute<Bool>? = nil) -> ViewList {
        mapElements(in: subgraph) { element in
            var copy = element
            copy.make = { placement in
                let position = placement.listItem?.position(in: placement.subgraph)
                let id = placement.listItem?.id
                let modifier = makeObservedAttribute(placement.subgraph, of: _ListRowModifier.self) {
                    var row = makeListRowModifier(traits: element.traits, environment: environment.value)
                    row.moveTarget?.listID = id
                    row.role = element.traits.value(ListElementRoleKey.self)
                    row.position = position?.value ?? ListItemPosition()
                    // Desktop reserves a list-wide disclosure column. On a phone the root
                    // header has level zero and unrelated rows have no level at all.
                    let level = element.traits.value(OutlineLevelTraitKey.self)
                    row.hasOutline = row.style.isPhone ? level != nil : (hasOutline?.value ?? false)
                    row.isNavigationLink = element.traits.value(PhoneListLinkKey.self)
                    row.outlineLevel = level ?? 0
                    row.disclosure = element.traits.value(OutlineDisclosureTraitKey.self)
                    if row.style.isPhone, row.sectionMargins != _PartialEdgeInsets() {
                        row.outerMargins = phoneListDefaultMargins(grouped: row.style.usesPhoneCards, in: placement.host)
                    }
                    return row
                }
                return _ListRowModifier._makeView(modifier: _GraphValue(modifier), inputs: placement) { element.make($0) }
            }
            return copy
        }
    }
}

@MainActor
private func makeListRowModifier(traits: ViewTraits, environment: EnvironmentValues) -> _ListRowModifier {
    let context = environment.listContext
    let tag = traits.value(TagTraitKey.self)
    let selection = context?.selection
    var select: (@MainActor () -> Void)?
    var showsSelectionControl = false
    if let selection, !traits.value(SelectionDisabledTraitKey.self) {
        if context?.style.isPhone == true, let toggle = selection.toggleAction, environment.editMode?.wrappedValue.isEditing == true {
            select = toggle(tag)
            showsSelectionControl = select != nil
        } else {
            select = { selection.select(tag) }
        }
    }
    var delete: (@MainActor () -> Void)?
    let index = traits.value(DeleteIndexTraitKey.self)
    if let action = traits.value(DeleteActionTraitKey.self), let index, !traits.value(DeleteDisabledTraitKey.self) {
        delete = { action(IndexSet(integer: index)) }
    }
    let isSelected = tag != nil && (selection?.isSelected(tag) ?? false)
    var row = _ListRowModifier(
        isSelected: isSelected,
        select: select,
        background: traits.value(ListRowBackgroundTraitKey.self),
        delete: delete,
        isForm: context?.isForm ?? false,
        style: context?.style ?? .automatic
    )
    // A trait can go from nil to a value while a field is being edited.
    // Check whether the row declares it, never its value on this update.
    row.plainFormCell = row.isForm && selection == nil
        && traits[OutlineDisclosureTraitKey.self] == nil && traits[ListBadgeTraitKey.self] == nil
        && traits[ListRowBackgroundTraitKey.self] == nil && traits[SwipeActionsTraitKey.self] == nil
        && traits[DeleteActionTraitKey.self] == nil && traits[MoveActionTraitKey.self] == nil
        && traits[TypeSelectEquivalentTraitKey.self] == nil
    row.showsSelectionControl = showsSelectionControl
    row.rowInsets = traits.value(ListRowInsetsTraitKey.self)
    row.partialInsets = traits.value(ListRowPartialInsetsTraitKey.self)
    row.separator = traits.value(ListRowSeparatorTraitKey.self)
    row.sectionSeparator = traits.value(ListSectionSeparatorTraitKey.self)
    row.badge = traits.value(ListBadgeTraitKey.self)
    row.itemTint = traits.value(ListItemTintTraitKey.self)
    row.swipeActions = traits.value(SwipeActionsTraitKey.self)
    row.rowDisabled = traits.value(_ListRowDisabledTraitKey.self)
    if let move = traits.value(MoveActionTraitKey.self), let index {
        let token = traits.value(MoveTokenTraitKey.self)
        row.moveTarget = _ListMoveTarget(token: token, index: index, count: traits.value(_MoveCountTraitKey.self))
        if !traits.value(MoveDisabledTraitKey.self) { row.reorder = (token, index, move) }
    }
    row.typeSelect = traits.value(TypeSelectEquivalentTraitKey.self)
    row.tag = tag
    row.sectionActions = traits.value(SectionActionsTraitKey.self)
    row.rowSpacing = environment.listRowSpacing
    row.sectionSpacing = environment.listSectionSpacing
    row.sectionMargins = traits.value(ListSectionMarginsTraitKey.self)
    row.headerProminence = environment.headerProminence
    return row
}

public struct List<SelectionValue: Hashable, Content: View>: View {
    let content: Content
    let selection: SelectionContext?

    @Environment(\.listStyleKind) private var styleKind
    @Environment(\.isSidebarColumn) private var isSidebarColumn
    @Environment(\.interfaceFamily) private var family
    @Environment(\.editMode) private var editMode

    private var style: ResolvedListStyle {
        if family == .phone {
            switch styleKind {
            case .plain, .inset: return .phonePlain
            case .automatic, .insetGrouped, .grouped: return .phoneGrouped
            case .sidebar: return .phoneSidebar
            case .bordered: break
            }
        }
        return switch styleKind {
        case .plain: .plain
        case .inset, .insetGrouped, .grouped: .inset
        case .bordered: .bordered
        case .sidebar: isSidebarColumn ? .sidebarColumn : .sidebar
        case .automatic: isSidebarColumn ? .sidebarColumn : .automatic
        }
    }

    @Environment(\.scrollContentBackground) private var contentBackground
    @Environment(\._controlDesign) private var design
    @Environment(\.appearsActive) private var appearsActive
    @Environment(\.sidebarSearchField) private var sidebarSearch
    @State private var typeSelect = TypeSelectRegistry()
    @State private var gestures = _ListGestureState()

    private var background: Color {
        guard contentBackground != .hidden else { return .clear }
        if style.hasBackground { return .controlBackground }
        // A classic sidebar list outside a split view draws the sidebar material.
        return style == .sidebar && design == .classic ? .classicSidebar : .clear
    }

    public var body: some View {
        let style = self.style
        let insets = style.contentInsets
        let selection = self.selection
        let typeSelect = self.typeSelect
        // The first row/header carries the top inset (a leading section header is pinned there).
        // A sidebar list shows a pending `.sidebar` search field as its first row.
        let search = style.isSidebar ? sidebarSearch : nil
        let background = self.background
        Group {
            if style.isPhone {
                _PhoneListScroll(content: content, style: style)
                    .onChange(of: selection != nil && editMode?.wrappedValue.isEditing == true) { _, _ in
                        selection?.select(nil)
                    }
            } else {
                ScrollView {
                    _ListRows(content: content, accessory: search?.field)
                        .padding(EdgeInsets(top: 0, leading: insets.leading, bottom: insets.bottom, trailing: insets.trailing))
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                        // Sidebar rows use the body text style (stacked texts get its leading).
                        .transformEnvironment(\.font) { font in if style.isSidebar, font == nil { font = .body } }
                        // Sidebar rows dim in inactive windows (measured: secondary label color).
                        .transformEnvironment(\.foregroundStyles) { styles in
                            if style.isSidebar, !appearsActive, styles.isEmpty { styles = [AnyShapeStyle(HierarchicalShapeStyle.secondary)] }
                        }
                }
                .background(background)
            }
        }
        .environment(\.sidebarSearchField, nil)
        .environment(\._onSidebarMaterial, background == .classicSidebar)
        .transformPreference(ToolbarItemsKey.self) { items in
            guard let search else { return }
            var marker = ToolbarEntry(id: "search.hosted", placement: .automatic, content: AnyView(EmptyView()), environment: EnvironmentValues(), button: nil)
            marker.hostedSearch = ObjectIdentifier(search.token)
            items.append(marker)
        }
        .overlay {
            if style == .bordered { Rectangle().strokeBorder(Color.listBorder, lineWidth: 1) }
        }
        .environment(\.listContext, ListContext(selection: selection, isForm: false, style: style, gestures: gestures))
        .environment(\.typeSelectRegistry, typeSelect)
        .modifier(_KeyPressModifier(phases: .down, matches: { press in
            !press.characters.isEmpty && press.characters.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) }
        }, isOptional: true) { press in
            // Type-select: typing a row's equivalent selects it.
            guard press.modifiers.isEmpty, let selection, let tag = typeSelect.match(press.characters) else { return .ignored }
            selection.select(tag)
            return .handled
        })
    }
}

/// Rows of a list (top-level rows get row chrome; sections apply their own).
struct _ListRows<Content: View>: View {
    let content: Content
    /// A leading row supplied by the list itself (the hosted sidebar search field).
    var accessory: AnyView?
    var body: Never { primitiveBody(Self.self) }

    private struct Metadata: Equatable {
        var hasOutline = false
        var index: [ListSectionIndexEntry] = []
    }

    static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        var listInputs = inputs.listInputs
        let accessory = AnyView?._makeViewList(view: view.project(inputs) { $0.accessory }, inputs: listInputs).list
        let accessoryRole = Attribute(inputs.subgraph, value: ListElementRole.accessory)
        listInputs.flattensSections = true
        listInputs.outlineLevel = 0
        let phone = inputs.host.renderer.backend.interfaceFamily == .phone
        if phone {
            // Elements capture their environment before the row modifier runs.
            listInputs.environment = Attribute(inputs.subgraph) {
                var environment = inputs.environment.value
                environment.labelColors.levelsOfPrimary = true
                return environment
            }
        }
        let rows = Content._makeViewList(view: view.project(inputs) { $0.content }, inputs: listInputs).list
        let list = ViewList(nodes: [
            .nested(.index(0), accessory.mapElements(in: inputs.subgraph) { element in
                var copy = element
                copy.traits[ListElementRoleKey.self] = accessoryRole
                return copy
            }),
            .nested(.index(1), rows),
        ])
        let indexes = phone && inputs.requests(ListSectionIndexKey.self) ? inputs.scrollTargets : nil
        let metadata = Attribute<Metadata>(inputs.subgraph, isEqual: { $0 == $1 }) {
            var flat: [(ViewListID, ViewListElement)] = []
            list.flatten(into: &flat)
            var metadata = Metadata()
            let collectsSections = indexes != nil && inputs.environment.value.listSectionIndexVisibility != .hidden
            for (id, element) in flat where element.deferred == nil {
                // An outline always supplies its header and row traits before mounting its views.
                if element.traits[OutlineDisclosureTraitKey.self] != nil { metadata.hasOutline = true }
                if !collectsSections && metadata.hasOutline { break }
                guard collectsSections, let label = element.traits[ListSectionIndexLabelTraitKey.self]?.value else { continue }
                let role = element.traits.value(ListElementRoleKey.self)
                guard role == .header || role == .sectionGap else { continue }
                let target = ListSectionIndexTarget(row: id)
                metadata.index.append(ListSectionIndexEntry(id: target, label: label) { [weak indexes] in
                    indexes?.position(AnyHashable(target), anchor: .top)
                })
            }
            return metadata
        }
        let hasOutline = metadata.map(inputs.subgraph, isEqual: { $0 == $1 }) { $0.hasOutline }
        let chromed = list.listRows(in: inputs.subgraph, environment: inputs.environment, hasOutline: hasOutline)
        // Keep the held row alive when auto-scroll moves its original slot
        // offscreen. Releasing it re-filters the list even if scrolling stopped.
        let pinned: Attribute<ViewListID?>?
        if phone {
            pinned = makeObservedAttribute(inputs.subgraph, of: ViewListID?.self, isEqual: { $0 == $1 }) {
                inputs.environment.value.listContext?.gestures?.movingID
            }
        } else {
            pinned = nil
        }
        let leading = HorizontalAlignment.leading
        // The phone row chrome supplies a useful starting height. Build the
        // first window together instead of measuring one row to seed it.
        let rowEstimate: CGFloat? = phone ? AnyAttribute.withoutDependencies {
            let environment = inputs.environment.value
            let standard = environment.listContext?.style.minRowHeight ?? ResolvedListStyle.phonePlain.minRowHeight
            if let custom = environment._defaultMinListRowHeight {
                return custom.isFinite && custom >= standard ? custom : nil
            }
            return standard
        } : nil
        // Only section boundaries round phone cards. The viewport can cut any other row in half.
        var outputs = inputs.makeLazyStack(axis: .vertical, crossGuide: (leading.key, leading.id), spacing: 0, list: chromed,
                                    eagerLayout: inputs.constant(_VStackLayout(alignment: .leading, spacing: 0)), pinned: pinned,
                                    usesFullListPositions: phone, rowEstimate: rowEstimate)
        if indexes != nil { outputs.preferences[ListSectionIndexKey.self] = metadata.map(inputs.subgraph, isEqual: { $0 == $1 }) { $0.index } }
        return outputs
    }
}

extension List where SelectionValue == Never {
    public init(@ViewBuilder content: () -> Content) {
        self.content = content()
        self.selection = nil
    }
}

extension List {
    public init(selection: Binding<SelectionValue?>?, @ViewBuilder content: () -> Content) {
        self.content = content()
        self.selection = selection.map { .optional($0) }
    }

    @_disfavoredOverload public init(selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) {
        self.content = content()
        self.selection = .single(selection)
    }

    public init(selection: Binding<Set<SelectionValue>>?, @ViewBuilder content: () -> Content) {
        self.content = content()
        self.selection = selection.map { .multiple($0) }
    }
}

extension List {
    // Let bound collections use the editable initializer, including when editActions is omitted.
    @_disfavoredOverload public init<Data: RandomAccessCollection, RowContent: View>(_ data: Data, selection: Binding<SelectionValue?>, @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent) where Content == ForEach<Data, Data.Element.ID, RowContent>, Data.Element: Identifiable {
        self.content = ForEach(data, content: rowContent)
        self.selection = .optional(selection)
    }

    @_disfavoredOverload public init<Data: RandomAccessCollection, ID: Hashable, RowContent: View>(_ data: Data, id: KeyPath<Data.Element, ID>, selection: Binding<SelectionValue?>, @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent) where Content == ForEach<Data, ID, RowContent> {
        self.content = ForEach(data, id: id, content: rowContent)
        self.selection = .optional(selection)
    }
}

extension List where SelectionValue == Never {
    @_disfavoredOverload public init<Data: RandomAccessCollection, RowContent: View>(_ data: Data, @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent) where Content == ForEach<Data, Data.Element.ID, RowContent>, Data.Element: Identifiable {
        self.content = ForEach(data, content: rowContent)
        self.selection = nil
    }

    @_disfavoredOverload public init<Data: RandomAccessCollection, ID: Hashable, RowContent: View>(_ data: Data, id: KeyPath<Data.Element, ID>, @ViewBuilder rowContent: @escaping (Data.Element) -> RowContent) where Content == ForEach<Data, ID, RowContent> {
        self.content = ForEach(data, id: id, content: rowContent)
        self.selection = nil
    }
}

public enum DeleteIndexTraitKey: _ViewTraitKey {
    public static var defaultValue: Int? { nil }
}

// MARK: - onDelete / onMove (DynamicViewContent)

@MainActor
extension ForEach where Content: View {
    /// Adds a delete action (offered as a row context menu item inside List / Form).
    public func onDelete(perform action: ((IndexSet) -> Void)?) -> _DeletableForEach<Data, ID, Content> {
        editableRows.onDelete(perform: action)
    }

    /// Rows can be dragged to reorder them inside List.
    public func onMove(perform action: ((IndexSet, Int) -> Void)?) -> _DeletableForEach<Data, ID, Content> {
        editableRows.onMove(perform: action)
    }
    public func onInsert(of types: [String], perform action: @escaping (Int, [Any]) -> Void) -> ForEach { _noteUnsupported(self) }
}

public struct _DeletableForEach<Data: RandomAccessCollection, ID: Hashable, Content: View>: View {
    let base: ForEach<Data, ID, Content>
    let action: ((IndexSet) -> Void)?
    var moveAction: ((IndexSet, Int) -> Void)?

    public var body: Never { primitiveBody(Self.self) }

    public func onMove(perform action: ((IndexSet, Int) -> Void)?) -> _DeletableForEach {
        var copy = self
        copy.moveAction = action
        return copy
    }

    public func onDelete(perform action: ((IndexSet) -> Void)?) -> _DeletableForEach {
        _DeletableForEach(base: base, action: action, moveAction: moveAction)
    }

    public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        let base = ForEach<Data, ID, Content>.makeViewList(view: view.project(inputs) { $0.base }, inputs: inputs, recordsOffsets: true).list
        let action = Attribute<(@MainActor (IndexSet) -> Void)?>(inputs.subgraph) {
            guard let action = view.attribute.value.action else { return nil }
            return { action($0) }
        }
        let moveAction = Attribute<(@MainActor (IndexSet, Int) -> Void)?>(inputs.subgraph) {
            guard let action = view.attribute.value.moveAction else { return nil }
            return { action($0, $1) }
        }
        let token = Attribute<Int>(inputs.subgraph, value: ObjectIdentifier(moveAction).hashValue)
        let forEach = view.project(inputs) { $0.base }
        let count = Attribute<Int>(inputs.subgraph, isEqual: { $0 == $1 }) { forEach.value.data.count }
        let list = base.mapElements(in: inputs.subgraph) { element in
            var copy = element
            copy.traits[DeleteActionTraitKey.self] = action
            copy.traits[MoveActionTraitKey.self] = moveAction
            copy.traits[MoveTokenTraitKey.self] = token
            copy.traits[_MoveCountTraitKey.self] = count
            return copy
        }
        return _ViewListOutputs(list: list)
    }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        inputs.makeUnary(list: _makeViewList(view: view, inputs: inputs.listInputs).list)
    }
}

// MARK: - Form & Section

public struct Form<Content: View>: View {
    let content: Content
    public init(@ViewBuilder content: () -> Content) { self.content = content() }

    public var body: some View {
        _StyledView(configuration: FormStyleConfiguration(content: _StyleContent(content))) {
            AnyView(AutomaticFormStyle().makeBody(configuration: $0))
        }
    }
}

/// The form's sections, stacked (each section stays one grouped element).
struct _FormStack<Content: View>: View {
    let content: Content
    var body: Never { primitiveBody(Self.self) }

    static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        var listInputs = inputs.listInputs
        listInputs.groupsSections = true
        let list = Content._makeViewList(view: view.project(inputs) { $0.content }, inputs: listInputs).list
        return inputs.makeUnary(list: list, layout: _VStackLayout(alignment: .leading, spacing: 30))
    }
}

public struct Section<Parent: View, Content: View, Footer: View>: View {
    let header: Parent?
    let content: Content
    let footer: Footer?
    /// Nil: the section cannot be closed. A closed one shows its header only.
    var isExpanded: Binding<Bool>?
    @Environment(\.listContext) private var listContext
    @Environment(\.formUsesColumns) private var formUsesColumns
    @Environment(\._controlDesign) private var design

    public init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Parent, @ViewBuilder footer: () -> Footer) {
        self.header = header()
        self.content = content()
        self.footer = footer()
    }

    private static func makeRows(view: _GraphValue<Self>, inputs: _ViewListInputs) -> ViewList {
        guard AnyAttribute.withoutDependencies({ view.attribute.value.isExpanded != nil }) else {
            return Content._makeViewList(view: view.project(inputs) { $0.content }, inputs: inputs).list
        }
        return Content?._makeViewList(view: view.project(inputs) { $0.isExpanded?.wrappedValue == false ? nil : $0.content }, inputs: inputs).list
    }

    /// In lists, a section contributes its header, rows and footer as separate list elements.
    public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        // Forms draw each section as a group; elsewhere (lists, stacks) a section contributes
        // its header, content and footer as separate children.
        if inputs.groupsSections { return .unaryElement(view: view, inputs: inputs) }
        if !inputs.flattensSections {
            let (hasHeader, hasFooter) = AnyAttribute.withoutDependencies { (view.attribute.value.header != nil, view.attribute.value.footer != nil) }
            var nodes: [ViewList.Node] = []
            if hasHeader {
                nodes.append(.nested(.index(0), Parent?._makeViewList(view: view.project(inputs) { $0.header }, inputs: inputs).list))
            }
            nodes.append(.nested(.index(1), makeRows(view: view, inputs: inputs)))
            if hasFooter {
                nodes.append(.nested(.index(2), Footer?._makeViewList(view: view.project(inputs) { $0.footer }, inputs: inputs).list))
            }
            return _ViewListOutputs(list: ViewList(nodes: nodes))
        }
        let (hasHeader, hasFooter) = AnyAttribute.withoutDependencies { (view.attribute.value.header != nil, view.attribute.value.footer != nil) }
        var nodes: [ViewList.Node] = []
        func element<V: View>(_ role: ListElementRole, _ project: @escaping (Self) -> V) -> ViewList.Node {
            var traits = ViewTraits()
            let tracksHeader = role == .header && inputs.host.renderer.backend.interfaceFamily == .phone
                && !inputs.rawSectionHeaders && Parent.self is any PhoneSectionHeaderContent.Type
            let resolvedRole: Attribute<ListElementRole>
            if tracksHeader {
                resolvedRole = Attribute(inputs.subgraph, isEqual: { $0 == $1 }) {
                    let section = view.value
                    if section.isExpanded != nil { return .header } // Keep the disclosure control.
                    return section.header.hasPhoneSectionHeaderContent ? .header : .sectionGap
                }
            } else {
                resolvedRole = Attribute(inputs.subgraph, value: role)
            }
            traits[ListElementRoleKey.self] = resolvedRole
            let item = ViewListElement(traits: traits) { placement in
                var child = inputs.instantiate(placement)
                // Headers and footers use the surrounding ground's label colors.
                if placement.host.renderer.backend.interfaceFamily == .phone {
                    child.environment = Attribute(placement.subgraph) {
                        var environment = inputs.environment.value
                        environment.labelColors.levelsOfPrimary = false
                        if role == .footer {
                            environment.font = placement.environment.value.font
                            environment.foregroundStyles = placement.environment.value.foregroundStyles
                        }
                        return environment
                    }
                }
                return V._makeView(view: view.project(inputs) { project($0) }, inputs: child)
            }
            guard tracksHeader else { return .element(item) }
            // A lazy stack can retire an empty spacing slot at the viewport edge.
            // A newly visible header needs its own identity and measurement.
            let header = Attribute<ViewList>(inputs.subgraph, isEqual: ViewList.isStructurallyEqual) {
                let branch = resolvedRole.value == .header ? 0 : 1
                return ViewList(nodes: [.nested(.branch(branch), ViewList(element: item))])
            }
            return .dynamic(nil, header)
        }
        // Sections without a header are still separated (an empty spacer element).
        if hasHeader {
            if inputs.rawSectionHeaders {
                nodes.append(element(.header) { $0.header })
            } else {
                nodes.append(element(.header) { _ListSectionHeader(content: $0.header, isExpanded: $0.isExpanded) })
            }
        } else {
            nodes.append(element(.sectionGap) { _ in EmptyView() })
        }
        // Keep the last cell rounded even when a standalone row follows without a footer.
        let markRows = !hasFooter && !inputs.rawSectionHeaders && inputs.host.renderer.backend.interfaceFamily == .phone
        nodes.append(.nested(markRows ? .footerlessRows : .index(1), makeRows(view: view, inputs: inputs)))
        if hasFooter { nodes.append(element(.footer) { $0.footer }) }
        return _ViewListOutputs(list: ViewList(nodes: nodes))
    }

    public var body: some View {
        if listContext?.isForm == true, !formUsesColumns {
            // Grouped form section (macOS 26): bold header, rounded card with a hairline border,
            // trailing footer; 10pt between them and from the card edges.
            VStack(alignment: .leading, spacing: 10) {
                if let header {
                    header.font(.system(size: 13, weight: .semibold)).padding(.horizontal, 10)
                }
                if isExpanded?.wrappedValue != false {
                    _FormRows(content: content)
                        .background(Color.formSeparator)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background {
                            RoundedRectangle(cornerRadius: 6).fill(Color.formCard)
                                .overlay(RoundedRectangle(cornerRadius: 6).strokeBorder(Color.formCardBorder, lineWidth: 0.5))
                        }
                }
                if let footer {
                    // Classic: trailing 13pt primary; modern: leading 11pt secondary.
                    if design == .modern {
                        footer.font(.system(size: 11)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                    } else {
                        footer.font(.system(size: 13))
                            .frame(maxWidth: .infinity, alignment: .trailing)
                            .padding(.horizontal, 10)
                    }
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 4) {
                if let header {
                    header.font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        .padding(.horizontal, listContext?.isForm == true ? 4 : 8)
                }
                if isExpanded?.wrappedValue == false {
                    EmptyView()
                } else if listContext?.isForm == true {
                    _FormRows(content: content)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    _ListRows(content: content)
                }
                if let footer {
                    footer.font(.caption).foregroundStyle(.secondary).padding(.horizontal, 8)
                }
            }
            .padding(.bottom, listContext == nil ? 0 : 6)
        }
    }
}

/// Desktop lists use 11pt headers. Mobile lists scale a 17pt header with Dynamic Type.
struct _ListSectionHeader<Content: View>: View {
    let content: Content
    let isExpanded: Binding<Bool>?
    @Environment(\.listContext) private var context
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.defaultMinListHeaderHeight) private var headerHeight

    var body: some View {
        if let style = context?.style, style.isPhone {
            if let isExpanded {
                // One button owns the padded header. Hit testing still visits
                // controls in the label before falling back to this button.
                Button {
                    Self.toggle(isExpanded)
                } label: {
                    HStack {
                        styled
                        Spacer()
                        chevron(isExpanded.wrappedValue).accessibilityHidden(true)
                    }
                    .padding(.horizontal, style.rowInsets.leading)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: max(PhoneMetrics.tapHeight, headerHeight ?? 0), alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityElement(children: .combine)
                .accessibilityAddTraits([.isButton, .isHeader])
            } else {
                styled
                    .accessibilityAddTraits(.isHeader)
                    .padding(.horizontal, style.rowInsets.leading)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: headerHeight ?? PhoneMetrics.headerHeight, alignment: .leading)
            }
        } else if let isExpanded, context?.style.isSidebar == true {
            HStack {
                styled
                Spacer()
                Button {
                    Self.toggle(isExpanded)
                } label: {
                    chevron(isExpanded.wrappedValue).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded.wrappedValue ? "Collapse" : "Expand")
            }
        } else {
            styled
        }
    }

    private static func toggle(_ expanded: Binding<Bool>) {
        withAnimation(.easeInOut(duration: 0.2)) { expanded.wrappedValue.toggle() }
    }

    private func chevron(_ expanded: Bool) -> some View {
        Image(systemName: expanded ? "chevron.down" : "chevron.right")
            .font(.system(size: 10, weight: .semibold))
            .frame(width: 13, height: 13)
    }

    private var headerStyle: HierarchicalShapeStyle {
        if context?.style == .phoneSidebar { return isExpanded == nil ? .secondary : .primary }
        return context?.style.isSidebar == true ? .tertiary : .secondary
    }

    private var styled: some View {
        content
            .font(context?.style.isPhone == true ? .system(size: 17 * typeSize._scale, weight: .semibold) : .system(size: 11, weight: .semibold))
            .foregroundStyle(headerStyle)
    }
}

/// Form rows: one per element with dividers between them.
struct _FormRows<Content: View>: View {
    let content: Content
    var body: Never { primitiveBody(Self.self) }

    static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let list = Content._makeViewList(view: view.project(inputs) { $0.content }, inputs: inputs.listInputs).list
        let rows = list.wrapped(in: inputs.subgraph) { _, subgraph in
            Attribute<_FormRowModifier>(subgraph, value: _FormRowModifier())
        }
        return inputs.makeLayoutContainer(layout: inputs.constant(_VStackLayout(alignment: .leading, spacing: 1)), list: rows)
    }
}

/// A grouped form row (macOS 26 metrics): 10pt above and below the content, on the card color;
/// the 1pt gaps between rows show the separator color behind them.
struct _FormRowModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.formCard)
    }
}

extension Section where Parent == EmptyView, Footer == EmptyView {
    public init(@ViewBuilder content: () -> Content) {
        self.header = nil
        self.content = content()
        self.footer = nil
    }
}

extension Section where Parent == EmptyView {
    public init(@ViewBuilder content: () -> Content, @ViewBuilder footer: () -> Footer) {
        self.header = nil
        self.content = content()
        self.footer = footer()
    }
}

extension Section where Footer == EmptyView {
    public init(isExpanded: Binding<Bool>, @ViewBuilder content: () -> Content, @ViewBuilder header: () -> Parent) {
        self.init(content: content, header: header)
        self.isExpanded = isExpanded
    }

    public init(@ViewBuilder content: () -> Content, @ViewBuilder header: () -> Parent) {
        self.header = header()
        self.content = content()
        self.footer = nil
    }
}

extension Section where Parent == Text, Footer == EmptyView {
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, @ViewBuilder content: () -> Content) {
        self.header = Text(title)
        self.content = content()
        self.footer = nil
    }

    public init(_ titleKey: LocalizedStringKey, @ViewBuilder content: () -> Content) {
        self.header = Text(titleKey)
        self.content = content()
        self.footer = nil
    }

    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, isExpanded: Binding<Bool>, @ViewBuilder content: () -> Content) {
        self.init(isExpanded: isExpanded, content: content) { Text(title) }
    }

    public init(_ titleKey: LocalizedStringKey, isExpanded: Binding<Bool>, @ViewBuilder content: () -> Content) {
        self.init(isExpanded: isExpanded, content: content) { Text(titleKey) }
    }
}

// MARK: - Picker

public enum PickerStyleKind: Hashable, Sendable { case automatic, menu, segmented, radioGroup, inline, wheel, palette, navigationLink, tabs }

public protocol PickerStyle {}
public struct DefaultPickerStyle: PickerStyle { public init() {} }
public struct MenuPickerStyle: PickerStyle { public init() {} }
public struct SegmentedPickerStyle: PickerStyle { public init() {} }
public struct RadioGroupPickerStyle: PickerStyle { public init() {} }
public struct InlinePickerStyle: PickerStyle { public init() {} }
public struct WheelPickerStyle: PickerStyle { public init() {} }
public struct PalettePickerStyle: PickerStyle { public init() {} }
public struct NavigationLinkPickerStyle: PickerStyle { public init() {} }
extension PickerStyle where Self == DefaultPickerStyle { public static var automatic: DefaultPickerStyle { .init() } }
extension PickerStyle where Self == MenuPickerStyle { public static var menu: MenuPickerStyle { .init() } }
extension PickerStyle where Self == SegmentedPickerStyle { public static var segmented: SegmentedPickerStyle { .init() } }
extension PickerStyle where Self == RadioGroupPickerStyle { public static var radioGroup: RadioGroupPickerStyle { .init() } }
extension PickerStyle where Self == InlinePickerStyle { public static var inline: InlinePickerStyle { .init() } }
extension PickerStyle where Self == WheelPickerStyle { public static var wheel: WheelPickerStyle { .init() } }
extension PickerStyle where Self == PalettePickerStyle { public static var palette: PalettePickerStyle { .init() } }
extension PickerStyle where Self == NavigationLinkPickerStyle { public static var navigationLink: NavigationLinkPickerStyle { .init() } }

struct PickerStyleKey: EnvironmentKey { static let defaultValue = PickerStyleKind.automatic }

extension EnvironmentValues {
    var pickerStyle: PickerStyleKind {
        get { self[PickerStyleKey.self] }
        set { self[PickerStyleKey.self] = newValue }
    }
}

extension View {
    public func pickerStyle<S: PickerStyle>(_ style: S) -> some View {
        let kind: PickerStyleKind
        switch style {
        case is MenuPickerStyle: kind = .menu
        case is SegmentedPickerStyle: kind = .segmented
        case is PalettePickerStyle: kind = .palette
        case is TabsPickerStyle: kind = .tabs
        case is RadioGroupPickerStyle: kind = .radioGroup
        case is InlinePickerStyle: kind = .inline
        case is WheelPickerStyle: kind = .menu
        case is NavigationLinkPickerStyle: kind = .navigationLink
        default: kind = .automatic
        }
        return environment(\.pickerStyle, kind)
    }
}

/// Option lists and pushed pages outlive the body that created them. Keep their
/// reads and actions connected to the bindings of the mounted picker.
@propertyWrapper
struct PickerSources<Value>: _DynamicPropertyInstallable {
    let wrappedValue: [Binding<Value>]
    private var source: Attribute<[Binding<Value>]>?

    init(wrappedValue: [Binding<Value>]) { self.wrappedValue = wrappedValue }

    var current: [Binding<Value>] { source?.value ?? wrappedValue }

    mutating func _install(slot: inout AnyObject?, context: DynamicPropertyContext) {
        if let existing = slot as? Attribute<[Binding<Value>]> {
            existing.setSourceValueDuringUpdate(wrappedValue)
            source = existing
        } else {
            source = Attribute(context.subgraph, value: wrappedValue)
            slot = source
        }
    }
}

public struct Picker<Label: View, SelectionValue: Hashable, Content: View>: View {
    @PickerSources var selections: [Binding<SelectionValue>]
    var currentValueLabel: AnyView?

    var commonSelection: AnyHashable? {
        guard let first = selections.first else { return nil }
        let value = first.wrappedValue
        return selections.dropFirst().allSatisfy { $0.wrappedValue == value } ? AnyHashable(value) : nil
    }

    var selectionContext: SelectionContext {
        let sources = _selections
        return SelectionContext(isSelected: { tag in
            let bindings = sources.current
            return !bindings.isEmpty && bindings.allSatisfy { selectionMatches(AnyHashable($0.wrappedValue), tag) }
        }, select: { tag in
            for binding in sources.current { SelectionContext.single(binding).select(tag) }
        }, id: nil, current: { sources.current.map { AnyHashable($0.wrappedValue) } })
    }

    let label: Label
    let content: Content
    @Environment(\.pickerStyle) private var style
    @Environment(\.buttonDismissIsMenu) private var inMenu
    @Environment(\.labelsHidden) private var labelsHidden
    @Environment(\.isInForm) private var isInForm
    @Environment(\.interfaceFamily) private var interfaceFamily
    @Environment(\._horizontalRadioGroup) private var horizontalRadioGroup
    @Environment(\._controlDesign) private var design
    @Environment(\.navigationContext) private var navigation
    @State private var menuPresented = false

    public init(selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        _selections = PickerSources(wrappedValue: [selection])
        self.content = content()
        self.label = label()
    }

    public init<C: RandomAccessCollection>(sources: C, selection: KeyPath<C.Element, Binding<SelectionValue>>,
                                            @ViewBuilder content: () -> Content, @ViewBuilder label: () -> Label) {
        _selections = PickerSources(wrappedValue: sources.map { $0[keyPath: selection] })
        self.content = content()
        self.label = label()
    }

    /// The older label-first form (`Picker(selection:label:content:)`).
    public init(selection: Binding<SelectionValue>, label: Label, @ViewBuilder content: () -> Content) {
        _selections = PickerSources(wrappedValue: [selection])
        self.content = content()
        self.label = label
    }

    public var body: some View {
        if interfaceFamily == .phone, inMenu, style == .automatic || style == .inline {
            menuOptions.alignmentGuide(PhoneMenuRowEdge.guide) { _ in 0 }
        } else if style == .navigationLink {
            // The row pushes a page with the options. Without a navigation stack there is nowhere to go, as for a link.
            Button { _ = navigation?.pushView(AnyView(_PickerPage(context: selectionContext, title: label as? Text, content: content))) } label: {
                HStack(spacing: 8) {
                    if !labelsHidden { label }
                    Spacer(minLength: 8)
                    chosen.foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold)).foregroundStyle(.tertiary).accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(navigation == nil)
        } else if interfaceFamily == .phone, isInForm, !labelsHidden, style != .radioGroup, style != .inline, style != .segmented {
            _PhoneControlRow(label: label) { selector }
        } else if isInForm, !labelsHidden, style != .radioGroup, style != .inline, style != .segmented {
            // Grouped form row: label leading, a borderless pop-up trailing.
            _FormLabeledRow { label } control: { selector }
        } else {
            HStack(alignment: style == .radioGroup || style == .inline ? .firstTextBaseline : .center, spacing: 8) {
                if !labelsHidden && !(interfaceFamily == .phone && (style == .segmented || style == .tabs)) {
                    label
                    if isInForm { Spacer(minLength: 8) }
                }
                selector
            }
        }
    }

    /// The option that is selected.
    @ViewBuilder private var chosen: some View {
        if let currentValueLabel {
            currentValueLabel
        } else if commonSelection == nil {
            if !selections.isEmpty { Text(verbatim: "—") }
        } else {
            selectedOption
        }
    }

    private var selectedOption: some View {
        _ListTransformView(content: content, transform: { list, inputs in
            list.filtered(in: inputs.subgraph) { commonSelection }
        }, layout: AnyLayout(_ZStackLayout(alignment: .leading)))
        // The transform is installed when its list is made. A binding built from a value
        // snapshot gets a new getter on the next selection. Replace only the selected label.
        .id(commonSelection)
    }

    private var selectedValueName: String? {
        guard let current = commonSelection else { return nil }
        return _taggedViews(content).first { selectionMatches(current, $0.0) }
            .map { MenuItems.title(of: $0.1).0 }
            .flatMap { $0.isEmpty ? nil : $0 }
    }

    private var segmentedOptions: some View {
        let context = selectionContext
        return _ListTransformView(content: content, transform: { list, inputs in
            list.wrapped(in: inputs.subgraph) { traits, subgraph in
                makeObservedAttribute(subgraph, of: _SegmentModifier.self) {
                    let tag = traits.value(TagTraitKey.self)
                    return _SegmentModifier(isSelected: context.isSelected(tag), isTab: style == .tabs, select: { context.select(tag) })
                }
            }
        }, layout: AnyLayout(_SegmentedLayout(fitsWidth: interfaceFamily == .phone)))
            .background(RoundedRectangle(cornerRadius: interfaceFamily == .phone ? 16 : 6)
                .fill(interfaceFamily == .phone ? Color.secondaryBackground : style == .tabs ? Color.clear : Color.segmentedTrack))
            .accessibilityAddTraits(style == .tabs ? .isTabBar : [])
    }

    private var paletteOptions: some View {
        let context = selectionContext
        return _ListTransformView(content: content, transform: { list, inputs in
            list.wrapped(in: inputs.subgraph) { traits, subgraph in
                makeObservedAttribute(subgraph, of: PaletteOptionModifier.self) {
                    let tag = traits.value(TagTraitKey.self)
                    return PaletteOptionModifier(selected: context.isSelected(tag), select: { context.select(tag) })
                }
            }
        }, layout: AnyLayout(_HStackLayout(spacing: 6)))
    }

    private var menuOptions: some View {
        let context = selectionContext
        return _ListTransformView(content: content, transform: { list, inputs in
            list.wrapped(in: inputs.subgraph) { traits, subgraph in
                makeObservedAttribute(subgraph, of: _MenuOptionModifier.self) {
                    let tag = traits.value(TagTraitKey.self)
                    return _MenuOptionModifier(isSelected: context.isSelected(tag), select: { context.select(tag) })
                }
            }
        }, layout: AnyLayout(_VStackLayout(alignment: .leading, spacing: 0)))
            .frame(minWidth: interfaceFamily == .phone ? 250 : 140, alignment: .leading)
    }

    @ViewBuilder private var menuPopup: some View {
        let popup = Button { menuPresented = true } label: {
            if interfaceFamily == .phone {
                let secondary = isInForm && style == .automatic
                HStack(spacing: PhoneMetrics.menuValueSpacing) {
                    chosen
                    // Separate marks keep their width independent of the gap between them.
                    VStack(spacing: PhoneMetrics.menuChevronGap) {
                        Image(systemName: "chevron.up").resizable()
                            .frame(width: PhoneMetrics.menuChevron.width, height: PhoneMetrics.menuChevron.height)
                        Image(systemName: "chevron.down").resizable()
                            .frame(width: PhoneMetrics.menuChevron.width, height: PhoneMetrics.menuChevron.height)
                    }
                    .font(.system(size: PhoneMetrics.menuChevronSize, weight: .semibold))
                    .frame(width: PhoneMetrics.menuAccessoryWidth)
                    .accessibilityHidden(true)
                }
                .foregroundStyle(secondary ? AnyShapeStyle(Color.secondary) : AnyShapeStyle(.tint))
            } else {
                // Modern pop-ups: 15pt between the title and the arrows (7.5 classic / borderless);
                // classic ones stretch across the available width (arrows trailing).
                HStack(spacing: 0) {
                    chosen
                    if design == .classic && !isInForm {
                        Spacer(minLength: 7.5)
                    } else {
                        Color.clear.frame(width: isInForm || design == .classic ? 7.5 : 15, height: 0)
                    }
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).accessibilityHidden(true)
                }
            }
        }
        if interfaceFamily == .phone {
            popup
                .modifier(_PickerButtonStyle(borderless: isInForm, interfaceFamily: interfaceFamily))
                ._named(after: label)
                .accessibilityValue(selectedValueName ?? "")
                .modifier(_SheetModifier(isPresented: $menuPresented, onDismiss: nil, content: { menuOptions }, kind: .menu))
        } else {
            popup
                .modifier(_PickerButtonStyle(borderless: isInForm, interfaceFamily: interfaceFamily))
                .modifier(_SheetModifier(isPresented: $menuPresented, onDismiss: nil, content: { menuOptions }, kind: .menu))
        }
    }

    @ViewBuilder private var selector: some View {
        switch style {
            case .segmented, .tabs:
                if interfaceFamily == .phone {
                    let name = MenuItems.title(of: label).0
                    // The options capture the environment when their list is built,
                    // before the layout wraps individual segments in selection chrome.
                    let segments = segmentedOptions
                        .font(.footnote)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity)
                    if name.isEmpty {
                        segments
                    } else {
                        segments.accessibilityLabel(name)
                    }
                } else {
                    segmentedOptions
                }
            case .palette:
                paletteOptions
            case .radioGroup, .inline:
                let context = selectionContext
                _ListTransformView(content: content, transform: { list, inputs in
                    list.wrapped(in: inputs.subgraph) { traits, subgraph in
                        makeObservedAttribute(subgraph, of: _RadioModifier.self) {
                            let tag = traits.value(TagTraitKey.self)
                            return _RadioModifier(isSelected: context.isSelected(tag), select: { context.select(tag) })
                        }
                    }
                }, layout: isInForm || horizontalRadioGroup ? AnyLayout(_HStackLayout(spacing: horizontalRadioGroup && !isInForm ? 8 : 12)) : AnyLayout(_VStackLayout(alignment: .leading, spacing: 4)))
            default:
                menuPopup
            }
    }
}

/// Phone pop-ups are flat and have a full-size touch target. Desktop keeps its existing borderless or bordered style.
struct _PickerButtonStyle: ViewModifier {
    let borderless: Bool
    let interfaceFamily: InterfaceFamily
    @Environment(\._controlDesign) private var design
    func body(content: Content) -> some View {
        if interfaceFamily == .phone {
            content.buttonStyle(.plain).modifier(PhoneControlTarget(height: PhoneMetrics.rowContentHeight))
        } else if borderless {
            content.buttonStyle(.plain).frame(height: design == .modern ? 17.25 : 16)
        } else {
            content.buttonStyle(.bordered)
        }
    }
}

extension Picker where Label == Text {
    @_disfavoredOverload public init<S: StringProtocol>(_ title: S, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) {
        self.init(selection: selection, content: content) { Text(title) }
    }

    public init(_ titleKey: LocalizedStringKey, selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) {
        self.init(selection: selection, content: content) { Text(titleKey) }
    }
}

struct _SegmentModifier: ViewModifier {
    let isSelected: Bool
    var isTab = false
    let select: @MainActor () -> Void
    @Environment(\._controlDesign) private var design
    @Environment(\.interfaceFamily) private var interfaceFamily
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var enabled
    func body(content: Content) -> some View {
        if interfaceFamily == .phone {
            content
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity)
                .frame(minHeight: 28)
                .background {
                    if isSelected {
                        Capsule()
                            .fill(colorScheme == .dark ? Color(red: 0.412, green: 0.412, blue: 0.435) : Color.white)
                            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.24 : 0.12), radius: 2, y: 1)
                    }
                }
                .padding(2)
                .opacity(enabled ? 1 : 0.4)
                .contentShape(Rectangle())
                .onTapGesture { if enabled { select() } }
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        } else if isTab {
            content
                .padding(.horizontal, 10)
                .frame(maxWidth: .infinity)
                .frame(height: 28)
                .overlay(alignment: .bottom) {
                    if isSelected { Rectangle().fill(Color.accentColor).frame(height: 2) }
                }
                .opacity(enabled ? 1 : 0.4)
                .contentShape(Rectangle())
                .onTapGesture { if enabled { select() } }
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        } else {
            // macOS segmented control: 22pt tall segments, the selected one filled.
            content
                .padding(.horizontal, 7.25)
                .frame(maxWidth: .infinity)
                .frame(height: design == .modern ? 24 : 22)
                .background(RoundedRectangle(cornerRadius: 6).fill(isSelected ? Color.segmentedSelection : Color.clear))
                .contentShape(Rectangle())
                .onTapGesture(perform: select)
        }
    }
}

struct _RadioModifier: ViewModifier {
    let isSelected: Bool
    let select: @MainActor () -> Void
    func body(content: Content) -> some View {
        HStack(spacing: 5) {
            _RadioControl(isSelected: isSelected, select: select)
            content
        }
        .onTapGesture(perform: select)
    }
}

/// The options of a picker with the style `navigationLink`. Choosing one goes back.
struct _PickerPage<Content: View>: View {
    let context: SelectionContext
    let title: Text?
    let content: Content

    var body: some View {
        ScrollView {
            _ListTransformView(content: content, transform: { list, inputs in
                list.wrapped(in: inputs.subgraph) { traits, subgraph in
                    makeObservedAttribute(subgraph, of: _PickerPageRow.self) {
                        let tag = traits.value(TagTraitKey.self)
                        return _PickerPageRow(isSelected: context.isSelected(tag), select: { context.select(tag) })
                    }
                }
            }, layout: AnyLayout(_VStackLayout(alignment: .leading, spacing: 0)))
        }
        .navigationTitle(title ?? Text(verbatim: ""))
    }
}

struct _PickerPageRow: ViewModifier {
    let isSelected: Bool
    let select: @MainActor () -> Void
    @Environment(\.dismiss) private var dismiss
    func body(content: Content) -> some View {
        HStack(spacing: 8) {
            content
            Spacer(minLength: 0)
            Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(.tint).opacity(isSelected ? 1 : 0).accessibilityHidden(true)
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture {
            select()
            dismiss()
        }
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }
}

struct _MenuOptionModifier: ViewModifier {
    let isSelected: Bool
    let select: @MainActor () -> Void
    @Environment(\.resolvedButtonDismissAction) private var dismiss
    @Environment(\.interfaceFamily) private var interfaceFamily
    func body(content: Content) -> some View {
        if interfaceFamily == .phone {
            // The button closes the menu after its action.
            Button(action: select) { content }
                .buttonStyle(PhoneMenuButtonStyle(isOn: isSelected))
                .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        } else {
            HStack(spacing: 6) {
                Image(systemName: "checkmark").font(.system(size: 10, weight: .bold)).opacity(isSelected ? 1 : 0).accessibilityHidden(true)
                content
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .onTapGesture {
                select()
                dismiss?()
            }
            .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
        }
    }
}

// MARK: - TabView

public struct TabView<SelectionValue: Hashable, Content: View>: View {
    let selection: Binding<SelectionValue>?
    let content: Content

    public init(selection: Binding<SelectionValue>, @ViewBuilder content: () -> Content) {
        self.selection = selection
        self.content = content()
    }

    public init<T: TabContent>(selection: Binding<SelectionValue>, @TabContentBuilder<SelectionValue> content: () -> T)
    where Content == TabContentBuilder<SelectionValue>.Content<T>, T.TabValue == SelectionValue {
        self.selection = selection
        self.content = TabContentBuilder<SelectionValue>.Content(content: content())
    }

    public var body: some View {
        let selection = selection.map(SelectionContext.single)
        if let modern = content as? any TabViewContentProvider {
            _TabPresentation(nodes: modern.tabNodes(), selection: selection)
        } else {
            Group(subviews: content) { subviews in
                let nodes = subviews.enumerated().map { index, child in
                    let traits = child.element.traits
                    return TabNode.tab(TabEntry(id: .legacy(child.id), value: traits.value(TagTraitKey.self) ?? AnyHashable(index),
                                                role: nil, content: AnyView(child),
                                                label: traits.value(TabItemTraitKey.self) ?? AnyView(Text("Tab"))))
                }
                _TabPresentation(nodes: nodes, selection: selection)
            }
        }
    }
}

extension TabView where SelectionValue == Int {
    public init(@ViewBuilder content: () -> Content) {
        self.selection = nil
        self.content = content()
    }
}

extension TabView where SelectionValue == Never {
    public init<T: TabContent>(@TabContentBuilder<Never> content: () -> T)
    where Content == TabContentBuilder<Never>.Content<T>, T.TabValue == Never {
        self.selection = nil
        self.content = TabContentBuilder<Never>.Content(content: content())
    }
}

// MARK: - Grid

enum GridRowTraitKey: _ViewTraitKey {
    static var defaultValue: Int? { nil }
}

public struct GridRow<Content: View>: View {
    let alignment: VerticalAlignment?
    let content: Content

    public init(alignment: VerticalAlignment? = nil, @ViewBuilder content: () -> Content) {
        self.alignment = alignment
        self.content = content()
    }

    public var body: Never { primitiveBody(Self.self) }

    public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        let list = Content._makeViewList(view: view.project(inputs) { $0.content }, inputs: inputs).list
        GridRowCounter.value += 1
        let row = Attribute<Int?>(inputs.subgraph, value: GridRowCounter.value)
        return _ViewListOutputs(list: list.mapElements(in: inputs.subgraph) { element in
            var copy = element
            copy.traits[GridRowTraitKey.self] = row
            return copy
        })
    }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        inputs.makeLayoutContainer(layout: inputs.constant(_HStackLayout()), list: _makeViewList(view: view, inputs: inputs.listInputs).list)
    }
}

public struct Grid<Content: View>: View {
    let alignment: Alignment
    let horizontalSpacing: CGFloat?
    let verticalSpacing: CGFloat?
    let content: Content

    public init(alignment: Alignment = .center, horizontalSpacing: CGFloat? = nil, verticalSpacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.alignment = alignment
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
        self.content = content()
    }

    public var body: some View {
        GridLayout(alignment: alignment, horizontalSpacing: horizontalSpacing, verticalSpacing: verticalSpacing) { content }
    }
}

/// Lays out cells by `GridRow` membership: column widths are the max of their cells, row heights
/// the max of the row; views outside a row span all columns.
public struct GridLayout: Layout, Equatable {
    public var alignment: Alignment
    public var horizontalSpacing: CGFloat?
    public var verticalSpacing: CGFloat?

    public init(alignment: Alignment = .center, horizontalSpacing: CGFloat? = nil, verticalSpacing: CGFloat? = nil) {
        self.alignment = alignment
        self.horizontalSpacing = horizontalSpacing
        self.verticalSpacing = verticalSpacing
    }

    private var columnGap: CGFloat { horizontalSpacing ?? 8 }
    private var rowGap: CGFloat { verticalSpacing ?? 8 }

    private struct Row {
        var cells: [(index: Int, span: Int, unsizedWidth: Bool, unsizedHeight: Bool)] = []
        var isFullWidth = false
    }

    private func rows(_ subviews: Subviews) -> [Row] {
        var rows: [Row] = []
        var lastRowID: Int?? = .none
        for index in subviews.indices {
            let traits = subviews[index].traits
            let rowID = traits.value(GridRowTraitKey.self)
            let span = max(1, traits.value(GridCellColumnsTraitKey.self))
            let unsized = traits.value(GridCellUnsizedAxesTraitKey.self)
            if let rowID {
                if lastRowID != .some(rowID) { rows.append(Row()) }
                rows[rows.count - 1].cells.append((index, span, unsized.contains(.horizontal), unsized.contains(.vertical)))
            } else {
                rows.append(Row(cells: [(index, 1, true, unsized.contains(.vertical))], isFullWidth: true))
            }
            lastRowID = .some(rowID)
        }
        return rows
    }

    /// Distributes `available` among tracks like a stack: least flexible first, each offered an
    /// equal share of what is left (`size(track, proposal)` measures a track).
    private func distribute(_ count: Int, available: CGFloat, size: (Int, CGFloat?) -> CGFloat) -> [CGFloat] {
        let mins = (0..<count).map { size($0, 0) }
        let maxs = (0..<count).map { size($0, .infinity) }
        var result = Array(repeating: CGFloat(0), count: count)
        var remaining = max(0, available)
        var left = count
        for track in (0..<count).sorted(by: { (maxs[$0] - mins[$0], $0) < (maxs[$1] - mins[$1], $1) }) {
            let share = max(0, remaining / CGFloat(left))
            result[track] = size(track, share)
            remaining -= result[track]
            left -= 1
        }
        return result
    }

    /// Column widths (stack-like when the width is proposed; cells marked unsized and spanning
    /// cells don't size columns, spans then widen their columns evenly) and row heights.
    private func measure(_ subviews: Subviews, proposal: ProposedViewSize) -> (rows: [Row], widths: [CGFloat], heights: [CGFloat]) {
        let rows = rows(subviews)
        let columns = max(rows.filter { !$0.isFullWidth }.map { $0.cells.reduce(0) { $0 + $1.span } }.max() ?? 1, 1)
        var columnCells = Array(repeating: [Int](), count: columns)
        for row in rows where !row.isFullWidth {
            var column = 0
            for cell in row.cells {
                if cell.span == 1, !cell.unsizedWidth, column < columns { columnCells[column].append(cell.index) }
                column += cell.span
            }
        }
        func columnWidth(_ column: Int, _ width: CGFloat?) -> CGFloat {
            columnCells[column].map { subviews[$0].sizeThatFits(ProposedViewSize(width: width, height: nil)).width }.max() ?? 0
        }
        var widths: [CGFloat]
        if let width = proposal.width, width.isFinite {
            widths = distribute(columns, available: width - columnGap * CGFloat(columns - 1), size: columnWidth)
        } else {
            widths = (0..<columns).map { columnWidth($0, nil) }
        }
        for row in rows where !row.isFullWidth {
            var column = 0
            for cell in row.cells {
                if cell.span > 1, !cell.unsizedWidth, column < columns {
                    let end = min(column + cell.span, columns)
                    let current = widths[column..<end].reduce(0, +) + columnGap * CGFloat(end - column - 1)
                    let needed = subviews[cell.index].sizeThatFits(.unspecified).width
                    if needed > current {
                        let extra = (needed - current) / CGFloat(end - column)
                        for index in column..<end { widths[index] += extra }
                    }
                }
                column += cell.span
            }
        }
        let totalWidth = widths.reduce(0, +) + columnGap * CGFloat(columns - 1)
        func cellWidth(_ row: Row, _ column: Int, _ span: Int) -> CGFloat {
            if row.isFullWidth { return totalWidth }
            let end = min(column + span, columns)
            return widths[column..<end].reduce(0, +) + columnGap * CGFloat(max(end - column - 1, 0))
        }
        func rowHeight(_ rowIndex: Int, _ height: CGFloat?) -> CGFloat {
            var column = 0
            var result: CGFloat = 0
            for cell in rows[rowIndex].cells {
                if !cell.unsizedHeight {
                    let width = cellWidth(rows[rowIndex], column, cell.span)
                    result = max(result, subviews[cell.index].sizeThatFits(ProposedViewSize(width: width, height: height)).height)
                }
                column += cell.span
            }
            return result
        }
        let heights: [CGFloat]
        if let height = proposal.height, height.isFinite {
            heights = distribute(rows.count, available: height - rowGap * CGFloat(max(rows.count - 1, 0)), size: rowHeight)
        } else {
            heights = rows.indices.map { rowHeight($0, nil) }
        }
        return (rows, widths, heights)
    }

    public func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let (rows, widths, heights) = measure(subviews, proposal: proposal)
        let width = widths.reduce(0, +) + columnGap * CGFloat(max(widths.count - 1, 0))
        let height = heights.reduce(0, +) + rowGap * CGFloat(max(rows.count - 1, 0))
        return CGSize(width: width, height: height)
    }

    public func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let (rows, widths, heights) = measure(subviews, proposal: proposal)
        let totalWidth = widths.reduce(0, +) + columnGap * CGFloat(max(widths.count - 1, 0))
        // A column takes the `gridColumnAlignment` of any of its cells.
        var columnAlignments: [Int: HorizontalAlignment] = [:]
        for row in rows where !row.isFullWidth {
            var column = 0
            for cell in row.cells {
                if columnAlignments[column] == nil, let alignment = _onMainActor({ subviews[cell.index].traits.value(GridColumnAlignmentTraitKey.self) }) {
                    columnAlignments[column] = alignment
                }
                column += cell.span
            }
        }
        var y = bounds.minY
        for (rowIndex, row) in rows.enumerated() {
            var x = bounds.minX
            var column = 0
            for cell in row.cells {
                let cellWidth: CGFloat
                if row.isFullWidth {
                    cellWidth = totalWidth
                } else {
                    let end = min(column + cell.span, widths.count)
                    cellWidth = widths[column..<end].reduce(0, +) + columnGap * CGFloat(max(end - column - 1, 0))
                }
                let proposalSize = ProposedViewSize(width: cellWidth, height: heights[rowIndex])
                let size = subviews[cell.index].sizeThatFits(proposalSize)
                var dx: CGFloat
                switch (row.isFullWidth ? nil : columnAlignments[column]) ?? alignment.horizontal {
                case .leading: dx = 0
                case .trailing: dx = cellWidth - size.width
                default: dx = (cellWidth - size.width) / 2
                }
                var dy: CGFloat = alignment.vertical == .top ? 0 : alignment.vertical == .bottom ? heights[rowIndex] - size.height : (heights[rowIndex] - size.height) / 2
                if let anchor = _onMainActor({ subviews[cell.index].traits.value(GridCellAnchorTraitKey.self) }) {
                    dx = (cellWidth - size.width) * anchor.x
                    dy = (heights[rowIndex] - size.height) * anchor.y
                }
                subviews[cell.index].place(at: CGPoint(x: x + dx, y: y + dy), proposal: proposalSize)
                x += cellWidth + columnGap
                column += cell.span
            }
            y += heights[rowIndex] + rowGap
        }
    }
}

// MARK: - Lazy grids

public struct GridItem: Sendable, Hashable {
    public enum Size: Sendable, Hashable {
        case fixed(CGFloat)
        case flexible(minimum: CGFloat = 10, maximum: CGFloat = .infinity)
        case adaptive(minimum: CGFloat, maximum: CGFloat = .infinity)
    }

    public var size: Size
    public var spacing: CGFloat?
    public var alignment: Alignment?

    public init(_ size: Size = .flexible(), spacing: CGFloat? = nil, alignment: Alignment? = nil) {
        self.size = size
        self.spacing = spacing
        self.alignment = alignment
    }

    public static func == (lhs: GridItem, rhs: GridItem) -> Bool { lhs.size == rhs.size && lhs.spacing == rhs.spacing }
    public func hash(into hasher: inout Hasher) {
        hasher.combine(size)
        hasher.combine(spacing)
    }
}

extension GridItem: @unchecked Sendable {}

/// Lazy grid track sizing. Fixed items take their size; the
/// rest of the width (after the items' spacing) is shared equally by flexible items (clamped to
/// their range) and adaptive items (split into as many tracks of at least their minimum as fit).
/// Section headers and footers span the grid. The grid is as wide as its tracks.
struct _LazyGridLayout: Layout {
    let items: [GridItem]
    let spacing: CGFloat
    let axis: Axis
    var alignment: Alignment = .center

    struct Track: Equatable { var size: CGFloat; var gap: CGFloat; var alignment: Alignment? }

    func tracks(available: CGFloat) -> [Track] {
        let gaps = items.map { $0.spacing ?? 8 }
        var remaining = available - gaps.dropLast().reduce(0, +)
        var shared = 0
        for item in items {
            if case .fixed(let value) = item.size { remaining -= value } else { shared += 1 }
        }
        let share = shared > 0 ? max(0, remaining / CGFloat(shared)) : 0
        var result: [Track] = []
        for (index, item) in items.enumerated() {
            let gap = gaps[index]
            switch item.size {
            case .fixed(let value):
                result.append(Track(size: value, gap: gap, alignment: item.alignment))
            case let .flexible(minimum, maximum):
                result.append(Track(size: min(max(share, minimum), maximum), gap: gap, alignment: item.alignment))
            case let .adaptive(minimum, maximum):
                let count = max(1, Int(((share + gap) / (minimum + gap)).rounded(.down)))
                let width = min(maximum, max(minimum, (share - gap * CGFloat(count - 1)) / CGFloat(count)))
                for _ in 0..<count { result.append(Track(size: width, gap: gap, alignment: item.alignment)) }
            }
        }
        return result
    }

    /// Lazy grids are containers, not text: standard spacing around them.
    func spacing(subviews: Subviews, cache: inout Void) -> ViewSpacing { .default }

    static func fraction(_ guide: HorizontalAlignment) -> CGFloat {
        guide == .leading ? 0 : guide == .trailing ? 1 : 0.5
    }

    static func fraction(_ guide: VerticalAlignment) -> CGFloat {
        guide == .top ? 0 : guide == .bottom ? 1 : 0.5
    }

    func crossSize(_ tracks: [Track]) -> CGFloat {
        tracks.map(\.size).reduce(0, +) + tracks.dropLast().map(\.gap).reduce(0, +)
    }

    func cellPlacement(size: CGSize, lineSize: CGFloat, main: CGFloat, cross: CGFloat,
                       slot: CGFloat, alignment: Alignment) -> (CGPoint, ProposedViewSize) {
        let unit = axis == .vertical ? Self.fraction(alignment.horizontal) : Self.fraction(alignment.vertical)
        var origin = CGPoint.zero
        origin[axis] = main + (lineSize - size[axis]) / 2
        origin[axis.other] = cross + (slot - size[axis.other]) * unit
        return (origin, ProposedViewSize(main: size[axis], cross: slot, axis: axis))
    }

    private func isFullLine(_ subview: LayoutSubview) -> Bool {
        let role = subview.traits.value(ListElementRoleKey.self)
        return role == .header || role == .footer
    }

    /// Lines of subview indices (a header/footer is a line by itself).
    private func lines(_ subviews: Subviews, columns: Int) -> [[Int]] {
        var result: [[Int]] = []
        var current: [Int] = []
        for index in subviews.indices {
            if _onMainActor({ isFullLine(subviews[index]) }) {
                if !current.isEmpty { result.append(current); current = [] }
                result.append([index])
            } else {
                current.append(index)
                if current.count == columns { result.append(current); current = [] }
            }
        }
        if !current.isEmpty { result.append(current) }
        return result
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let available = proposal[axis.other].flatMap { $0.isFinite ? $0 : nil } ?? CGFloat(items.count) * 80
        let tracks = tracks(available: available)
        guard !tracks.isEmpty else { return .zero }
        let cross = crossSize(tracks)
        var main: CGFloat = 0
        let allLines = lines(subviews, columns: tracks.count)
        for line in allLines {
            var lineSize: CGFloat = 0
            for (column, index) in line.enumerated() {
                let full = line.count == 1 && _onMainActor { isFullLine(subviews[index]) }
                let size = subviews[index].sizeThatFits(ProposedViewSize(main: nil, cross: full ? cross : tracks[column].size, axis: axis))
                lineSize = max(lineSize, size[axis])
            }
            main += lineSize
        }
        main += spacing * CGFloat(max(allLines.count - 1, 0))
        return CGSize(main: main, cross: cross, axis: axis)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        // Tracks come from the proposed width (the grid itself is only as wide as its tracks).
        let tracks = tracks(available: proposal[axis.other].flatMap { $0.isFinite ? $0 : nil } ?? bounds.size[axis.other])
        guard !tracks.isEmpty else { return }
        let cross = crossSize(tracks)
        // The tracks are centered in the bounds.
        let crossStart = bounds.origin[axis.other] + max(0, (bounds.size[axis.other] - cross) / 2)
        var position = bounds.origin[axis]
        for line in lines(subviews, columns: tracks.count) {
            let full = line.count == 1 && _onMainActor { isFullLine(subviews[line[0]]) }
            let proposals = line.enumerated().map { column, _ in ProposedViewSize(main: nil, cross: full ? cross : tracks[column].size, axis: axis) }
            let sizes = zip(line, proposals).map { subviews[$0].sizeThatFits($1) }
            let lineSize = sizes.map { $0[axis] }.max() ?? 0
            var crossPosition = crossStart
            for (column, index) in line.enumerated() {
                let size = sizes[column]
                let slot = full ? cross : tracks[column].size
                let cellAlignment = full ? alignment : (tracks[column].alignment ?? alignment)
                let (point, proposal) = cellPlacement(size: size, lineSize: lineSize, main: position, cross: crossPosition,
                                                     slot: slot, alignment: cellAlignment)
                subviews[index].place(at: point, proposal: proposal)
                if !full { crossPosition += tracks[column].size + tracks[column].gap }
            }
            position += lineSize + spacing
        }
    }
}

/// The grid's children with section headers/footers as their own elements.
struct _LazyGridView<Content: View>: View {
    let layout: _LazyGridLayout
    let content: Content
    var body: Never { primitiveBody(Self.self) }

    static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        var listInputs = inputs.listInputs
        listInputs.flattensSections = true
        listInputs.rawSectionHeaders = true
        let list = Content._makeViewList(view: view.project(inputs) { $0.content }, inputs: listInputs).list
        let layout = Attribute<_LazyGridLayout>(inputs.subgraph) { view.attribute.value.layout }
        return inputs.makeLazyGrid(layout: layout, list: list)
    }
}

public struct LazyVGrid<Content: View>: View {
    let columns: [GridItem]
    let alignment: HorizontalAlignment
    let spacing: CGFloat?
    let content: Content

    public init(columns: [GridItem], alignment: HorizontalAlignment = .center, spacing: CGFloat? = nil, pinnedViews: PinnedScrollableViews = [], @ViewBuilder content: () -> Content) {
        self.columns = columns
        self.alignment = alignment
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        _LazyGridView(layout: _LazyGridLayout(items: columns, spacing: spacing ?? 8, axis: .vertical, alignment: Alignment(horizontal: alignment, vertical: .center)), content: content)
    }
}

public struct LazyHGrid<Content: View>: View {
    let rows: [GridItem]
    let alignment: VerticalAlignment
    let spacing: CGFloat?
    let content: Content

    public init(rows: [GridItem], alignment: VerticalAlignment = .center, spacing: CGFloat? = nil, pinnedViews: PinnedScrollableViews = [], @ViewBuilder content: () -> Content) {
        self.rows = rows
        self.alignment = alignment
        self.spacing = spacing
        self.content = content()
    }

    public var body: some View {
        _LazyGridView(layout: _LazyGridLayout(items: rows, spacing: spacing ?? 8, axis: .horizontal, alignment: Alignment(horizontal: .center, vertical: alignment)), content: content)
    }
}

public struct PinnedScrollableViews: OptionSet, Sendable {
    public let rawValue: Int
    public init(rawValue: Int) { self.rawValue = rawValue }
    public static let sectionHeaders = PinnedScrollableViews(rawValue: 1)
    public static let sectionFooters = PinnedScrollableViews(rawValue: 2)
}

// MARK: - ViewThatFits

public struct ViewThatFits<Content: View>: View {
    let axes: Axis.Set
    let content: Content

    public init(in axes: Axis.Set = [.horizontal, .vertical], @ViewBuilder content: () -> Content) {
        self.axes = axes
        self.content = content()
    }

    public var body: some View {
        _ViewThatFitsLayout(axes: axes) { content }
    }
}

/// Shows the first child whose ideal size fits the proposal along `axes`; the others are hidden.
struct _ViewThatFitsLayout: Layout, Equatable {
    let axes: Axis.Set

    private func choice(_ proposal: ProposedViewSize, _ subviews: Subviews) -> Int? {
        guard !subviews.isEmpty else { return nil }
        // Ask for the ideal size only on the axes being tested. A paragraph
        // still needs its proposed width to report its wrapped height.
        let measure = ProposedViewSize(
            width: axes.contains(.horizontal) ? nil : proposal.width,
            height: axes.contains(.vertical) ? nil : proposal.height
        )
        for index in subviews.indices {
            let ideal = subviews[index].sizeThatFits(measure)
            let fitsWidth = !axes.contains(.horizontal) || ideal.width <= (proposal.width ?? .infinity)
            let fitsHeight = !axes.contains(.vertical) || ideal.height <= (proposal.height ?? .infinity)
            if fitsWidth && fitsHeight { return index }
        }
        return subviews.count - 1
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        guard let index = choice(proposal, subviews) else { return .zero }
        return subviews[index].sizeThatFits(proposal)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let chosen = choice(proposal, subviews)
        for index in subviews.indices {
            if index == chosen {
                subviews[index].place(at: bounds.origin, proposal: proposal)
            } else {
                subviews[index].hide()
            }
        }
    }
}

// MARK: - Searchable

extension View {
    public func searchable(text: Binding<String>, placement: SearchFieldPlacement = .automatic, prompt: Text? = nil) -> some View {
        _Searchable(content: self, text: text, isPresented: nil, promptText: prompt, placement: placement)
    }

    @_disfavoredOverload public func searchable<S: StringProtocol>(text: Binding<String>, placement: SearchFieldPlacement = .automatic, prompt: S) -> some View {
        searchable(text: text, placement: placement, prompt: Text(prompt))
    }

    public func searchable(text: Binding<String>, placement: SearchFieldPlacement = .automatic, prompt: LocalizedStringKey) -> some View {
        searchable(text: text, placement: placement, prompt: Text(prompt))
    }

    /// `isPresented` follows (and drives) whether the search field is active.
    public func searchable(text: Binding<String>, isPresented: Binding<Bool>, placement: SearchFieldPlacement = .automatic, prompt: Text? = nil) -> some View {
        _Searchable(content: self, text: text, isPresented: isPresented, promptText: prompt, placement: placement)
    }

    @_disfavoredOverload public func searchable<S: StringProtocol>(text: Binding<String>, isPresented: Binding<Bool>, placement: SearchFieldPlacement = .automatic, prompt: S) -> some View {
        searchable(text: text, isPresented: isPresented, placement: placement, prompt: Text(prompt))
    }

}

public struct SearchFieldPlacement: Hashable, Sendable {
    enum Kind: Hashable, Sendable { case automatic, toolbar, toolbarPrincipal, sidebar, navigationBarDrawer }
    let kind: Kind
    var drawerDisplayMode: NavigationBarDrawerDisplayMode = .automatic
    public static let automatic = SearchFieldPlacement(kind: .automatic)
    public static let toolbar = SearchFieldPlacement(kind: .toolbar)
    public static let toolbarPrincipal = SearchFieldPlacement(kind: .toolbarPrincipal)
    public static let sidebar = SearchFieldPlacement(kind: .sidebar)
    public static let navigationBarDrawer = SearchFieldPlacement(kind: .navigationBarDrawer)
    public enum NavigationBarDrawerDisplayMode: Hashable, Sendable { case automatic, always }
    public static func navigationBarDrawer(displayMode: NavigationBarDrawerDisplayMode) -> SearchFieldPlacement {
        SearchFieldPlacement(kind: .navigationBarDrawer, drawerDisplayMode: displayMode)
    }
}

@MainActor
enum GridRowCounter {
    static var value = 0
}

/// Segmented control layout: equal-width segments filling the offered width (ideal: widest × n).
struct _SegmentedLayout: Layout, Equatable {
    var fitsWidth = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        guard !subviews.isEmpty else { return .zero }
        if fitsWidth, let width = proposal.width, width.isFinite {
            let cell = ProposedViewSize(width: width / CGFloat(subviews.count), height: nil)
            return CGSize(width: width, height: subviews.map { $0.sizeThatFits(cell).height }.max() ?? 0)
        }
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let ideal = (sizes.map(\.width).max() ?? 0) * CGFloat(subviews.count)
        var width = ideal
        if let proposed = proposal.width, proposed.isFinite { width = max(proposed, ideal) }
        return CGSize(width: width, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        guard !subviews.isEmpty else { return }
        let width = bounds.width / CGFloat(subviews.count)
        for (index, subview) in subviews.enumerated() {
            subview.place(at: CGPoint(x: bounds.minX + CGFloat(index) * width, y: bounds.minY), proposal: ProposedViewSize(width: width, height: bounds.height))
        }
    }
}

/// Views around a sidebar-adaptable tab view's tab list.
struct TabSidebarExtras {
    var header: AnyView?
    var footer: AnyView?
    var bottomBar: AnyView?
    var toolbar: AnyView?
}

struct TabSidebarExtrasKey: EnvironmentKey { static let defaultValue = TabSidebarExtras() }

extension EnvironmentValues {
    var _tabSidebarExtras: TabSidebarExtras {
        get { self[TabSidebarExtrasKey.self] }
        set { self[TabSidebarExtrasKey.self] = newValue }
    }
}

extension View {
    public func tabViewSidebarHeader<V: View>(@ViewBuilder content: () -> V) -> some View {
        let view = AnyView(content())
        return transformEnvironment(\._tabSidebarExtras) { $0.header = view }
    }

    public func tabViewSidebarFooter<V: View>(@ViewBuilder content: () -> V) -> some View {
        let view = AnyView(content())
        return transformEnvironment(\._tabSidebarExtras) { $0.footer = view }
    }

    public func tabViewSidebarBottomBar<V: View>(@ViewBuilder content: () -> V) -> some View {
        let view = AnyView(content())
        return transformEnvironment(\._tabSidebarExtras) { $0.bottomBar = view }
    }
}
