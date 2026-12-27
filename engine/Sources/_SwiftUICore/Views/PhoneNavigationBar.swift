import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

private enum PhoneSheetKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var isPhoneSheet: Bool {
        get { self[PhoneSheetKey.self] }
        set { self[PhoneSheetKey.self] = newValue }
    }
}

private struct PhoneBarOptions {
    var mode: NavigationBarItem.TitleDisplayMode = .automatic
    var hidden = false
}

struct _NavigationBarOptions: ViewModifier {
    var mode: NavigationBarItem.TitleDisplayMode = .automatic
    var hidden = false
    let api: String
    @Environment(\.interfaceFamily) private var family
    @Environment(\.navigationContext) private var context
    @Environment(\.isPhoneSheet) private var isSheet

    @ViewBuilder func body(content: Content) -> some View {
        if family == .phone && (context != nil || isSheet) {
            content.transformPreference(NavigationBarOptionsKey.self) { options in
                if mode != .automatic { options.mode = mode }
                if hidden { options.hidden = true }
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
        if next.hidden { value.hidden = true }
    }
}

/// Read a level's preferences directly in its inset views. The first layout
/// already has the correct bar height, even when the path starts nonempty.
private struct PhoneBarPreferences {
    let title: Attribute<Text?>?
    let items: Attribute<[ToolbarEntry]>?
    let options: Attribute<PhoneBarOptions>?
    let offset: Attribute<CGPoint?>?
}

private struct _PhoneBarCapture: ViewModifier {
    let source: LastValue<PhoneBarPreferences>
    typealias Body = Never

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let outputs = body(inputs.requesting(NavigationTitleKey.self).requesting(ToolbarItemsKey.self)
            .requesting(NavigationBarOptionsKey.self).requesting(ScrollOffsetKey.self))
        let preferences = outputs.preferences
        let graph = inputs.subgraph
        let source = AnyAttribute.withoutDependencies { modifier.attribute.value.source }
        source.value = PhoneBarPreferences(
            title: preferences.attribute(for: NavigationTitleKey.self, in: graph),
            items: preferences.attribute(for: ToolbarItemsKey.self, in: graph),
            options: preferences.attribute(for: NavigationBarOptionsKey.self, in: graph),
            offset: preferences.attribute(for: ScrollOffsetKey.self, in: graph)
        )
        return _PhoneBarBoundary.consume(outputs, inputs: inputs)
    }
}

/// A stack owns its bars. The surrounding sheet must not traverse the
/// stack's GeometryReader to measure the very insets that size it.
struct _PhoneBarBoundary: ViewModifier {
    typealias Body = Never

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        consume(body(inputs), inputs: inputs)
    }

    static func consume(_ content: _ViewOutputs, inputs: _ViewInputs) -> _ViewOutputs {
        var outputs = content
        outputs.preferences[NavigationTitleKey.self] = inputs.constant(nil)
        outputs.preferences[ToolbarItemsKey.self] = inputs.constant([])
        if inputs.requests(NavigationBarOptionsKey.self) {
            outputs.preferences[NavigationBarOptionsKey.self] = inputs.constant(NavigationBarOptionsKey.defaultValue)
        }
        if inputs.requests(ScrollOffsetKey.self) { outputs.preferences[ScrollOffsetKey.self] = inputs.constant(nil) }
        return outputs
    }
}

struct _PhoneNavigationLevel: View {
    let content: AnyView
    let pop: (@MainActor () -> Void)?
    let inlineByDefault: Bool
    @State private var source = LastValue<PhoneBarPreferences>()

    static let background = Color.dynamic(Color.rgb(242 / 255, 242 / 255, 247 / 255), Color.rgb(0, 0, 0))
    static let sheetBackground = Color.dynamic(Color.rgb(242 / 255, 242 / 255, 247 / 255), Color.rgb(28 / 255, 28 / 255, 30 / 255))

    var body: some View {
        content
            .modifier(_PhoneBarCapture(source: source))
            // Use the layout directly here. The family switch in safeAreaInset
            // defers its content, so the outer bar would read before capture.
            .modifier(_SafeAreaInsetLayout(edge: .top, alignment: .top, spacing: 0,
                inset: _PhoneNavigationBar(source: source, pop: pop, inlineByDefault: inlineByDefault)))
            .modifier(_SafeAreaInsetLayout(edge: .bottom, alignment: .bottom, spacing: 0,
                inset: _PhoneBottomBar(source: source)))
    }
}

private struct _PhoneNavigationBar: View {
    let source: LastValue<PhoneBarPreferences>
    let pop: (@MainActor () -> Void)?
    let inlineByDefault: Bool
    @Environment(\.layoutDirection) private var direction
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isPhoneSheet) private var isSheet

    var body: some View {
        let preferences = source.value
        let title = preferences?.title?.value
        let options = preferences?.options?.value ?? NavigationBarOptionsKey.defaultValue
        let items = preferences?.items?.value ?? []
        let leading = items.filter { $0.phonePlacement == .leading }
        let trailing = items.filter { $0.phonePlacement == .trailing }
        let principal = items.filter { $0.phonePlacement == .principal }
        let back = options.hidden ? nil : pop
        let large = principal.isEmpty && title != nil && (options.mode == .large || (options.mode == .automatic && (isSheet || !inlineByDefault)))
        let background = isSheet ? _PhoneNavigationLevel.sheetBackground : _PhoneNavigationLevel.background
        let height = max(62, 41 * typeSize._scale + 21)
        let offset = max(0, preferences?.offset?.value?.y ?? 0)
        let collapsed = !large || offset >= height
        if title != nil || back != nil || !leading.isEmpty || !trailing.isEmpty || !principal.isEmpty {
            VStack(spacing: 0) {
                PhoneBarLayout(rtl: direction == .rightToLeft) {
                    HStack(spacing: 8) {
                        if let back {
                            Button("Back", systemImage: direction == .rightToLeft ? "chevron.right" : "chevron.left", action: back)
                                .buttonStyle(PhoneBarButtonStyle(icon: true))
                                .labelStyle(.iconOnly)
                                .accessibilityLabel("Back")
                                .accessibilityAddTraits(.isButton)
                        }
                        PhoneBarItems(items: leading)
                    }
                    .frame(minHeight: 44)
                    HStack(spacing: 8) {
                        if !principal.isEmpty {
                            PhoneBarItems(items: principal)
                        } else if collapsed, let title {
                            title.font(.system(size: 17 * typeSize._scale, weight: .semibold))
                                .lineLimit(1)
                                .accessibilityAddTraits(.isHeader)
                        }
                    }
                    HStack(spacing: 8) { PhoneBarItems(items: trailing) }
                }
                .padding(.horizontal, 16)
                .padding(.top, isSheet ? 16 : 0)
                .background(background, ignoresSafeAreaEdges: [.top, .leading, .trailing])
                if large, let title {
                    title.font(.system(size: 34 * typeSize._scale, weight: .bold))
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                        .accessibilityHidden(collapsed)
                        .padding(.top, 14)
                        .padding(.bottom, 7)
                        .frame(maxWidth: .infinity, minHeight: height, alignment: direction == .rightToLeft ? .trailing : .leading)
                        .padding(.horizontal, 16)
                        .background(background, ignoresSafeAreaEdges: [.leading, .trailing])
                        .offset(y: -min(offset, height))
                        .clipped()
                        .allowsHitTesting(false)
                }
            }
        }
    }
}

/// Keep the title centered in the full bar where possible, narrowing it
/// between the two action groups when either side needs more room.
private struct PhoneBarLayout: Layout {
    let rtl: Bool

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        return CGSize(width: proposal.width ?? sizes.reduce(0) { $0 + $1.width },
                      height: max(44, sizes.map(\.height).max() ?? 0))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        guard subviews.count == 3 else { return }
        let left = subviews[rtl ? 2 : 0]
        let right = subviews[rtl ? 0 : 2]
        let idealLeft = left.sizeThatFits(.unspecified).width
        let idealRight = right.sizeThatFits(.unspecified).width
        let leftWidth = min(idealLeft, max(bounds.width / 2, bounds.width - idealRight))
        let rightWidth = min(idealRight, bounds.width - leftWidth)
        left.place(at: CGPoint(x: bounds.minX, y: bounds.midY), anchor: .leading, proposal: ProposedViewSize(width: leftWidth, height: bounds.height))
        right.place(at: CGPoint(x: bounds.maxX, y: bounds.midY), anchor: .trailing, proposal: ProposedViewSize(width: rightWidth, height: bounds.height))
        let start = bounds.minX + leftWidth
        let end = bounds.maxX - rightWidth
        let center = subviews[1]
        guard end > start else { center.hide(); return }
        let available = ProposedViewSize(width: max(0, end - start), height: bounds.height)
        let half = center.sizeThatFits(available).width / 2
        let x = min(max(bounds.midX, start + half), end - half)
        center.place(at: CGPoint(x: x, y: bounds.midY), anchor: .center, proposal: available)
    }
}

private struct _PhoneBottomBar: View {
    let source: LastValue<PhoneBarPreferences>
    @Environment(\.isPhoneSheet) private var isSheet

    var body: some View {
        let items = source.value?.items?.value.filter { $0.phonePlacement == .bottom } ?? []
        if !items.isEmpty {
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                PhoneBarItems(items: items)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 44)
            .background(isSheet ? _PhoneNavigationLevel.sheetBackground : _PhoneNavigationLevel.background,
                        ignoresSafeAreaEdges: [.bottom, .leading, .trailing])
        }
        forUnsupportedItems()
    }

    private func forUnsupportedItems() -> some View {
        let items = source.value?.items?.value ?? []
        return EmptyView()
            ._unsupported(items.contains { $0.search != nil }, "searchable")
            ._unsupported(items.contains { $0.placement == .keyboard }, "toolbar(.keyboard)")
    }
}

private struct PhoneBarItems: View {
    let items: [ToolbarEntry]
    @Environment(\.layoutDirection) private var direction
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ForEach(items.indices, id: \.self) { index in
            let item = items[direction == .rightToLeft ? items.count - 1 - index : index]
            item.content
                .buttonStyle(PhoneBarButtonStyle(icon: item.button?.systemImage != nil))
                .labelStyle(.iconOnly)
                // An item captures its content environment at the toolbar site. Appearance
                // follows the live bar even when the item itself has not changed.
                .environment(\.colorScheme, scheme)
                .environment(\.self, item.environment)
                ._accessibility { properties in
                    if properties.label == nil { properties.label = item.button?.title ?? item.button?.help }
                    if item.button != nil { properties.addedTraits.insert(.isButton) }
                }
        }
    }
}

private struct PhoneBarButtonStyle: ButtonStyle {
    let icon: Bool

    func makeBody(configuration: Configuration) -> some View {
        PhoneBarButtonFace(configuration: configuration, icon: icon)
    }
}

private struct PhoneBarButtonFace: View {
    let configuration: ButtonStyleConfiguration
    let icon: Bool
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.isEnabled) private var enabled
    private static let fill = Color.dynamic(Color.rgb(244 / 255, 244 / 255, 248 / 255), Color.rgb(31 / 255, 31 / 255, 31 / 255))

    var body: some View {
        configuration.label
            .font(.system(size: 17 * typeSize._scale, weight: .semibold))
            .lineLimit(1)
            .foregroundStyle(configuration.role == .destructive ? Color.red : Color.primary)
            .padding(.horizontal, icon ? 0 : 14)
            .frame(minWidth: 36, minHeight: 36)
            .background(Self.fill, in: Capsule())
            .frame(minWidth: 44, minHeight: 44)
            .opacity(!enabled ? 0.4 : configuration.isPressed ? 0.6 : 1)
    }
}
