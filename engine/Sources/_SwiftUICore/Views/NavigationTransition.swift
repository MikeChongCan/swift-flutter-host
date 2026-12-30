import Foundation
import Observation

public protocol NavigationTransition {}

public struct AutomaticNavigationTransition: NavigationTransition {}
public struct CrossFadeNavigationTransition: NavigationTransition, Sendable {}

public struct ZoomNavigationTransition: NavigationTransition {
    let source: MatchKey
}

public struct AnyNavigationTransition: NavigationTransition {
    let style: NavigationTransitionStyle

    public init(_ transition: some NavigationTransition) {
        switch transition {
        case let erased as Self: style = erased.style
        case let zoom as ZoomNavigationTransition: style = .zoom(zoom.source)
        case is CrossFadeNavigationTransition: style = .crossFade
        case is AutomaticNavigationTransition: style = .automatic
        default: style = .custom
        }
    }
}

extension NavigationTransition where Self == AutomaticNavigationTransition {
    public static var automatic: Self { Self() }
}

extension NavigationTransition where Self == CrossFadeNavigationTransition {
    public static var crossFade: Self { Self() }
}

extension NavigationTransition where Self == ZoomNavigationTransition {
    public static func zoom(sourceID: some Hashable, in namespace: Namespace.ID) -> Self {
        Self(source: MatchKey(namespace: namespace, id: AnyHashable(sourceID)))
    }
}

public protocol MatchedTransitionSourceConfiguration: Sendable {}
public struct EmptyMatchedTransitionSourceConfiguration: MatchedTransitionSourceConfiguration {}

private struct NavigationMatchAppearance: MatchedTransitionSourceConfiguration, Equatable {
    var background: Color?
    var roundedClip: RoundedRectangle?
    var shadow: ShadowStyle?

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.background == rhs.background && lhs.shadow == rhs.shadow &&
            lhs.roundedClip?.cornerSize == rhs.roundedClip?.cornerSize && lhs.roundedClip?.style == rhs.roundedClip?.style
    }
}

extension MatchedTransitionSourceConfiguration {
    public func background(_ color: Color) -> some MatchedTransitionSourceConfiguration {
        var appearance = self as? NavigationMatchAppearance ?? NavigationMatchAppearance()
        appearance.background = color
        return appearance
    }

    public func clipShape(_ shape: RoundedRectangle) -> some MatchedTransitionSourceConfiguration {
        var appearance = self as? NavigationMatchAppearance ?? NavigationMatchAppearance()
        appearance.roundedClip = shape
        return appearance
    }

    public func cornerRadius(_ radius: CGFloat) -> some MatchedTransitionSourceConfiguration {
        clipShape(RoundedRectangle(cornerRadius: radius))
    }

    public func shadow(color: Color = Color(.sRGBLinear, white: 0, opacity: 0.33), radius: CGFloat,
                       x: CGFloat = 0, y: CGFloat = 0) -> some MatchedTransitionSourceConfiguration {
        var appearance = self as? NavigationMatchAppearance ?? NavigationMatchAppearance()
        appearance.shadow = .drop(color: color, radius: radius, x: x, y: y)
        return appearance
    }
}

extension View {
    public func navigationTransition(_ style: some NavigationTransition) -> some View {
        modifier(NavigationTransitionModifier(style: AnyNavigationTransition(style).style))
    }

    public func matchedTransitionSource(id: some Hashable, in namespace: Namespace.ID) -> some View {
        matchedTransitionSource(id: id, in: namespace) { $0 }
    }

    public func matchedTransitionSource(id: some Hashable, in namespace: Namespace.ID,
                                        configuration: (EmptyMatchedTransitionSourceConfiguration) -> some MatchedTransitionSourceConfiguration) -> some View {
        let configuration = configuration(EmptyMatchedTransitionSourceConfiguration())
        return modifier(NavigationMatchSourceSite(source: NavigationMatchSource(
            key: MatchKey(namespace: namespace, id: AnyHashable(id)),
            appearance: configuration as? NavigationMatchAppearance ?? NavigationMatchAppearance(),
            supportsAppearance: configuration is EmptyMatchedTransitionSourceConfiguration || configuration is NavigationMatchAppearance)))
    }
}

enum NavigationTransitionStyle: Equatable {
    case automatic, crossFade, zoom(MatchKey), custom

    var retainsSourcePosition: Bool {
        switch self {
        case .crossFade, .zoom: true
        case .automatic, .custom: false
        }
    }

    var source: MatchKey? {
        if case .zoom(let source) = self { return source }
        return nil
    }
}

private struct NavigationTransitionModifier: ViewModifier {
    let style: NavigationTransitionStyle
    @Environment(\.mountedNavigationTransition) private var mountedStyle

    func body(content: Content) -> some View {
        content._unsupported(style != .automatic && style != mountedStyle, "navigationTransition outside a supported stack destination")
    }
}

@MainActor private protocol NavigationTransitionRoot {
    var navigationTransitionStyle: NavigationTransitionStyle? { get }
}

extension AnyView: NavigationTransitionRoot {
    var navigationTransitionStyle: NavigationTransitionStyle? {
        (storage.anyView as? any NavigationTransitionRoot)?.navigationTransitionStyle
    }
}

extension ModifiedContent: NavigationTransitionRoot where Content: View, Modifier: ViewModifier {
    var navigationTransitionStyle: NavigationTransitionStyle? {
        if let navigation = modifier as? NavigationTransitionModifier { return navigation.style }
        return (content as? any NavigationTransitionRoot)?.navigationTransitionStyle
    }
}

extension Group: NavigationTransitionRoot where Content: View {
    fileprivate var navigationTransitionStyle: NavigationTransitionStyle? {
        (content as? any NavigationTransitionRoot)?.navigationTransitionStyle
    }
}

extension Optional: NavigationTransitionRoot where Wrapped: View {
    fileprivate var navigationTransitionStyle: NavigationTransitionStyle? {
        guard let wrapped = self else { return nil }
        return (wrapped as? any NavigationTransitionRoot)?.navigationTransitionStyle
    }
}

extension _ConditionalContent: NavigationTransitionRoot where TrueContent: View, FalseContent: View {
    fileprivate var navigationTransitionStyle: NavigationTransitionStyle? {
        switch storage {
        case .trueContent(let content): (content as? any NavigationTransitionRoot)?.navigationTransitionStyle
        case .falseContent(let content): (content as? any NavigationTransitionRoot)?.navigationTransitionStyle
        }
    }
}

private enum MountedNavigationTransitionKey: EnvironmentKey {
    static var defaultValue: NavigationTransitionStyle? { nil }
}

extension EnvironmentValues {
    var mountedNavigationTransition: NavigationTransitionStyle? {
        get { self[MountedNavigationTransitionKey.self] }
        set { self[MountedNavigationTransitionKey.self] = newValue }
    }
}

@Observable @MainActor final class NavigationMatchRegistry {
    fileprivate struct Entry: Equatable {
        let page: Int
        let presentation: Int?
        let key: MatchKey
        let frame: CGRect
        let appearance: NavigationMatchAppearance
    }

    fileprivate var entries = [ObjectIdentifier: Entry]()
    fileprivate var activeSources = [Int: (key: MatchKey, presentation: Int?)]()

    func setSource(_ source: MatchKey?, from presentation: Int?, forSheet sheet: Int) {
        if let source {
            if activeSources[sheet]?.key != source || activeSources[sheet]?.presentation != presentation {
                activeSources[sheet] = (source, presentation)
            }
        } else if activeSources[sheet] != nil {
            activeSources[sheet] = nil
        }
    }

    func isActiveSource(_ key: MatchKey, presentation: Int?) -> Bool {
        activeSources.values.contains { $0.key == key && $0.presentation == presentation }
    }

    func transition(source: MatchKey, page: Int, viewport: CGRect) -> AnyTransition? {
        let matching = entries.values.filter { $0.page == page && $0.key == source && $0.frame.intersects(viewport) }
        guard matching.count == 1, let entry = matching.first else { return nil }
        return effect(for: entry.frame.intersection(viewport), appearance: entry.appearance, destination: viewport).map { AnyTransition($0) }
    }

    func sheetTransition(source: MatchKey, page: Int?, presentation: Int?, destination: CGRect) -> AnyTransition.Effect? {
        let matching = entries.values.filter { entry in
            entry.key == source && (page == nil || entry.page == page) && entry.presentation == presentation && !entry.frame.isEmpty
        }
        guard matching.count == 1, let entry = matching.first else { return nil }
        return effect(for: entry.frame, appearance: entry.appearance, destination: destination)
    }

    private func effect(for frame: CGRect, appearance: NavigationMatchAppearance, destination: CGRect) -> AnyTransition.Effect? {
        guard frame.width > 0, frame.height > 0 else { return nil }
        guard destination.width > 0, destination.height > 0 else { return nil }
        let scale = CGSize(width: frame.width / destination.width, height: frame.height / destination.height)
        var effect = AnyTransition.Effect(opacity: 0.12, scale: scale,
                                          offset: CGSize(width: frame.midX - destination.midX, height: frame.midY - destination.midY))
        if let shape = appearance.roundedClip {
            let normalized = RoundedRectangle(cornerSize: CGSize(width: shape.cornerSize.width / scale.width,
                                                                  height: shape.cornerSize.height / scale.height), style: shape.style)
            effect.clip = TransitionClip(active: normalized, identity: RoundedRectangle(cornerRadius: 0, style: shape.style))
        }
        return effect
    }
}

struct NavigationMatchScope {
    let registry: NavigationMatchRegistry
    let page: Int
    let coveredBy: MatchKey?
}

@MainActor struct SheetNavigationTransition {
    let registry: NavigationMatchRegistry
    let style: @MainActor () -> NavigationTransitionStyle?
    let presenter: Attribute<EnvironmentValues>

    struct Motion {
        let effect: AnyTransition.Effect
        let source: MatchKey?
        let presenter: Int?
        var sourceMissing = false
    }

    func motion(in destination: CGRect) -> Motion? {
        guard let style = style(), style.retainsSourcePosition else { return nil }
        let environment = presenter.value
        let fade = AnyTransition.Effect(opacity: 0)
        if environment.accessibilityReduceMotion || style == .crossFade {
            return Motion(effect: fade, source: nil, presenter: nil)
        }
        guard let source = style.source else { return nil }
        let scope = environment.navigationMatchScope
        let presentation = environment.phonePresentationID
        let matching = scope?.registry ?? registry
        if let effect = matching.sheetTransition(source: source, page: scope?.page, presentation: presentation, destination: destination) {
            return Motion(effect: effect, source: source, presenter: presentation)
        }
        return Motion(effect: fade, source: nil, presenter: nil, sourceMissing: true)
    }
}

extension NavigationMatchScope: _GraphComparable {
    nonisolated static func _isIdentical(_ lhs: Self, _ rhs: Self) -> Bool {
        lhs.registry === rhs.registry && lhs.page == rhs.page && lhs.coveredBy == rhs.coveredBy
    }
}

private enum NavigationMatchScopeKey: EnvironmentKey {
    static var defaultValue: NavigationMatchScope? { nil }
}

private enum PresentationMatchRegistryKey: EnvironmentKey {
    static var defaultValue: NavigationMatchRegistry? { nil }
}

extension EnvironmentValues {
    var navigationMatchScope: NavigationMatchScope? {
        get { self[NavigationMatchScopeKey.self] }
        set { self[NavigationMatchScopeKey.self] = newValue }
    }

    fileprivate var presentationMatchRegistry: NavigationMatchRegistry? {
        get { self[PresentationMatchRegistryKey.self] }
        set { self[PresentationMatchRegistryKey.self] = newValue }
    }
}

private final class NavigationMatchSite {}

private struct NavigationMatchSourceSite: ViewModifier {
    let source: NavigationMatchSource
    typealias Body = Never

    private struct Measurement: Equatable {
        let stack: NavigationMatchRegistry?
        let entry: NavigationMatchRegistry.Entry

        static func == (lhs: Self, rhs: Self) -> Bool { lhs.stack === rhs.stack && lhs.entry == rhs.entry }
    }

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
                          body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        let host = inputs.host
        guard host.renderer.backend.interfaceFamily == .phone else { return body(inputs) }
        let site = NavigationMatchSite()
        let modal = host.presentations.navigationMatches
        let measure = Attribute<Measurement>(inputs.subgraph, isEqual: { $0 == $1 }) {
            let environment = inputs.environment.value
            let scope = environment.navigationMatchScope
            let source = modifier.value.source
            let proxy = inputs.geometryProxy(for: inputs.geometry.value)
            var frame = proxy.frame(in: .global)
            if let scrollBounds = proxy.bounds(of: .scrollView) {
                frame = frame.intersection(scrollBounds.offsetBy(dx: frame.minX, dy: frame.minY))
            }
            return Measurement(stack: scope?.registry, entry: .init(page: scope?.page ?? 0, presentation: environment.phonePresentationID,
                                                                    key: source.key, frame: frame, appearance: source.appearance))
        }
        measure.order = inputs.depth
        var registered: NavigationMatchRegistry?
        measure.observeSettled(in: host) { old, new in
            let id = ObjectIdentifier(site)
            if old?.stack !== new.stack { old?.stack?.entries[id] = nil }
            registered = new.stack
            new.stack?.entries[id] = new.entry
            modal.entries[id] = new.entry
        }
        inputs.subgraph.onDestroy {
            let id = ObjectIdentifier(site)
            registered?.entries[id] = nil
            modal.entries[id] = nil
        }
        var child = inputs
        child.environment = inputs.environment.map(inputs.subgraph) { environment in
            var value = environment
            value.presentationMatchRegistry = modal
            return value
        }
        return NavigationMatchSource._makeView(modifier: modifier.project(inputs) { $0.source }, inputs: child, body: body)
    }
}

private struct NavigationMatchSource: ViewModifier {
    let key: MatchKey
    let appearance: NavigationMatchAppearance
    let supportsAppearance: Bool
    @Environment(\.navigationMatchScope) private var scope
    @Environment(\.presentationMatchRegistry) private var modal
    @Environment(\.phonePresentationID) private var presentation

    func body(content: Content) -> some View {
        let canDecorate = appearance != NavigationMatchAppearance()
        let matchesModal = canDecorate && modal?.isActiveSource(key, presentation: presentation) == true
        let covered = scope?.coveredBy == key || matchesModal
        let surface = content
            .modifier(NavigationMatchSourceClip(shape: covered ? appearance.roundedClip : nil))
            .background {
                if covered, let background = appearance.background {
                    let shape = appearance.roundedClip ?? RoundedRectangle(cornerRadius: 0)
                    shape.fill(background)
                }
            }
        return decorateShadow(surface, active: covered)
            ._unsupported(!supportsAppearance, "matchedTransitionSource custom configuration")
    }

    @ViewBuilder private func decorateShadow<V: View>(_ view: V, active: Bool) -> some View {
        if let shadow = appearance.shadow {
            view.shadow(color: active ? shadow.color : .clear, radius: active ? shadow.radius : 0,
                        x: active ? shadow.x : 0, y: active ? shadow.y : 0)
        } else {
            view
        }
    }
}

private struct NavigationMatchSourceClip: PlatformEffectModifier {
    static var pathComponent: String { "navigationSourceClip" }
    static var hasActions: Bool { false }
    let shape: RoundedRectangle?

    func effect(size: CGSize) -> DisplayEffect {
        if let shape { return .clip(shape.path(in: CGRect(origin: .zero, size: size))) }
        return .group
    }
}
