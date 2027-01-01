import Foundation

/// The appearance and optional tint of a glass surface.
public struct Glass: Equatable, Sendable {
    enum Kind: UInt8, Sendable { case regular, clear, identity }
    let kind: Kind
    var tint: Color?
    var isInteractive = false

    public static let regular = Glass(kind: .regular)
    public static let clear = Glass(kind: .clear)
    public static let identity = Glass(kind: .identity)
    public func tint(_ color: Color?) -> Glass { var copy = self; copy.tint = color; return copy }
    public func interactive(_ isEnabled: Bool = true) -> Glass { var copy = self; copy.isInteractive = isEnabled; return copy }
}

public enum GlassEffectTransition: UInt8, Sendable, Equatable {
    case identity, matchedGeometry, materialize

    @MainActor var animation: AnyTransition {
        switch self {
        case .identity: .identity
        case .matchedGeometry: .opacity
        case .materialize: .scale(scale: 0.86).combined(with: .opacity)
        }
    }
}

public struct DefaultGlassEffectShape: Shape {
    public init() {}
    public func path(in rect: CGRect) -> Path { Capsule().path(in: rect) }
}

/// IDs are used by the main-actor render tree and interned locally for the wire.
public struct GlassEffectIdentity: Hashable, @unchecked Sendable {
    let namespace: Namespace.ID
    let id: AnyHashable
}

private struct GlassContainerConfiguration: Equatable, Sendable {
    let id: Namespace.ID
    let spacing: CGFloat
}

private struct GlassContainerKey: EnvironmentKey { static let defaultValue: GlassContainerConfiguration? = nil }
private struct GlassIdentityKey: EnvironmentKey { static let defaultValue: GlassEffectIdentity? = nil }
private struct GlassUnionKey: EnvironmentKey { static let defaultValue: GlassEffectIdentity? = nil }
private struct GlassTransitionKey: EnvironmentKey { static let defaultValue: GlassEffectTransition? = nil }

extension EnvironmentValues {
    fileprivate var glassContainer: GlassContainerConfiguration? {
        get { self[GlassContainerKey.self] }
        set { self[GlassContainerKey.self] = newValue }
    }
    fileprivate var glassIdentity: GlassEffectIdentity? {
        get { self[GlassIdentityKey.self] }
        set { self[GlassIdentityKey.self] = newValue }
    }
    fileprivate var glassUnion: GlassEffectIdentity? {
        get { self[GlassUnionKey.self] }
        set { self[GlassUnionKey.self] = newValue }
    }
    fileprivate var glassTransition: GlassEffectTransition? {
        get { self[GlassTransitionKey.self] }
        set { self[GlassTransitionKey.self] = newValue }
    }
}

public struct GlassEffectContainer<Content: View>: View {
    @Namespace private var namespace
    let spacing: CGFloat
    let content: Content

    public init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.spacing = spacing ?? 16
        self.content = content()
    }

    public var body: some View {
        content.environment(\.glassContainer, GlassContainerConfiguration(id: namespace, spacing: spacing.isFinite ? max(0, spacing) : 0))
    }
}

public struct ResolvedGlassEffect: Equatable, Sendable {
    public let path: Path
    public let pathSize: CGSize
    public let variant: UInt8
    public let containerID: Int
    public let spacing: CGFloat
    public let union: GlassEffectIdentity?
    public let shape: ObjectIdentifier
    public let transition: GlassEffectTransition
    public let interactive: Bool
    public let tint: Color.Resolved
    public let dark: Bool
    public let reduceTransparency: Bool
}

private struct GlassMatchKey: Hashable {
    let container: Namespace.ID
    let identity: GlassEffectIdentity
}

private struct _GlassSurface<S: Shape>: View {
    let shape: S
    let glass: Glass
    var body: Never { primitiveBody(Self.self) }

    static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let inputs = inputs.with(path: "glassEffect")
        let geometry = inputs.geometry, environment = inputs.environment, renderer = inputs.host.renderer
        let supportsGlass = renderer.backend.supportsCompositing
        let group = renderer.makeGroup(path: inputs.path)
        renderer.append(group, to: inputs.render.parent)
        inputs.subgraph.onDestroy { renderer.remove(group) }
        let transition = Attribute<GlassEffectTransition>(inputs.subgraph, isEqual: { $0 == $1 }) {
            environment.value.glassContainer == nil ? .identity : environment.value.glassTransition ?? .matchedGeometry
        }
        transition.onChange = { value in group.transition = value.animation }
        transition.isEager = true
        let identity = Attribute<GlassMatchKey?>(inputs.subgraph, isEqual: { $0 == $1 }) {
            let env = environment.value
            guard supportsGlass, transition.value == .matchedGeometry, let container = env.glassContainer, let identity = env.glassIdentity else { return nil }
            return GlassMatchKey(container: container.id, identity: identity)
        }
        identity.onChange = { value in group.matchKey = value.map(AnyHashable.init) }
        identity.isEager = true
        var surface = inputs
        surface.accessibility = nil
        surface.render = _RenderInputs(parent: group, origin: inputs.render.origin)
        surface.makeLeafPlatformNode {
            let value = view.attribute.value, env = environment.value, size = geometry.value.size
            guard value.glass.kind != .identity else { return .empty }
            let path = value.shape.path(in: CGRect(origin: .zero, size: size), layoutDirection: env.layoutDirection)
            guard supportsGlass else {
                UnsupportedNotes.shared.add("glassEffect: backdrop and grouping require Flutter rendering")
                let tint = value.glass.tint?._resolveColor(in: env) ?? Material.regularMaterial._resolveColor(in: env)
                return .shape(ResolvedShape(path: path, fill: tint, stroke: nil, lineWidth: 0, pathSize: size))
            }
            if env.glassContainer == nil, env.glassUnion != nil || env.glassIdentity != nil {
                UnsupportedNotes.shared.add("glassEffectID and glassEffectUnion require a GlassEffectContainer")
            }
            if env.glassContainer == nil, env.glassTransition != nil {
                UnsupportedNotes.shared.add("glassEffectTransition requires a GlassEffectContainer")
            }
            return .effect(.glassSurface(ResolvedGlassEffect(
                path: path, pathSize: size, variant: value.glass.kind.rawValue,
                containerID: env.glassContainer?.id.value ?? 0, spacing: env.glassContainer?.spacing ?? 0,
                union: env.glassContainer == nil ? nil : env.glassUnion, shape: ObjectIdentifier(S.self),
                transition: transition.value, interactive: value.glass.isInteractive,
                tint: (value.glass.tint ?? .clear).resolve(in: env), dark: env.colorScheme == .dark,
                reduceTransparency: env.accessibilityReduceTransparency)))
        }
        let tracer = inputs.tracer, path = inputs.path
        return _ViewOutputs(layout: inputs.makeLayoutAttribute { FlexibleLayoutComputer(path: path, tracer: tracer) })
    }
}

extension View {
    public func glassEffect<S: Shape>(_ glass: Glass = .regular, in shape: S) -> some View {
        background { _GlassSurface(shape: shape, glass: glass) }
    }

    public func glassEffect(_ glass: Glass = .regular) -> some View { glassEffect(glass, in: DefaultGlassEffectShape()) }

    public func glassEffectID<ID: Hashable>(_ id: ID?, in namespace: Namespace.ID) -> some View {
        environment(\.glassIdentity, id.map { GlassEffectIdentity(namespace: namespace, id: AnyHashable($0)) })
    }

    public func glassEffectUnion<ID: Hashable>(id: ID?, namespace: Namespace.ID) -> some View {
        environment(\.glassUnion, id.map { GlassEffectIdentity(namespace: namespace, id: AnyHashable($0)) })
    }

    public func glassEffectTransition(_ transition: GlassEffectTransition) -> some View { environment(\.glassTransition, transition) }
}
