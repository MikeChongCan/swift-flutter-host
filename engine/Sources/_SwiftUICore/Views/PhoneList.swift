import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

struct _InsetGroupedSupport: ViewModifier {
    let requested: Bool
    @Environment(\.interfaceFamily) var family

    func body(content: Content) -> some View {
        content._unsupported(requested && family == .desktop, "listStyle insetGrouped")
    }
}

/// Each navigation level reads only the visible list background in its own content.
struct PhoneGroupedListKey: PreferenceKey {
    static var defaultValue: Bool { false }
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

/// Read only builder structure. Custom views and modifiers keep their header
/// layout, and nothing needs to evaluate their bodies to classify a section.
@MainActor
protocol PhoneSectionHeaderContent {
    var hasPhoneSectionHeaderContent: Bool { get }
}

@MainActor
private func hasHeaderContent(_ view: any View) -> Bool {
    (view as? any PhoneSectionHeaderContent)?.hasPhoneSectionHeaderContent ?? true
}

extension EmptyView: PhoneSectionHeaderContent {
    var hasPhoneSectionHeaderContent: Bool { false }
}

extension Optional: PhoneSectionHeaderContent where Wrapped: View {
    var hasPhoneSectionHeaderContent: Bool { map { hasHeaderContent($0) } ?? false }
}

extension Group: PhoneSectionHeaderContent where Content: View {
    var hasPhoneSectionHeaderContent: Bool { hasHeaderContent(content) }
}

extension _ConditionalContent: PhoneSectionHeaderContent where TrueContent: View, FalseContent: View {
    var hasPhoneSectionHeaderContent: Bool {
        switch storage {
        case .trueContent(let view): hasHeaderContent(view)
        case .falseContent(let view): hasHeaderContent(view)
        }
    }
}

extension TupleContent: PhoneSectionHeaderContent where repeat each Content: View {
    var hasPhoneSectionHeaderContent: Bool { _children.contains { hasHeaderContent($0) } }
}

extension TupleView: PhoneSectionHeaderContent {
    var hasPhoneSectionHeaderContent: Bool { _children.contains { hasHeaderContent($0) } }
}

extension AnyView: PhoneSectionHeaderContent {
    var hasPhoneSectionHeaderContent: Bool { hasHeaderContent(storage.anyView) }
}

private enum PhoneListColors {
    static let card = Color.dynamic(Color.rgb(1, 1, 1), Color.rgb(28 / 255, 28 / 255, 30 / 255))
    static let sheetCard = Color.dynamic(Color.rgb(1, 1, 1), Color.rgb(44 / 255, 44 / 255, 46 / 255))
    static let separator = Color.dynamic(Color.rgb(0, 0, 0, 0.09), Color.rgb(1, 1, 1, 0.13))
    // The native glass card shifts its backdrop by about 15 RGB levels.
    // A translucent fill approximates that shift without compositing each row into a layer.
    // On the grouped ground the dimmed blue channel remains slightly stronger.
    static let glassCard = Color.dynamic(Color.rgb(0, 0, 0.12, 0.067), Color.rgb(1, 1, 1, 0.08))
    static let glassSeparator = Color.dynamic(Color.rgb(0, 0, 0, 0.105),
                                              Color.rgb(188 / 255, 188 / 255, 194 / 255, 0.22))
}

/// Lists and forms use the same flattened, lazy rows.
struct _PhoneListScroll<Content: View>: View {
    let content: Content
    let style: ResolvedListStyle
    @Environment(\.scrollContentBackground) var background
    @Environment(\.isPhoneSheet) var isSheet
    @Environment(\.hasCustomSheetBackground) var customBackground
    @Environment(\.phoneSheetGlass) private var glass
    @Environment(\.listSectionIndexVisibility) private var indexVisibility

    private var ground: Color {
        if background == .hidden { return .clear }
        // A visible grouped scroll background covers a custom presentation background.
        return _PhoneNavigationLevel.pageBackground(grouped: style.usesPhoneCards, sheet: isSheet,
                                                    custom: customBackground && !style.usesPhoneCards, glass: glass)
    }

    @ViewBuilder
    private var groundLayer: some View {
        if isSheet && !customBackground {
            // A viewport resize may still be animating the old ground.
            // Replace only its paint layer when the sheet switches material.
            Rectangle().fill(ground).id(glass).transition(.identity)
        } else {
            Rectangle().fill(ground)
        }
    }

    var body: some View {
        ScrollView {
            _ListRows(content: content)
                .transformEnvironment(\.font) { font in
                    // Resolve at the leaf so each row can override Dynamic Type.
                    if font == nil { font = Font(base: .scaledSystem(size: 17)) }
                }
                .modifier(_PhoneListMargins(grouped: style.usesPhoneCards))
                .frame(maxWidth: .infinity)
        }
        .modifier(_BackgroundModifier(background: groundLayer, alignment: .center, ignoresSafeAreaEdges: .all))
        .preference(key: PhoneGroupedListKey.self, value: style.usesPhoneCards && background != .hidden && !customBackground)
        .overlayPreferenceValue(ListSectionIndexKey.self, alignment: .trailing) { entries in
            if indexVisibility != .hidden && !entries.isEmpty { ListSectionIndexRail(entries: entries) }
        }
        .transformPreference(ListSectionIndexKey.self) { $0 = [] }
    }
}

@MainActor
func phoneListDefaultMargins(grouped: Bool, in host: ViewGraph) -> EdgeInsets {
    let safe = host.safeAreas.value.combined.physical(host.hostLayoutDirection)
    let margin: CGFloat = grouped ? 16 : 0
    return EdgeInsets(leading: safe.leading > 0 ? 0 : margin, bottom: margin,
                      trailing: safe.trailing > 0 ? 0 : margin)
}

/// A navigation bar needs the row preferences before it can place its list.
/// Keep the horizontal margins in layout, independent of the list's own frame.
private struct _PhoneListMargins: ViewModifier {
    let grouped: Bool
    typealias Body = Never

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
                          body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        unowned let host = inputs.host
        let defaults = Attribute<EdgeInsets>(inputs.subgraph, isEqual: { $0 == $1 }) {
            phoneListDefaultMargins(grouped: modifier.value.grouped, in: host)
        }
        return inputs.makeUnaryLayout(component: "listWidth", body: { rows in
            rows.makeUnaryLayout(component: "listMargins", body: body) { child, path in
                PaddingComputer(insets: defaults.value, child: child, path: path, tracer: inputs.tracer)
            }
        }) { child, path in
            let safe = host.safeAreas.value.combined
            let limit: CGFloat = safe.horizontal > 0 ? .infinity : 700
            let frame = _FlexFrameLayout(minWidth: nil, idealWidth: nil, maxWidth: limit,
                                         minHeight: nil, idealHeight: nil, maxHeight: nil, alignment: .center)
            return frame.makeComputer(child: child, path: path, tracer: inputs.tracer)
        }
    }
}

/// A direct link owns the row padding so the entire cell is its tap target.
/// Links embedded in a compound row retain the compound row's padding.
struct PhoneListLinkKey: _ViewTraitKey { static let defaultValue = false }

struct PhoneListLinkMetrics: Equatable {
    let insets: EdgeInsets
    let minimumHeight: CGFloat
}

private enum PhoneListLinkMetricsKey: EnvironmentKey {
    static let defaultValue: PhoneListLinkMetrics? = nil
}

extension EnvironmentValues {
    var phoneListLinkMetrics: PhoneListLinkMetrics? {
        get { self[PhoneListLinkMetricsKey.self] }
        set { self[PhoneListLinkMetricsKey.self] = newValue }
    }
}

struct _PhoneListRow: ViewModifier {
    let row: _ListRowModifier
    @Environment(\.layoutDirection) var direction
    @Environment(\.dynamicTypeSize) var typeSize
    @Environment(\.isPhoneSheet) var isSheet
    @Environment(\.phoneSheetGlass) private var glass
    @Environment(\._defaultMinListRowHeight) var minimumHeight
    @Environment(\.tableStripes) var stripes

    @Environment(\.phoneBarMode) private var barMode

    private var firstGap: CGFloat {
        guard row.position.index == 0 else { return 0 }
        switch barMode?.value ?? .absent {
        case .large: return 0
        case .absent: guard isSheet && grouped else { return 0 }
        case .inline: break
        }
        if row.role == .header { return grouped ? 0 : PhoneMetrics.sectionHeaderGap }
        return grouped ? row.sectionSpacing ?? PhoneMetrics.groupSpacing : 0
    }

    private var sectionGap: CGFloat {
        guard grouped && row.position.index != 0 else { return firstGap }
        if let spacing = row.sectionSpacing { return spacing }
        // A footer already carries the bottom inset before a titled section.
        if row.position.previous == .footer { return row.role == .header ? 0 : PhoneMetrics.afterFooter }
        // A titled group uses half the usual gap before its header. Keep the half point until layout.
        return row.role == .header ? PhoneMetrics.groupSpacing / 2 : PhoneMetrics.groupSpacing
    }

    private var grouped: Bool { row.style.usesPhoneCards }
    private var start: Bool { row.position.previous != .row }
    private var end: Bool { row.position.next != .row }

    private var card: Color {
        if row.isSelected { return row.style.isSidebar ? .listSelection : _PhoneListButtonRow.highlight }
        if stripes == .enabled, row.position.index % 2 == 1 { return .tableStripe }
        if !grouped { return _PhoneNavigationLevel.systemBackground }
        let standard = isSheet ? PhoneListColors.sheetCard : PhoneListColors.card
        return glass ? PhoneListColors.glassCard : standard
    }

    private var corners: UnevenRoundedRectangle {
        let top: CGFloat = grouped && (start || row.position.clearAbove) ? PhoneMetrics.groupRadius : 0
        let bottom: CGFloat = grouped && (end || row.position.clearBelow) ? PhoneMetrics.groupRadius : 0
        return UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom,
                                      bottomTrailingRadius: bottom, topTrailingRadius: top)
    }

    func body(content: Content) -> some View {
        // A margin can change while the keyboard is composing. Switching
        // branches here would replace the field and lose its input session.
        let margins = row.sectionMargins
        let defaults = row.outerMargins
        // The row gap and the final section inset are mutually exclusive.
        // Both sit outside the clipped cell.
        let bottom = end ? (row.position.next == .footer ? 0 : sectionBottom(default: 0)) : row.rowSpacing ?? 0
        return sectionElement(content).padding(EdgeInsets(
            top: row.role == .row ? firstGap : 0,
            leading: margins.leading.map { $0 - defaults.leading } ?? 0,
            bottom: row.role == .row ? bottom : 0,
            trailing: margins.trailing.map { $0 - defaults.trailing } ?? 0
        ))
    }

    @ViewBuilder private func sectionElement(_ content: Content) -> some View {
        switch row.role {
        case .header:
            content
                .overlay(alignment: .trailing) {
                    if let actions = row.sectionActions {
                        actions.buttonStyle(.borderless).labelStyle(.iconOnly).padding(.horizontal, row.style.rowInsets.trailing)
                    }
                }
                .padding(.top, row.sectionMargins.top ?? sectionGap)
        case .footer:
            content
                .font(.system(size: 13 * typeSize._scale))
                .foregroundStyle(.secondary)
                .padding(EdgeInsets(top: grouped ? PhoneMetrics.footerTop : 4,
                                    leading: row.style.rowInsets.leading,
                                    bottom: sectionBottom(default: grouped ? PhoneMetrics.footerBottom : 0),
                                    trailing: row.style.rowInsets.leading))
                .frame(maxWidth: .infinity, alignment: .leading)
        case .sectionGap:
            Color.clear.frame(height: row.sectionMargins.top ?? sectionGap)
        case .accessory:
            content.frame(maxWidth: .infinity)
        case .row:
            cell(content)
        }
    }

    private func sectionBottom(default defaultValue: CGFloat) -> CGFloat {
        guard let margin = row.sectionMargins.bottom else { return defaultValue }
        let last = row.position.index + 1 == row.position.count
        let outer = last ? row.outerMargins.bottom : 0
        return margin - outer
    }

    @ViewBuilder private func cell(_ content: Content) -> some View {
        let insets = row.contentInsets
        let height = minimumHeight ?? row.style.minRowHeight
        let link = row.isNavigationLink ? PhoneListLinkMetrics(insets: insets, minimumHeight: height) : nil
        let cell = content
            .environment(\.phoneListLinkMetrics, link)
            .transformEnvironment(\.tint) { if let tint = row.itemTint { $0 = tint } }
            .padding(link == nil ? insets : EdgeInsets())
            .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
            .modifier(_PhoneListButtonRow(editSelection: row.showsSelectionControl ? row.select : nil))
        let separators = _PhoneRowSeparators(row: row, insets: insets, rtl: direction == .rightToLeft, striped: stripes == .enabled)
        if row.plainFormCell {
            cell
                .modifier(_PhoneCellFill(color: card))
                .modifier(separators)
                .clipShape(corners)
        } else {
            cell
                .overlay(alignment: .leading) {
                    if row.showsSelectionControl {
                        _PhoneListSelectionMark(selected: row.isSelected)
                            .padding(.leading, row.style.rowInsets.leading + 1)
                    }
                }
                .overlay(alignment: .trailing) {
                    if let disclosure = row.disclosure {
                        HStack(spacing: 0) {
                            if let badge = row.badge { _ListRowBadge(badge: badge, isSidebar: row.style.isSidebar) }
                            _OutlineDisclosureButton(isExpanded: disclosure, phone: true)
                        }
                        .padding(.trailing, row.style.rowInsets.trailing - 16)
                    } else if let badge = row.badge {
                        _ListRowBadge(badge: badge, isSidebar: row.style.isSidebar).padding(.horizontal, 16)
                    }
                }
                .background {
                    if let background = row.background, !row.isSelected { background } else { card }
                }
                .modifier(separators)
                .modifier(_PhoneListRowTap(select: row.select, selected: row.isSelected, disclosure: row.disclosure))
                .modifier(_ListRowInteractions(swipeActions: row.swipeActions, delete: row.delete,
                                               reorder: row.reorder, target: row.moveTarget, rowDisabled: row.rowDisabled,
                                               corners: corners))
                .modifier(_TypeSelectRow(text: row.typeSelect, tag: row.tag))
        }
    }
}

private struct _PhoneListRowTap: ViewModifier {
    let select: (@MainActor () -> Void)?
    let selected: Bool
    let disclosure: Binding<Bool>?

    func body(content: Content) -> some View {
        if let select {
            content.onTapGesture(perform: select)
                .accessibilityAddTraits(selected ? .isSelected : [])
        } else if let disclosure {
            content.onTapGesture {
                withAnimation(.easeInOut(duration: 0.2)) { disclosure.wrappedValue.toggle() }
            }
        } else {
            content
        }
    }
}

private struct _PhoneListSelectionMark: View {
    let selected: Bool
    @Environment(\.tint) private var tint

    var body: some View {
        Group {
            if selected {
                Circle().fill(tint ?? .accentColor).overlay {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                }
            } else {
                Circle().strokeBorder(Color.secondary.opacity(0.4), lineWidth: 1.5)
            }
        }
        .frame(width: 22, height: 22)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A plain card fills the row exactly. It needs neither a second
/// layout tree nor a size proposal and placement for its background.
private struct _PhoneCellFill: ViewModifier {
    let color: Color
    typealias Body = Never

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
                          body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let environment = inputs.environment
        var fill = inputs.with(path: "Color")
        fill.accessibility = nil
        fill.makeLeafPlatformNode {
            .color(modifier.value.color.resolve(in: environment.value))
        }
        return body(inputs)
    }
}

/// Separators are independent of measurement. Their horizontal position follows
/// the first text in the row, including through buttons and other wrappers.
private struct _PhoneRowSeparators: ViewModifier {
    let row: _ListRowModifier
    let insets: EdgeInsets
    let rtl: Bool
    let striped: Bool
    typealias Body = Never

    private static func separatorLeading(_ layout: LayoutComputer, in size: CGSize) -> CGFloat? {
        // A leading Text reports zero at every size. Only padding shifts
        // that guide. Avoid measuring the trailing controls again at the
        // final row height. A custom alignment guide or a different first
        // child still takes the general path.
        if let frame = layout as? FlexFrameComputer, frame.layout.alignment == .leading {
            var child = frame.child
            var leading: CGFloat = 0
            while let padding = child as? PaddingComputer {
                leading += padding.insets.leading
                child = padding.child
            }
            if child is TextLayoutComputer { return leading }
            if let stack = child as? LayoutEngineComputer<_HStackLayout>,
               stack.children.first is TextLayoutComputer { return leading }
        }
        return layout.explicitAlignment(HorizontalAlignment.listRowSeparatorLeading.key, in: size)
    }

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
                          body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let primary = body(inputs)
        for top in [true, false] {
            let geometry = inputs.makeChildGeometry()
            let line = inputs.child(geometry: geometry)
            line.makeLeafPlatformNode {
                let value = modifier.value
                let isBoundary = top ? value.row.position.previous != .row : value.row.position.next != .row
                let separator = isBoundary ? value.row.sectionSeparator : value.row.separator
                let tint = top ? separator.topTint : separator.bottomTint
                let environment = inputs.environment.value
                let glass = value.row.style.usesPhoneCards && environment.phoneSheetGlass
                let standard = PhoneListColors.separator
                let color = glass ? PhoneListColors.glassSeparator : standard
                return .color((tint ?? color).resolve(in: environment))
            }
            geometry.setRule { [layout = primary.layout] in
                let value = modifier.value
                let displayed = inputs.geometry.value
                let size = displayed.size
                let visibility = top ? value.row.separator.topVisibility : value.row.separator.bottomVisibility
                let isBoundary = top ? value.row.position.previous != .row : value.row.position.next != .row
                let sectionVisibility = top ? value.row.sectionSeparator.topVisibility : value.row.sectionSeparator.bottomVisibility
                let clear = value.row.style.usesPhoneCards && !value.row.isSelected &&
                    (value.row.background?.storage.anyView as? Color) == .clear
                let automatic = isBoundary ? sectionVisibility == .visible :
                    !top && !value.striped && value.row.style.showsSeparators && !clear && !value.row.position.clearBelow
                guard visibility == .visible || (visibility == .automatic && automatic) else { return .zero }
                let trailingInset = value.row.style == .phonePlain ? 0 : value.insets.trailing
                let guide = separatorLeading(layout.value, in: size)
                let leading = guide ?? value.insets.leading
                let left = value.rtl ? trailingInset : leading
                let right = value.rtl ? leading : trailingInset
                let scale = max(1, inputs.environment.value.displayScale)
                let height = PhoneMetrics.separatorHeight
                let edge = top ? displayed.origin.y : displayed.frame.maxY
                let y = (edge * scale).rounded() / scale
                let origin = CGPoint(x: displayed.origin.x + left, y: top ? y : y - height)
                let lineSize = CGSize(width: max(0, size.width - left - right), height: height)
                return ViewGeometry(origin: origin, size: lineSize, proposal: ProposedViewSize(lineSize))
            }
        }
        return primary
    }
}
