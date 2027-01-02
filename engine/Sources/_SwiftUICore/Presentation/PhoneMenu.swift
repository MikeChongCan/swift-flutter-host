import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// Menus, context menus and popovers on a phone. Measured on iOS 27.3 with plain and colored pages,
// light and dark: a card of material over its trigger, symbols before the titles, one inset hairline
// between groups and none between rows, and a round highlight under the finger.

enum PhoneMenuMetrics {
    static let width: CGFloat = 250
    static let cornerRadius: CGFloat = 32
    /// Above the first and below the last row.
    static let verticalInset: CGFloat = 10
    /// 42 on iOS 27.3. Two more points keep the smallest recommended touch target.
    static let rowHeight: CGFloat = 44
    static let rowPadding: CGFloat = 10
    static let highlightInset: CGFloat = 10
    /// A row's leading edge, and where it goes when a row of the menu can have a checkmark.
    static let inset: CGFloat = 28
    static let checkedInset: CGFloat = 43.5
    static let trailingInset: CGFloat = 26
    static let checkmarkInset: CGFloat = 21
    static let checkmarkWidth: CGFloat = 14
    static let symbolWidth: CGFloat = 24
    static let symbolGap: CGFloat = 12
    /// The space a hairline between groups takes, and its distance from the card's sides.
    static let separatorHeight: CGFloat = 21
    static let separatorInset: CGFloat = 24
    static let headerHeight: CGFloat = 28
    /// From the card to the edges of the safe area.
    static let margin: CGFloat = 8
    /// Between a context menu and the view it belongs to.
    static let sourceGap: CGFloat = 8
    static let arrow = CGSize(width: 26, height: 12)

    static let highlight = Color.dynamic(Color.rgb(0, 0, 0, 0.11), Color.rgb(1, 1, 1, 0.2))
    static let border = Color.dynamic(Color.rgb(0, 0, 0, 0.12), Color.rgb(1, 1, 1, 0.14))
    /// The blur of the regular material with more of the page's color. With the light over it, the card covers
    /// 60% of a light page, and is a dark gray on a black one.
    static let material = Material(opacity: 0.5, thickness: Material.regular.thickness)
    static let brightening = Color.dynamic(Color.rgb(1, 1, 1, 0.2), Color.rgb(1, 1, 1, 0.05))
    static let separatorLight = Color.rgb(0, 0, 0, 0.1)
    static let separatorDark = Color.rgb(1, 1, 1, 0.1)
    static let coveredOpacity = 0.5
    static let disabledOpacity = 0.35

    static let animation = Animation.spring(response: 0.3, dampingFraction: 0.82)

    /// Larger text needs a wider card. The screen limits it.
    static func width(for size: DynamicTypeSize) -> CGFloat { width * min(max(1, size._scale), 1.5) }
}

/// Where a card opens relative to its presenter.
enum PhoneMenuPlacement: Equatable {
    /// Over the trigger, from its top edge down or from its bottom edge up.
    case overTrigger
    /// Over the row of the parent menu, with the submenu's title where the row was.
    case overRow
    /// Above or below the view, which stays visible.
    case beside
}

enum PhoneMenuPlacementKey: PreferenceKey {
    static let defaultValue = PhoneMenuPlacement.overTrigger
    static func reduce(value: inout PhoneMenuPlacement, nextValue: () -> PhoneMenuPlacement) {
        let next = nextValue()
        if next != defaultValue { value = next }
    }
}

/// Whether a row of the menu can have a checkmark. Then all rows leave room for it.
private enum PhoneMenuCheckmarksKey: PreferenceKey, EnvironmentKey {
    static let defaultValue = false
    static func reduce(value: inout Bool, nextValue: () -> Bool) { value = value || nextValue() }
}

extension EnvironmentValues {
    var phoneMenuHasCheckmarks: Bool {
        get { self[PhoneMenuCheckmarksKey.self] }
        set { self[PhoneMenuCheckmarksKey.self] = newValue }
    }
}

// MARK: - Presentation

/// The dismissal area and the card of a menu or popover, which grows out of its presenter.
struct PhoneAnchoredPresentation: View {
    let entry: PresentationEntry
    let isMenu: Bool
    let anchor: CGRect?
    let insets: EdgeInsets
    /// A submenu is open over this menu.
    let isCovered: Bool
    @State private var placement = PhoneMenuPlacement.overTrigger
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // A deferred anchor not measured yet: shown once it is (the next update), not at the corner.
        let measuring = anchor == nil && entry.deferredAnchor != nil
        let source = anchor ?? .zero
        let appearance = entry.appearance
        // Content with a background of its own (`presentationBackground(.clear)`) draws the whole card.
        let isCard = appearance.background == nil
        GeometryReader { window in
            let kind = isMenu ? PhoneAnchoredLayout.Kind.menu(placement)
                : .popover(hasArrow: isCard, arrowEdge: entry.arrowEdge?.value ?? .bottom)
            PhoneAnchoredLayout(anchor: source, kind: kind, insets: insets) {
                Color.clear.contentShape(Rectangle()).onTapGesture { entry.interactiveDismiss() }
                    // The way out for who does not see that there is an outside. After the content.
                    .accessibilityLabel("Dismiss").accessibilityAddTraits(.isButton).accessibilitySortPriority(-1)
                if isMenu {
                    PhoneMenuCard(isCard: isCard, background: appearance.background) {
                        _PresentationContent(entry: entry).opacity(isCovered ? PhoneMenuMetrics.coveredOpacity : 1)
                    }
                    .onPreferenceChange(PhoneMenuPlacementKey.self) { placement = $0 }
                } else {
                    PresentationSizingLayout(sizing: appearance.requestedSizing, automatic: .unspecified, history: entry.sizingHistory) {
                        _PresentationContent(entry: entry)
                    }
                    .background {
                        GeometryReader { card in
                            PhoneCardBackground(shape: PhonePopoverShape(anchor: source, card: card.frame(in: .global),
                                                                         radius: appearance.cornerRadius ?? PhoneMenuMetrics.cornerRadius),
                                                isCard: isCard, style: appearance.background)
                        }
                    }
                }
            }
            // One layer for the whole window, so that all of the card grows from the same point.
            .opacity(measuring ? 0 : 1)
            // The window's size comes after the first build, and a transition is otherwise read only then.
            .modifier(_TransitionModifier(transition: transition(from: source, in: window.size), followsTransitionUpdates: true))
        }
    }

    private func transition(from source: CGRect, in window: CGSize) -> AnyTransition {
        var transition = AnyTransition.opacity
        if !reduceMotion, window.width > 0, window.height > 0 {
            let origin = UnitPoint(x: source.midX / window.width, y: source.midY / window.height)
            transition = .scale(scale: 0.2, anchor: origin).combined(with: .opacity)
        }
        return transition.animation(PhoneMenuMetrics.animation)
    }
}

/// Places the card of a phone menu or popover within the safe area.
struct PhoneAnchoredLayout: Layout, Equatable {
    enum Kind: Equatable {
        case menu(PhoneMenuPlacement)
        case popover(hasArrow: Bool, arrowEdge: Edge)
    }

    let anchor: CGRect
    let kind: Kind
    let insets: EdgeInsets

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        proposal.replacingUnspecifiedDimensions(by: CGSize(width: 400, height: 400))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        guard subviews.count == 2 else { return }
        subviews[0].place(at: bounds.origin, proposal: ProposedViewSize(bounds.size))
        // Keep the dismissal target full-size. Only the card needs a safe rectangle.
        let margin = PhoneMenuMetrics.margin
        let safe = CGRect(x: bounds.minX + insets.leading + margin, y: bounds.minY + insets.top + margin,
                          width: max(0, bounds.width - insets.horizontal - 2 * margin),
                          height: max(0, bounds.height - insets.vertical - 2 * margin))
        let width = min(safe.width, 420)
        var size = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: nil))
        if size.height > safe.height { size = subviews[1].sizeThatFits(ProposedViewSize(width: width, height: safe.height)) }
        let origin = origin(of: size, in: safe)
        // The engine mirrors a layout from right to left. The anchor is already where it is on screen.
        let x = subviews.layoutDirection == .rightToLeft ? bounds.minX + bounds.maxX - origin.x - size.width : origin.x
        subviews[1].place(at: CGPoint(x: x, y: origin.y), proposal: ProposedViewSize(size))
    }

    func origin(of size: CGSize, in safe: CGRect) -> CGPoint {
        // Upper edge of a card that opens down, lower edge of one that opens up.
        let down: CGFloat, up: CGFloat, prefersUp: Bool
        switch kind {
        case .menu(.overTrigger): (down, up, prefersUp) = (anchor.minY, anchor.maxY, false)
        case .menu(.overRow):
            (down, up, prefersUp) = (anchor.minY - PhoneMenuMetrics.verticalInset, anchor.maxY + PhoneMenuMetrics.verticalInset, false)
        case .menu(.beside):
            (down, up, prefersUp) = (anchor.maxY + PhoneMenuMetrics.sourceGap, anchor.minY - PhoneMenuMetrics.sourceGap, false)
        case .popover(let hasArrow, let arrowEdge):
            let gap = hasArrow ? PhoneMenuMetrics.arrow.height : PhoneMenuMetrics.sourceGap
            (down, up, prefersUp) = (anchor.maxY + gap, anchor.minY - gap, arrowEdge != .top)
        }
        let fitsDown = down >= safe.minY && down + size.height <= safe.maxY
        let fitsUp = up <= safe.maxY && up - size.height >= safe.minY
        let opensUp = fitsUp && (prefersUp || !fitsDown)
        let y = opensUp ? up - size.height : down
        return CGPoint(x: max(safe.minX, min(anchor.midX - size.width / 2, safe.maxX - size.width)),
                       y: max(safe.minY, min(y, safe.maxY - size.height)))
    }
}

// MARK: - Card

/// A menu's rows on their card. More rows than fit scroll.
struct PhoneMenuCard<Content: View>: View {
    var isCard = true
    var background: AnyShapeStyle?
    @ViewBuilder let content: Content
    @Environment(\.dynamicTypeSize) private var textSize

    var body: some View {
        ScrollView {
            content.padding(.vertical, isCard ? PhoneMenuMetrics.verticalInset : 0)
                .frame(maxWidth: isCard ? PhoneMenuMetrics.width(for: textSize) : nil)
        }
        .scrollBounceBehavior(.basedOnSize)
        .scrollClipDisabled(!isCard)
        .clipShape(PhoneMenuClip(radius: isCard ? PhoneMenuMetrics.cornerRadius : nil))
        .background {
            PhoneCardBackground(shape: RoundedRectangle(cornerRadius: PhoneMenuMetrics.cornerRadius), isCard: isCard, style: background)
        }
    }
}

/// The card's outline. Without a card nothing is cut off, including the shadows of the content.
private struct PhoneMenuClip: Shape {
    let radius: CGFloat?

    func path(in rect: CGRect) -> Path {
        guard let radius else { return Path(rect.insetBy(dx: -100, dy: -100)) }
        return RoundedRectangle(cornerRadius: radius).path(in: rect)
    }
}

/// Material with a hairline and two shadows around it. The material is opaque when the user reduces transparency.
private struct PhoneCardBackground<S: Shape>: View {
    let shape: S
    let isCard: Bool
    let style: AnyShapeStyle?

    var body: some View {
        if isCard {
            ZStack {
                shape.fill(Color.black).shadow(color: .black.opacity(0.14), radius: 20, y: 8).clipShape(outside, style: FillStyle(eoFill: true))
                shape.fill(Color.black).shadow(color: .black.opacity(0.08), radius: 2, y: 1).clipShape(outside, style: FillStyle(eoFill: true))
                shape.fill(PhoneMenuMetrics.material)
                shape.fill(PhoneMenuMetrics.brightening)
                shape.stroke(PhoneMenuMetrics.border, lineWidth: 0.5)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        } else if let style {
            shape.fill(style)
        }
    }

    /// A shadow under a translucent card would make it darker.
    private var outside: PhoneCardExterior<S> { PhoneCardExterior(shape: shape) }
}

private struct PhoneCardExterior<S: Shape>: Shape {
    let shape: S

    func path(in rect: CGRect) -> Path {
        var path = Path(rect.insetBy(dx: -100, dy: -100))
        path.addPath(shape.path(in: rect))
        return path
    }
}

/// A rounded card with an arrow to the middle of its presenter.
struct PhonePopoverShape: Shape {
    let anchor: CGRect
    /// The card's place in the window, like the anchor.
    let card: CGRect
    let radius: CGFloat

    /// The card and the anchor are where they are on screen.
    var layoutDirectionBehavior: LayoutDirectionBehavior { .fixed }

    func path(in rect: CGRect) -> Path {
        let arrow = PhoneMenuMetrics.arrow
        let corner = min(radius, rect.width / 2, rect.height / 2)
        var path = RoundedRectangle(cornerRadius: corner).path(in: rect)
        let below = card.minY >= anchor.maxY, above = card.maxY <= anchor.minY
        // No arrow on a card over its presenter, or where only the round corner could carry it.
        guard below || above, rect.width >= 2 * corner + arrow.width else { return path }
        let half = arrow.width / 2
        let x = max(rect.minX + corner + half, min(anchor.midX - card.minX + rect.minX, rect.maxX - corner - half))
        let base = below ? rect.minY : rect.maxY, tip = below ? base - arrow.height : base + arrow.height
        // Overlap the card, so that no seam shows between them.
        let root = below ? base + 1 : base - 1
        var point = Path()
        point.move(to: CGPoint(x: x - half, y: root))
        point.addLine(to: CGPoint(x: x - half, y: base))
        point.addQuadCurve(to: CGPoint(x: x - 2, y: tip + (below ? 2 : -2)), control: CGPoint(x: x - half / 2, y: base))
        point.addQuadCurve(to: CGPoint(x: x + 2, y: tip + (below ? 2 : -2)), control: CGPoint(x: x, y: tip))
        point.addQuadCurve(to: CGPoint(x: x + half, y: base), control: CGPoint(x: x + half / 2, y: base))
        point.addLine(to: CGPoint(x: x + half, y: root))
        point.closeSubpath()
        path = path.union(point)
        return path
    }
}

// MARK: - Rows

/// The items of a phone menu, with a hairline between its sections.
struct PhoneMenuItems<Content: View>: View {
    let content: Content
    let anchor: CGRect?
    @Environment(\.menuOrder) private var order
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var opensUp = false
    @State private var hasCheckmarks = false

    var body: some View {
        // Use the placed card, including safe-area clamping and deferred sheet anchors.
        PhoneMenuColumn(reverse: opensUp && order != .fixed, width: PhoneMenuMetrics.width(for: textSize)) {
            Group(sections: content) { sections in
                // A subview keeps the environment of its list. Headers come from a list with their style.
                Group(sections: content.font(.footnote.weight(.medium)).foregroundStyle(Color.secondary)) { styled in
                    ForEach(sections) { section in
                        let titles = styled.first { $0.id == section.id }
                        if section.id != sections.first?.id { Divider() }
                        if let titles { ForEach(titles.header) { PhoneMenuHeader(content: $0) } }
                        let (own, loose) = section.ownAndLooseRows
                        ForEach(own) { $0 }
                        // Rows after a section without a footer are not part of it.
                        if !loose.isEmpty { Divider() }
                        ForEach(loose) { $0 }
                        if let titles { ForEach(titles.footer) { PhoneMenuHeader(content: $0, role: .footer) } }
                    }
                }
            }
        }
        .onGeometryChange(for: Bool.self) { proxy in
            guard let anchor else { return false }
            // A menu that scrolls keeps its order, so that its first rows show first.
            if let visible = proxy.bounds(of: .scrollView), visible.height + 1 < proxy.size.height { return false }
            let frame = proxy.frame(in: .global)
            return frame.maxY <= anchor.maxY + 1 && frame.minY < anchor.minY - 1
        } action: { opensUp = $0 }
        .onPreferenceChange(PhoneMenuCheckmarksKey.self) { hasCheckmarks = $0 }
        .environment(\.phoneMenuHasCheckmarks, hasCheckmarks)
        .buttonStyle(PhoneMenuButtonStyle())
        .toggleStyle(PhoneMenuToggleStyle())
        .menuStyle(PhoneSubmenuStyle())
        .transformEnvironment(\.labelColors) {
            $0.separatorLight = PhoneMenuMetrics.separatorLight
            $0.separatorDark = PhoneMenuMetrics.separatorDark
        }
    }
}

private extension SectionConfiguration {
    /// A section's rows have its identity as the start of theirs.
    var ownAndLooseRows: ([Subview], [Subview]) {
        let rows = Array(content)
        guard !header.isEmpty || id.value != rows.first?.id.value else { return (rows, []) }
        let path = id.value.components.dropLast()
        let end = rows.firstIndex { !$0.id.value.components.starts(with: path) } ?? rows.endIndex
        return (Array(rows[..<end]), Array(rows[end...]))
    }
}

/// Set by a menu's own rows, which reach from side to side. Other content is inset by the column.
struct PhoneMenuRowEdge: AlignmentID {
    static func defaultValue(in context: ViewDimensions) -> CGFloat { 0 }
    static let guide = HorizontalAlignment(PhoneMenuRowEdge.self)
}

private struct PhoneMenuTitleKey: LayoutValueKey {
    enum Role { case none, header, footer, submenu }
    static let defaultValue = Role.none
}

/// Rows from top to bottom, or from the trigger up. A group's header stays above its rows.
struct PhoneMenuColumn: Layout, Equatable {
    let reverse: Bool
    let width: CGFloat

    private struct Slot {
        let index: Int
        let size: CGSize
        let height: CGFloat
        let x: CGFloat
    }

    private func slots(width: CGFloat, _ subviews: Subviews) -> [Slot] {
        let isDivider = subviews.map { subview in _onMainActor { subview.computer is DividerComputer } }
        // A divider at an end or next to another one separates nothing.
        var groups: [[Int]] = [[]]
        var dividers: [Int] = []
        for index in subviews.indices {
            if !isDivider[index] {
                groups[groups.count - 1].append(index)
            } else if groups.last?.isEmpty == false {
                dividers.append(index)
                groups.append([])
            }
        }
        if groups.last?.isEmpty == true {
            groups.removeLast()
            if !groups.isEmpty { dividers.removeLast() }
        }
        if reverse {
            let title = groups.first?.first.map { subviews[$0][PhoneMenuTitleKey.self] == .submenu } == true ? groups.removeFirst() : nil
            groups = groups.reversed().map { group in
                let headers = group.prefix { subviews[$0][PhoneMenuTitleKey.self] == .header }
                let footers = group.reversed().prefix { subviews[$0][PhoneMenuTitleKey.self] == .footer }
                let rows = group.dropFirst(headers.count).dropLast(footers.count)
                return Array(headers) + rows.reversed() + footers.reversed()
            }
            if let title { groups.insert(title, at: 0) }
        }
        var result: [Slot] = []
        for (position, group) in groups.enumerated() {
            if position > 0 {
                let inset = PhoneMenuMetrics.separatorInset
                let size = subviews[dividers[position - 1]].sizeThatFits(ProposedViewSize(width: max(0, width - 2 * inset), height: nil))
                result.append(Slot(index: dividers[position - 1], size: size, height: PhoneMenuMetrics.separatorHeight, x: inset))
            }
            for index in group {
                let full = subviews[index].dimensions(in: ProposedViewSize(width: width, height: nil))
                if full[explicit: PhoneMenuRowEdge.guide] != nil {
                    result.append(Slot(index: index, size: CGSize(width: full.width, height: full.height), height: full.height, x: 0))
                } else {
                    let inset = PhoneMenuMetrics.inset
                    let size = subviews[index].sizeThatFits(ProposedViewSize(width: max(0, width - 2 * inset), height: nil))
                    result.append(Slot(index: index, size: size, height: size.height > 0 ? max(PhoneMenuMetrics.rowHeight, size.height) : 0, x: inset))
                }
            }
        }
        return result
    }

    private func resolvedWidth(_ proposal: CGFloat?) -> CGFloat { min(proposal ?? width, width) }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let width = resolvedWidth(proposal.width)
        return CGSize(width: width, height: slots(width: width, subviews).reduce(0) { $0 + $1.height })
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        var y = bounds.minY
        var placed = Set<Int>()
        for slot in slots(width: bounds.width, subviews) {
            subviews[slot.index].place(at: CGPoint(x: bounds.minX + slot.x, y: y + (slot.height - slot.size.height) / 2),
                                       proposal: ProposedViewSize(width: slot.size.width, height: slot.size.height))
            placed.insert(slot.index)
            y += slot.height
        }
        for index in subviews.indices where !placed.contains(index) { _onMainActor { subviews[index].hide() } }
    }
}

/// A section's title, or its footer.
private struct PhoneMenuHeader<Content: View>: View {
    let content: Content
    var role: PhoneMenuTitleKey.Role = .header
    @Environment(\.phoneMenuHasCheckmarks) private var hasCheckmarks

    var body: some View {
        content
            .font(.footnote.weight(.medium))
            .foregroundStyle(Color.secondary)
            .padding(.leading, hasCheckmarks ? PhoneMenuMetrics.checkedInset : PhoneMenuMetrics.inset)
            .padding(.trailing, PhoneMenuMetrics.trailingInset)
            .frame(maxWidth: .infinity, minHeight: PhoneMenuMetrics.headerHeight, alignment: .topLeading)
            .alignmentGuide(PhoneMenuRowEdge.guide) { _ in 0 }
            .layoutValue(key: PhoneMenuTitleKey.self, value: role)
    }
}

/// One item: a checkmark if it has a state, a symbol, a title and a subtitle.
struct PhoneMenuRow: View {
    let configuration: ButtonStyleConfiguration
    /// Nil: the item has no state.
    var isOn: Bool?
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.phoneMenuHasCheckmarks) private var hasCheckmarks

    var body: some View {
        HStack(spacing: 0) {
            if let isOn {
                Image(systemName: "checkmark").font(.system(size: 14, weight: .semibold))
                    .frame(width: PhoneMenuMetrics.checkmarkWidth)
                    .opacity(isOn ? 1 : 0)
                    .accessibilityHidden(true)
                    .padding(.trailing, PhoneMenuMetrics.checkedInset - PhoneMenuMetrics.checkmarkInset - PhoneMenuMetrics.checkmarkWidth)
            }
            VStack(alignment: .leading, spacing: 2) {
                Group(subviews: configuration.label) { $0.first }
                Group(subviews: configuration.label.font(.footnote).foregroundStyle(.secondary)) { ForEach($0.dropFirst()) { $0 } }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .font(.body)
        .foregroundStyle(configuration.role == .destructive ? Color.red : Color.primary)
        .opacity(isEnabled ? 1 : PhoneMenuMetrics.disabledOpacity)
        .padding(.leading, isOn != nil ? PhoneMenuMetrics.checkmarkInset : hasCheckmarks ? PhoneMenuMetrics.checkedInset : PhoneMenuMetrics.inset)
        .padding(.trailing, PhoneMenuMetrics.trailingInset)
        .padding(.vertical, PhoneMenuMetrics.rowPadding)
        .frame(maxWidth: .infinity, minHeight: PhoneMenuMetrics.rowHeight, alignment: .leading)
        .background {
            RoundedRectangle(cornerRadius: PhoneMenuMetrics.rowHeight / 2)
                .fill(configuration.isPressed ? PhoneMenuMetrics.highlight : Color.clear)
                .padding(.horizontal, PhoneMenuMetrics.highlightInset)
        }
        .contentShape(Rectangle())
        .alignmentGuide(PhoneMenuRowEdge.guide) { _ in 0 }
        .preference(key: PhoneMenuCheckmarksKey.self, value: isOn != nil)
        // Set here, so that items with a captured environment (a toolbar's title menu) get it too.
        .transformEnvironment(\.labelStyleBox) { style in
            if style == nil || style?.identity == ObjectIdentifier(DefaultLabelStyle.self) {
                let menu = PhoneMenuLabelStyle()
                style = AnyLabelStyleBox(make: { AnyView(menu.makeBody(configuration: $0)) },
                                         identity: ObjectIdentifier(PhoneMenuLabelStyle.self), style: menu)
            }
        }
    }
}

/// The title starts at the same place whatever the width of its symbol.
private struct PhoneMenuLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: PhoneMenuMetrics.symbolGap) {
            // The title says it already.
            configuration.icon.frame(width: PhoneMenuMetrics.symbolWidth).accessibilityHidden(true)
            configuration.title
        }
    }
}

struct PhoneMenuButtonStyle: ButtonStyle {
    var isOn: Bool?
    func makeBody(configuration: Configuration) -> some View { PhoneMenuRow(configuration: configuration, isOn: isOn) }
}

/// A toggle in a menu is an item with a checkmark. In a palette it keeps its own look.
private struct PhoneMenuToggleStyle: ToggleStyle {
    func makeBody(configuration: Configuration) -> some View { PhoneMenuToggle(configuration: configuration) }
}

private struct PhoneMenuToggle: View {
    let configuration: ToggleStyleConfiguration
    @Environment(\.isInPaletteGroup) private var isInPalette

    var body: some View {
        if isInPalette {
            Toggle(configuration)
        } else {
            Button { configuration.isOn.toggle() } label: { configuration.label }
                .buttonStyle(PhoneMenuButtonStyle(isOn: configuration.isOn))
                ._accessibility { [isOn = configuration.isOn] properties in
                    properties.addedTraits.insert(.isToggle)
                    properties.isOn = isOn
                }
        }
    }
}

/// A menu in a menu: a row with a chevron. It opens over its row, and its title closes it again.
/// Its primary action never runs, as on iOS: the row only opens the submenu.
private struct PhoneSubmenuStyle: MenuStyle {
    func makeBody(configuration: Configuration) -> some View {
        var menu = Menu {
            PhoneSubmenuTitle(label: configuration.label)
            Divider()
            configuration.content
        } label: {
            PhoneSubmenuLabel(label: configuration.label, symbol: "chevron.forward")
        }
        menu.fromConfiguration = true
        return menu
    }
}

private struct PhoneSubmenuLabel: View {
    let label: MenuStyleConfiguration.Label
    let symbol: String

    var body: some View {
        HStack(spacing: 8) {
            label
            Spacer(minLength: 0)
            Image(systemName: symbol).font(.system(size: 15, weight: .semibold)).accessibilityHidden(true)
        }
    }
}

private struct PhoneSubmenuTitle: View {
    let label: MenuStyleConfiguration.Label
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        // Close this level only. Selecting an item closes all of them.
        Button { dismiss() } label: {
            PhoneSubmenuLabel(label: label, symbol: "chevron.down").fontWeight(.semibold)
        }
        .menuActionDismissBehavior(.disabled)
        .layoutValue(key: PhoneMenuTitleKey.self, value: .submenu)
        .preference(key: PhoneMenuPlacementKey.self, value: .overRow)
    }
}
