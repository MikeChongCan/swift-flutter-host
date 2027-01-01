import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

private enum PhoneSheetKey: EnvironmentKey {
    static let defaultValue = false
}

private enum CustomSheetBackgroundKey: EnvironmentKey {
    static let defaultValue = false
}

private enum PhoneCoverKey: EnvironmentKey {
    static let defaultValue = false
}

enum PhoneTitleOffset: EnvironmentKey {
    static var defaultValue: Attribute<CGFloat>? { nil }
}

enum PhoneBarMode {
    case absent, inline, large
}

enum PhoneBarModeKey: EnvironmentKey {
    static var defaultValue: Attribute<PhoneBarMode>? { nil }
}

private enum BarModePreference: PreferenceKey {
    static var defaultValue: PhoneBarMode { .absent }
    static func reduce(value: inout PhoneBarMode, nextValue: () -> PhoneBarMode) { value = nextValue() }
}

private enum TitleOffsetKey: PreferenceKey {
    static var defaultValue: CGFloat { 0 }
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = nextValue() }
}

enum PhoneScrollBackgroundKey: PreferenceKey {
    static let defaultValue: CGRect? = nil
    static func reduce(value: inout CGRect?, nextValue: () -> CGRect?) {
        if value == nil { value = nextValue() }
    }
}

extension EnvironmentValues {
    var phoneBarMode: Attribute<PhoneBarMode>? { self[PhoneBarModeKey.self] }

    var isPhoneCover: Bool {
        get { self[PhoneCoverKey.self] }
        set { self[PhoneCoverKey.self] = newValue }
    }

    var isPhoneSheet: Bool {
        get { self[PhoneSheetKey.self] }
        set { self[PhoneSheetKey.self] = newValue }
    }

    var hasCustomSheetBackground: Bool {
        get { self[CustomSheetBackgroundKey.self] }
        set { self[CustomSheetBackgroundKey.self] = newValue }
    }
}

private struct PhoneBarOptions {
    var mode: NavigationBarItem.TitleDisplayMode = .automatic
    var hidesBackButton = false
    var visibility: Visibility = .automatic
}

struct _NavigationBarOptions: ViewModifier {
    var mode: NavigationBarItem.TitleDisplayMode = .automatic
    var hidden = false
    let api: String
    @Environment(\.interfaceFamily) private var family
    @Environment(\.navigationContext) private var context
    @Environment(\.phoneBarMode) private var barMode
    @Environment(\.isPhoneSheet) private var isSheet

    @Environment(\.isPhoneCover) private var isCover

    @ViewBuilder func body(content: Content) -> some View {
        // A split column supplies a bar even when it has no stack of its own.
        if family == .phone && (barMode != nil || context != nil || isSheet || isCover) {
            content.transformPreference(NavigationBarOptionsKey.self) { options in
                if mode != .automatic { options.mode = mode }
                if hidden { options.hidesBackButton = true }
            }
        } else {
            content._unsupported(mode != .automatic || hidden, api)
        }
    }
}

private struct NavigationBarOptionsKey: PreferenceKey {
    static var defaultValue: PhoneBarOptions { PhoneBarOptions() }

    static func reduce(value: inout PhoneBarOptions, nextValue: () -> PhoneBarOptions) {
        let next = nextValue()
        if next.mode != .automatic { value.mode = next.mode }
        if next.hidesBackButton { value.hidesBackButton = true }
        if next.visibility != .automatic { value.visibility = next.visibility }
    }
}

extension View {
    func _toolbarVisibility(_ visibility: Visibility, bars: [ToolbarPlacement]) -> some View {
        let automatic = bars.isEmpty || bars.contains(.automatic)
        let window = automatic || bars.contains(.windowToolbar)
        let navigation = automatic || bars.contains(.navigationBar)
        return _windowConfiguration {
            if window && visibility != .automatic { $0.isToolbarHidden = visibility == .hidden }
        }
        .transformPreference(NavigationBarOptionsKey.self) { options in
            // Each level consumes its own preference. A more specific choice inside wins.
            if navigation && options.visibility == .automatic { options.visibility = visibility }
        }
    }
}

/// Only the numeric reservation flows back from the bars to the level.
/// The preference attributes can depend on the content's placed geometry.
private struct PhoneBarInputs {
    let landscapeMargin: Attribute<CGFloat>
    let grouped: Attribute<Bool>?
    let scrollBackgroundCoversPage: Attribute<Bool>?
    let title: Attribute<Text?>?
    let items: Attribute<[ToolbarEntry]>?
    let options: Attribute<PhoneBarOptions>?
    let toolbarConfiguration: Attribute<PhoneToolbarConfiguration>?
    let searchPresentation: Attribute<PhoneSearchPresentation?>?
    let largeTitle: Attribute<LargeTitlePosition>
    let sheetTint: Attribute<Double>
    let minimized: Attribute<Bool>
    let dimmed: Attribute<Bool>
}

/// The scroller keeps moving after the inline title has replaced the large one.
/// Preserve negative offsets here. The scroll view supplies them during refresh.
private struct LargeTitlePosition: Equatable {
    let height: CGFloat
    let offset: CGFloat
    let collapsed: Bool

    init(y: CGFloat, size: DynamicTypeSize) {
        height = PhoneMetrics.Bar.largeTitleHeight(size)
        let travel = height - PhoneMetrics.inlineBarGap
        offset = min(y, travel)
        collapsed = y >= travel
    }
}

private struct BarScrollSample: Equatable {
    let direction: ScrollMinimizationDirection
    let restoreAtEdge: Bool
    let offset: CGFloat?
}

struct _PhoneNavigationLevel: View {
    let content: AnyView
    let pop: (@MainActor () -> Void)?
    let inlineByDefault: Bool

    static let systemBackground = Color.dynamic(Color.rgb(1, 1, 1), Color.rgb(0, 0, 0))
    private static let groupedBackground = Color.dynamic(Color.rgb(242 / 255, 242 / 255, 247 / 255), Color.rgb(0, 0, 0))
    static let sheetBackground = Color.dynamic(Color.rgb(242 / 255, 242 / 255, 247 / 255), Color.rgb(28 / 255, 28 / 255, 30 / 255))

    static func pageBackground(grouped: Bool, sheet: Bool, custom: Bool, glass: Bool = false) -> Color {
        if custom || glass { return .clear }
        if sheet { return sheetBackground }
        return grouped ? groupedBackground : systemBackground
    }

    var body: Never { primitiveBody(Self.self) }

    static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let graph = inputs.subgraph
        let host = inputs.host
        // A pushed page normally starts with one row for Back.
        let pushed = AnyAttribute.withoutDependencies { view.value.pop != nil }
        let initial: CGFloat = pushed ? PhoneMetrics.Bar.buttonHeight + PhoneMetrics.inlineBarGap : 0
        let editMode = pushed ? _defaultEditModeBinding() : nil
        let barMode = Attribute<PhoneBarMode>(graph, value: .absent, isEqual: { $0 == $1 })
        let titleOffset = Attribute<CGFloat>(graph, value: 0, isEqual: { $0 == $1 })
        let reserved = Attribute<EdgeInsets>(graph, value: EdgeInsets(top: initial), isEqual: { $0 == $1 })
        let geometry = inputs.makeChildGeometry()
        var child = inputs.child(geometry: geometry).requesting(NavigationTitleKey.self)
            .requesting(PhoneScrollBackgroundKey.self)
            .requesting(PhoneGroupedListKey.self).requesting(ToolbarItemsKey.self).requesting(NavigationBarOptionsKey.self).requesting(ScrollOffsetKey.self)
            .requesting(PhoneToolbarConfigurationKey.self).requesting(PhoneSearchPresentationKey.self)
        child.environment = inputs.environment.map(graph) { environment in
            var page = environment
            if let editMode { page.editMode = editMode }
            page[PhoneBarModeKey.self] = barMode
            page[PhoneTitleOffset.self] = titleOffset
            return page
        }
        child.safeAreas = Attribute(graph, isEqual: { $0 == $1 }) { inputs.reserving(reserved.value) }
        let content = AnyView._makeView(view: view.project(inputs) { $0.content }, inputs: child)
        let layout = inputs.makeLayoutAttribute {
            PhoneLevelComputer(child: content.layout.value, reserved: reserved.value, path: inputs.path, tracer: inputs.tracer)
        }
        geometry.setRule {
            let computer = layout.value as! PhoneLevelComputer
            return computer.placeChild(in: inputs.geometry.value, child: computer.child)
        }

        let dimmed = Attribute<Bool>(graph, isEqual: { $0 == $1 }) { [unowned host] in
            host.presentations?.isDimmedByPhoneSheet(above: inputs.environment.value.phonePresentationID) == true
        }
        // Use the window proposal so a keyboard cannot turn a portrait
        // navigation level into a landscape one.
        let landscapeMargin = Attribute<CGFloat>(graph, isEqual: { $0 == $1 }) { [unowned host] in
            let size = host.hostProposal
            guard let width = size.width, let height = size.height, width > height else { return 0 }
            return max(0, 24 - host.safeAreas.value.container.top)
        }
        let scrollBackground = content.preferences.attribute(for: PhoneScrollBackgroundKey.self, in: graph)
        let offset = content.preferences.attribute(for: ScrollOffsetKey.self, in: graph)
        let configuration = content.preferences.attribute(for: PhoneToolbarConfigurationKey.self, in: graph)
        let search = content.preferences.attribute(for: PhoneSearchPresentationKey.self, in: graph)
        let environment = inputs.environment
        // Track full offsets after each update settles. Only a change in the
        // minimized flag needs to reach the bar as the gesture advances.
        let minimized = Attribute(graph, equatable: false)
        if let offset {
            let sample = Attribute<BarScrollSample?>(graph, isEqual: { $0 == $1 }) {
                var settings = configuration?.value ?? PhoneToolbarConfiguration()
                settings.takeDefaults(from: environment.value.phoneToolbarConfiguration)
                let behavior = settings.minimizing ?? .automatic
                let direction = behavior == .automatic && search?.value?.minimizesNavigationBar == true
                    ? ScrollMinimizationDirection.down : behavior.direction
                guard let direction else { return nil }
                return BarScrollSample(direction: direction, restoreAtEdge: settings.restoring == .atScrollEdge,
                                       offset: offset.value?.y)
            }
            var tracking = BarScrollMinimization()
            sample.observeSettled(in: host) { _, sample in
                tracking.update(offset: sample?.offset, direction: sample?.direction, restoreAtEdge: sample?.restoreAtEdge == true)
                minimized.setValue(tracking.minimized)
            }
        }
        let source = PhoneBarInputs(
            landscapeMargin: landscapeMargin,
            grouped: content.preferences.attribute(for: PhoneGroupedListKey.self, in: graph),
            scrollBackgroundCoversPage: scrollBackground?.map(graph, isEqual: { $0 == $1 }) { frame in
                frame?.contains(globalLayoutFrame(inputs.geometry.value, spaces: inputs.coordinateSpaces)) == true
            },
            title: content.preferences.attribute(for: NavigationTitleKey.self, in: graph),
            items: content.preferences.attribute(for: ToolbarItemsKey.self, in: graph),
            options: content.preferences.attribute(for: NavigationBarOptionsKey.self, in: graph),
            toolbarConfiguration: configuration,
            searchPresentation: search,
            largeTitle: Attribute(graph, isEqual: { $0 == $1 }) {
                LargeTitlePosition(y: offset?.value?.y ?? 0, size: environment.value.dynamicTypeSize)
            },
            sheetTint: Attribute(graph, isEqual: { $0 == $1 }) {
                Double(min(1, max(0, (offset?.value?.y ?? 0) / PhoneMetrics.inlineBarGap)))
            },
            minimized: minimized,
            dimmed: dimmed
        )
        let topGeometry = inputs.makeChildGeometry()
        let bottomGeometry = inputs.makeChildGeometry()
        let top = _PhoneNavigationBar._makeView(view: view.project(inputs) {
            _PhoneNavigationBar(source: source, pop: $0.pop, inlineByDefault: $0.inlineByDefault)
        }, inputs: inputs.child(geometry: topGeometry).requesting(TitleOffsetKey.self).requesting(BarModePreference.self))
        // The drawer follows the title without changing the scroll viewport.
        // Keep the reverse edge out of the content's preference dependencies.
        if let mode = top.preferences.attribute(for: BarModePreference.self, in: graph) {
            mode.onChange = { [unowned host] value in
                guard value != barMode.peekValue else { return }
                host.enqueueBeforeCommit { _ in barMode.setSourceValueDuringUpdate(value) }
            }
            mode.isEager = true
        }
        if let offset = top.preferences.attribute(for: TitleOffsetKey.self, in: graph) {
            offset.onChange = { [unowned host] value in
                guard value != titleOffset.peekValue else { return }
                host.enqueueBeforeCommit { _ in titleOffset.setSourceValueDuringUpdate(value) }
            }
            offset.isEager = true
        }
        let backdrop = host.renderer.backend.supportsCompositing ? AnyShapeStyle(Material.bar) : AnyShapeStyle(systemBackground)
        let bottomBar = _PhoneBottomBar(source: source, backdrop: backdrop)
        let bottom = _PhoneBottomBar._makeView(view: _GraphValue(inputs.constant(bottomBar)),
                                              inputs: inputs.child(geometry: bottomGeometry))
        func place(_ bar: Attribute<LayoutComputer>, alignment: Alignment) -> ViewGeometry {
            let bounds = inputs.geometry.value
            let proposal = ProposedViewSize(bounds.size)
            let computer = bar.value
            return bounds.aligning(childSize: computer.sizeThatFits(proposal), child: computer,
                                   container: ViewDimensions(size: bounds.size), alignment: alignment, proposal: proposal)
        }
        topGeometry.setRule { place(top.layout, alignment: .top) }
        bottomGeometry.setRule { place(bottom.layout, alignment: .bottom) }
        let measurement = Attribute<EdgeInsets>(graph, isEqual: { $0 == $1 }) {
            EdgeInsets(top: topGeometry.value.size.height, bottom: bottomGeometry.value.size.height)
        }
        var sequence = -1
        var tallest = EdgeInsets()
        measurement.onChange = { [weak measurement, unowned host] size in
            guard size != reserved.peekValue else { return }
            host.enqueueBeforeCommit { [weak measurement, unowned host] atLimit in
                guard let measurement, !measurement.isDestroyed, let size = measurement.peekValue else { return }
                if sequence != host.updateSequence {
                    sequence = host.updateSequence
                    tallest = size
                }
                tallest.top = max(tallest.top, size.top)
                tallest.bottom = max(tallest.bottom, size.bottom)
                reserved.setSourceValueDuringUpdate(atLimit ? tallest : size)
            }
        }
        measurement.isEager = true

        // Consume each level's bar preferences once. Other keys still propagate.
        var preferences = content.preferences
        preferences[NavigationTitleKey.self] = inputs.constant(nil)
        preferences[ToolbarItemsKey.self] = inputs.constant([])
        if inputs.requests(NavigationBarOptionsKey.self) {
            preferences[NavigationBarOptionsKey.self] = inputs.constant(NavigationBarOptionsKey.defaultValue)
        }
        if inputs.requests(ScrollOffsetKey.self) { preferences[ScrollOffsetKey.self] = inputs.constant(nil) }
        if inputs.requests(PhoneScrollBackgroundKey.self) { preferences[PhoneScrollBackgroundKey.self] = inputs.constant(nil) }
        if inputs.requests(TabScrollOffsetKey.self) {
            preferences[TabScrollOffsetKey.self] = Attribute(graph, isEqual: { $0 == $1 }) { offset?.value?.y }
        }
        if inputs.requests(PhoneToolbarConfigurationKey.self) {
            preferences[PhoneToolbarConfigurationKey.self] = inputs.constant(.init())
        }
        if inputs.requests(PhoneSearchPresentationKey.self) { preferences[PhoneSearchPresentationKey.self] = inputs.constant(nil) }
        return _ViewOutputs(layout: layout, preferences: PreferenceOutputs.combine(
            [preferences, top.preferences, bottom.preferences], keys: inputs.preferenceKeys, subgraph: graph))
    }
}

private final class PhoneLevelComputer: UnaryLayoutComputer {
    let reserved: EdgeInsets

    init(child: LayoutComputer, reserved: EdgeInsets, path: ViewPath, tracer: UpdateTracer) {
        self.reserved = reserved
        super.init(child: child, path: path, tracer: tracer)
    }

    override func computeSize(_ proposal: ProposedViewSize) -> CGSize {
        var size = child.sizeThatFits(proposal.inset(by: reserved))
        size.height += reserved.vertical
        return proposal.replacingUnspecifiedDimensions(by: size)
    }

    override func placeChild(in geometry: ViewGeometry, child: LayoutComputer) -> ViewGeometry {
        let size = ProposedViewSize(geometry.size).inset(by: reserved).replacingUnspecifiedDimensions()
        let proposal = geometry.proposal.inset(by: reserved)
        let available = ViewGeometry(origin: CGPoint(x: geometry.origin.x, y: geometry.origin.y + reserved.top),
                                     size: size, proposal: proposal)
        return available.aligning(childSize: child.sizeThatFits(proposal), child: child,
                                  container: ViewDimensions(size: size), alignment: .center, proposal: proposal)
    }
}

private struct _PhoneNavigationBar: View {
    let source: PhoneBarInputs
    let pop: (@MainActor () -> Void)?
    let inlineByDefault: Bool
    @Environment(\.layoutDirection) private var direction
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isPhoneSheet) private var isSheet
    @Environment(\.hasCustomSheetBackground) private var customBackground
    @Environment(\.phoneSheetGlass) private var glass
    @Environment(\.phoneToolbarConfiguration) private var inheritedConfiguration
    @State private var overflow = PhoneToolbarOverflowSelection()

    var body: some View {
        let pageTitle = source.title?.value.flatMap { text -> Text? in
            switch text.storage {
            case .verbatim(let string) where string.isEmpty: return nil
            case .localized(let key, _, _) where key.key.isEmpty: return nil
            default: return text
            }
        }
        let options = source.options?.value ?? NavigationBarOptionsKey.defaultValue
        let search = source.searchPresentation?.value
        var configuration = source.toolbarConfiguration?.value ?? PhoneToolbarConfiguration()
        configuration.takeDefaults(from: inheritedConfiguration)
        let role = configuration.role ?? .automatic
        let titleLeads = role == .editor || role == .browser
        let titleMenu = configuration.titleMenu
        let requested = relocatingToolbarSearch(source.items?.value ?? [], phone: true)
        let titleItem = requested.first { $0.defaultItemKind == .title && isPhoneTitlePlacement($0.placement) }
        let title = titleItem == nil ? pageTitle : nil
        let items = requested.compactMap { entry -> ToolbarEntry? in
            guard search?.hiddenToolbar != .top || entry.isPhoneToolbarSearch else { return nil }
            guard entry.defaultItemKind != nil else { return entry }
            guard entry.id == titleItem?.id, let pageTitle else { return nil }
            return ToolbarEntry(id: entry.id, placement: entry.placement == .automatic ? .principal : entry.placement,
                                content: AnyView(titleLabel(pageTitle, menu: titleMenu, size: 17, weight: .semibold)),
                                environment: entry.environment, button: nil)
        }
        let leading = items.filter { $0.phonePlacement == .leading }
        let trailingActions = items.filter { $0.phonePlacement == .trailing && !$0.isOverflowMenu }
        let suppliedOverflow = items.filter(\.isOverflowMenu)
        let prioritizesActions = (leading + trailingActions).contains { $0.visibilityPriority != nil && $0.phoneOverflowTitle != nil }
        let usesFlexibleSpacing = (leading + trailingActions).contains { $0.spacerSizing == .flexible }
        let trailing = trailingItems(actions: trailingActions, leading: leading, supplied: suppliedOverflow, adaptive: prioritizesActions)
        let principal = items.filter { $0.phonePlacement == .principal }
        let back = options.hidesBackButton ? nil : pop
        let large = principal.isEmpty && title != nil && (options.mode == .large || (options.mode == .automatic && !titleLeads && (isSheet || !inlineByDefault)))
        return Group {
          if options.visibility != .hidden, title != nil || back != nil || !leading.isEmpty || !trailing.isEmpty || !principal.isEmpty {
            let minimized = source.minimized.value
            let position = large ? source.largeTitle.value : nil
            // At the large-title edge the scroll background already paints behind
            // both rows. Let that single fill show through until content moves under them.
            let atEdge = position?.offset == 0 && source.scrollBackgroundCoversPage?.value == true
            // A floating sheet blurs the page beneath the sheet. Its own rows still
            // move in front of that blur. Cover them as they enter the bar's gap.
            let ground = _PhoneNavigationLevel.pageBackground(grouped: source.grouped?.value == true, sheet: isSheet,
                                                              custom: customBackground || atEdge)
            let background = glass ? ground.opacity(source.sheetTint.value) : ground
            let collapsed = position?.collapsed ?? true
            let dimmed = source.dimmed.value
            VStack(spacing: 0) {
                let leadingTitle = titleLeads && !principal.isEmpty ? title : nil
                let titleGap: CGFloat = collapsed && title != nil && principal.isEmpty ? 8 : 0
                let center = HStack(spacing: 8) {
                    if !principal.isEmpty {
                        PhoneBarItems(items: principal, dimmed: dimmed)
                    } else if collapsed, let title {
                        titleLabel(title, menu: titleMenu, size: 17, weight: .semibold)
                    }
                }
                Group {
                    if prioritizesActions || usesFlexibleSpacing {
                        AnyLayout(PhoneToolbarOverflowLayout(titleLeads: titleLeads && principal.isEmpty,
                                                             titleGap: titleGap,
                                                             hasSuppliedMenu: !suppliedOverflow.isEmpty, selection: overflow)) {
                            if let back {
                                backButton(back, dimmed: dimmed).layoutValue(key: PhoneToolbarSlot.self, value: .leading(nil))
                            }
                            PhoneBarItems(items: leading, dimmed: dimmed, adaptiveSide: .leading)
                            if let leadingTitle {
                                titleLabel(leadingTitle, menu: titleMenu, size: 17, weight: .semibold)
                                    .layoutValue(key: PhoneToolbarSlot.self, value: .leading(nil))
                            }
                            center
                            PhoneBarItems(items: trailing, dimmed: dimmed, adaptiveSide: .trailing)
                        }
                    } else {
                        PhoneBarLayout(titleLeads: titleLeads && principal.isEmpty, titleGap: titleGap) {
                            HStack(spacing: 8) {
                                if let back { backButton(back, dimmed: dimmed) }
                                PhoneBarItems(items: leading, dimmed: dimmed)
                                if let leadingTitle { titleLabel(leadingTitle, menu: titleMenu, size: 17, weight: .semibold) }
                            }
                            .frame(minHeight: 44)
                            center
                            HStack(spacing: 8) { PhoneBarItems(items: trailing, dimmed: dimmed) }
                        }
                    }
                }
                .padding(.horizontal, 16)
                // The 44 pt action row stays centered at 22. Only inline
                // bars add clearance here. Large titles own their entire band.
                .padding(.bottom, large ? 0 : PhoneMetrics.inlineBarGap)
                .padding(.top, isSheet ? 16 : source.landscapeMargin.value)
                .background(background, ignoresSafeAreaEdges: [.top, .leading, .trailing])
                .zIndex(1) // Keep the shadow above the moving title background.
                if let position, let title {
                    titleLabel(title, menu: titleMenu, size: 34, weight: .bold)
                        .accessibilityHidden(collapsed)
                        // Descenders can reach into the retained inline gap. Keep its backing painted.
                        .opacity(collapsed ? 0 : 1)
                        .padding(.top, 14)
                        .padding(.bottom, 7)
                        .frame(maxWidth: .infinity, minHeight: position.height, alignment: .leading)
                        .padding(.horizontal, 16)
                        .background(background, ignoresSafeAreaEdges: [.leading, .trailing])
                        .preference(key: TitleOffsetKey.self, value: max(0, position.offset))
                        .offset(y: -position.offset)
                        .clipped()
                        .allowsHitTesting(!collapsed && titleMenu != nil)
                }
            }
            .opacity(minimized ? 0 : 1)
            .allowsHitTesting(!minimized)
            .accessibilityHidden(minimized)
            .frame(height: minimized && configuration.safeAreaAdjustment != .disabled ? 0 : nil)
            .preference(key: BarModePreference.self, value: minimized ? .absent : (large ? .large : .inline))
            .transformPreference(TitleOffsetKey.self) { if minimized { $0 = 0 } }
          }
        }
    }

    private func trailingItems(actions: [ToolbarEntry], leading: [ToolbarEntry], supplied: [ToolbarEntry], adaptive: Bool) -> [ToolbarEntry] {
        guard let first = supplied.first ?? (adaptive ? actions.first ?? leading.first : nil) else { return actions }
        let content: AnyView
        if adaptive {
            let items = PhoneToolbarOverflowItems(supplied: supplied, actions: leading + actions, selection: overflow)
            content = AnyView(ToolbarOverflowButton(items: items).menuOrder(.fixed))
        } else {
            content = AnyView(ToolbarOverflowButton(items: ForEach(supplied, id: \.id) { entry in
                if let payload = entry.overflowItems { ToolbarCapturedMenuItems(item: payload) }
            }))
        }
        var combined = ToolbarEntry(id: "navigation.overflow", placement: .topBarTrailing,
                                    content: content, environment: first.environment, button: nil)
        combined.isOverflowMenu = true
        return actions + [combined]
    }

    private func backButton(_ action: @escaping @MainActor () -> Void, dimmed: Bool) -> some View {
        Button("Back", systemImage: direction == .rightToLeft ? "chevron.right" : "chevron.left", action: action)
            .buttonStyle(PhoneBarButtonStyle(icon: true, dimmed: dimmed))
            .labelStyle(.iconOnly)
            .accessibilityLabel("Back")
            .accessibilityAddTraits(.isButton)
    }

    @ViewBuilder private func titleLabel(_ title: Text, menu: ToolbarMenuContent?, size: CGFloat, weight: Font.Weight) -> some View {
        let label = title.font(.system(size: size * typeSize._scale, weight: weight))
            .lineLimit(1)
            .accessibilityAddTraits(.isHeader)
        if let menu {
            Menu {
                ToolbarCapturedMenuItems(item: menu)
            } label: {
                HStack(spacing: 5) {
                    label
                    _MenuIndicator()
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(title.plainString)
        } else {
            label
        }
    }
}

/// Keep the title centered in the full bar where possible, narrowing it
/// between the two action groups when either side needs more room.
private struct PhoneBarLayout: Layout {
    let titleLeads: Bool
    let titleGap: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return CGSize(width: proposal.width ?? sizes.reduce(0) { $0 + $1.width },
                      height: max(44, sizes.map(\.height).max() ?? 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        guard subviews.count == 3 else { return }
        let left = subviews[0]
        let right = subviews[2]
        let idealLeft = left.sizeThatFits(.unspecified).width
        let idealRight = right.sizeThatFits(.unspecified).width
        let leftWidth = min(idealLeft, max(bounds.width / 2, bounds.width - idealRight))
        let rightWidth = min(idealRight, bounds.width - leftWidth)
        left.place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: leftWidth, height: bounds.height))
        right.place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: ProposedViewSize(width: rightWidth, height: bounds.height))
        placePhoneBarCenter(subviews[1], in: bounds, leftWidth: leftWidth > 0 ? leftWidth + titleGap : 0,
                            rightWidth: rightWidth > 0 ? rightWidth + titleGap : 0, titleLeads: titleLeads)
    }
}

@MainActor
func placePhoneBarCenter(_ center: LayoutSubview, in bounds: CGRect, leftWidth: CGFloat, rightWidth: CGFloat,
                         titleLeads: Bool) {
    let start = bounds.minX + leftWidth
    let end = bounds.maxX - rightWidth
    guard end > start else { center.hide(); return }
    let available = ProposedViewSize(width: end - start, height: bounds.height)
    let half = center.sizeThatFits(available).width / 2
    let x = titleLeads ? start + half : min(max(bounds.midX, start + half), end - half)
    center.place(at: CGPoint(x: x, y: bounds.midY), anchor: .center, proposal: available)
}

private struct _PhoneBottomBar: View {
    let source: PhoneBarInputs
    let backdrop: AnyShapeStyle
    var body: some View {
        let hidesActions = source.searchPresentation?.value?.hiddenToolbar == .bottom
        let items = relocatingToolbarSearch(source.items?.value ?? [], phone: true).filter {
            $0.defaultItemKind == nil && $0.phonePlacement == .bottom && (!hidesActions || $0.isPhoneToolbarSearch)
        }
        if !items.isEmpty {
            // Outer spacers would share the room requested by a group's own spacer.
            let center = !items.contains { $0.spacerSizing == .flexible || $0.content.storage.type == Spacer.self }
            // The viewport extends behind the individual button capsules.
            HStack(spacing: 8) {
                if center { Spacer(minLength: 0) }
                PhoneBarItems(items: items, dimmed: source.dimmed.value, backdrop: backdrop)
                if center { Spacer(minLength: 0) }
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .padding(.bottom, PhoneMetrics.inlineBarGap)
        }
        forUnsupportedItems()
    }

    private func forUnsupportedItems() -> some View {
        let items = source.items?.value ?? []
        return EmptyView()
            ._unsupported(items.contains { $0.search != nil }, "searchable")
    }
}

private struct PhoneBarItems: View {
    let items: [ToolbarEntry]
    let dimmed: Bool
    var adaptiveSide: PhoneToolbarSide? = nil
    var backdrop: AnyShapeStyle?
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ForEach(items, id: \.id) { item in
            let labelStyle = item.environment.toolbarLabelStyle
            let icon = labelStyle?.showsTitle != true && (item.isOverflowMenu || item.button?.systemImage != nil)
            item.content
                .buttonStyle(PhoneBarButtonStyle(icon: icon, dimmed: dimmed,
                                                 confirmation: item.placement == .confirmationAction, backdrop: backdrop))
                .modifier(ToolbarItemLabelAppearance(style: labelStyle, automatic: .iconOnly))
                // An item captures its content environment at the toolbar site. Appearance
                // follows the live bar even when the item itself has not changed.
                .environment(\.colorScheme, scheme)
                .environment(\.self, item.environment)
                ._accessibility { properties in
                    if properties.label == nil { properties.label = item.button?.title ?? item.button?.help }
                    if item.button != nil { properties.addedTraits.insert(.isButton) }
                }
                .layoutValue(key: PhoneToolbarSlot.self, value: slot(for: item))
        }
    }

    private func slot(for item: ToolbarEntry) -> PhoneToolbarSlot.Value {
        guard let adaptiveSide else { return .center }
        if item.isOverflowMenu { return .overflow }
        let action = item.phoneOverflowPriority.map { PhoneToolbarSlot.Action(id: item.id, priority: $0) }
        return adaptiveSide == .leading ? .leading(action) : .trailing(action)
    }
}

private struct PhoneBarButtonStyle: ButtonStyle {
    let icon: Bool
    let dimmed: Bool
    var confirmation = false
    var backdrop: AnyShapeStyle?

    func makeBody(configuration: Configuration) -> some View {
        let face = PhoneBarButtonFace(configuration: configuration, icon: icon, dimmed: dimmed, confirmation: confirmation)
        if let backdrop {
            // Keep scrolling text out of the button face, including while the face dims on press.
            face.background { Capsule().fill(backdrop).allowsHitTesting(false) }
        } else {
            face
        }
    }
}

private struct PhoneBarButtonFace: View {
    private typealias Bar = PhoneMetrics.Bar
    let configuration: ButtonStyleConfiguration
    let icon: Bool
    let dimmed: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isEnabled) private var enabled
    let confirmation: Bool

    private var labelColor: Color {
        if !enabled { return dimmed ? Bar.dimmedDisabledLabel : Bar.disabledLabel }
        if configuration.role == .destructive { return .red }
        return dimmed ? Bar.dimmedLabel : .primary
    }

    var body: some View {
        let size = icon ? PhoneMetrics.Bar.symbolSize : 17
        let weight: Font.Weight = icon ? .regular : confirmation ? .semibold : .medium
        configuration.label
            .font(.system(size: size * typeSize._scale, weight: weight))
            .lineLimit(1)
            .foregroundStyle(labelColor)
            .environment(\.dimsDisabledContent, false)
            .padding(.horizontal, icon ? 0 : PhoneMetrics.Bar.textPadding)
            .frame(minWidth: PhoneMetrics.Bar.buttonHeight, minHeight: PhoneMetrics.Bar.buttonHeight)
            .background { PhoneBarCapsule(reflects: !dimmed) }
            .opacity(enabled && configuration.isPressed ? 0.6 : 1)
    }
}

/// Paint the shadow behind the outside contour, then the face and its
/// reflection. All bands use ordinary shape paint without a blur layer.
struct PhoneBarCapsule: View {
    private typealias Bar = PhoneMetrics.Bar
    var fill: Color?
    var reflects = true

    var body: some View {
        let pixel = Bar.hairline
        ZStack {
            if reflects {
                ForEach(Bar.shadowBands.indices, id: \.self) { index in
                    let band = Bar.shadowBands[index]
                    Capsule().fill(Bar.shadow).padding(-band.spread).offset(y: band.drop)
                }
            }
            Capsule().strokeBorder(Bar.contour(0.55), lineWidth: pixel).padding(-2 * pixel)
            Capsule().strokeBorder(Bar.contour(1), lineWidth: pixel).padding(-pixel)
            if let fill {
                Capsule().fill(fill)
            } else {
                Canvas { context, size in
                    // Dark glass adds almost the same light on black and grey.
                    // Blend the path directly, without a compositing group.
                    if context.environment.colorScheme == .dark { context.blendMode = .plusLighter }
                    let path = Capsule().path(in: CGRect(origin: .zero, size: size))
                    context.fill(path, with: reflects ? .style(Bar.face) : .color(Bar.dimmedFace))
                }
            }
            if reflects {
                Capsule().strokeBorder(Bar.reflection(1), lineWidth: 2 * pixel)
                Capsule().strokeBorder(Bar.reflection(0.38), lineWidth: 2 * pixel).padding(2 * pixel)
            }
        }
        .allowsHitTesting(false)
    }
}
