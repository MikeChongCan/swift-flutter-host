import Foundation

public enum ScrollEdgeEffectStyle: UInt8, Sendable, Hashable { case automatic, hard, soft }

struct ScrollEdgeEffectConfiguration: Equatable, Sendable {
    var styles: [Edge: ScrollEdgeEffectStyle] = [:]
    var hidden: Edge.Set = []
    var configured: Edge.Set = []

    func resolve(insets: EdgeInsets, axes: Axis.Set, direction: LayoutDirection, color: Color.Resolved) -> ResolvedScrollEdgeEffects? {
        guard !configured.isEmpty else { return nil }
        func edge(_ edge: Edge, axis: Axis) -> ResolvedScrollEdgeEffects.Band {
            let semantic: Edge
            switch (edge, direction) {
            case (.leading, .rightToLeft): semantic = .trailing
            case (.trailing, .rightToLeft): semantic = .leading
            default: semantic = edge
            }
            guard axes.contains(axis == .vertical ? .vertical : .horizontal), configured.contains(Edge.Set(semantic)), !hidden.contains(Edge.Set(semantic)),
                  insets[edge] > 0 else { return ResolvedScrollEdgeEffects.Band() }
            return .init(width: insets[edge], style: styles[semantic] == .hard ? .hard : .soft)
        }
        let result = ResolvedScrollEdgeEffects(color: color, top: edge(.top, axis: .vertical), left: edge(.leading, axis: .horizontal),
                                              bottom: edge(.bottom, axis: .vertical), right: edge(.trailing, axis: .horizontal))
        return result.hasVisibleBand ? result : nil
    }
}

public struct ResolvedScrollEdgeEffects: Equatable, Sendable {
    public struct Band: Equatable, Sendable {
        public var width: CGFloat = 0
        public var style = ScrollEdgeEffectStyle.soft
    }

    public let color: Color.Resolved
    public let top: Band, left: Band, bottom: Band, right: Band
    public var hasVisibleBand: Bool { [top, left, bottom, right].contains { $0.width > 0 } }
}

private struct ScrollEdgeEffectKey: EnvironmentKey { static let defaultValue = ScrollEdgeEffectConfiguration() }

extension EnvironmentValues {
    var scrollEdgeEffects: ScrollEdgeEffectConfiguration {
        get { self[ScrollEdgeEffectKey.self] }
        set { self[ScrollEdgeEffectKey.self] = newValue }
    }
}

private struct _BackgroundExtension: ViewModifier {
    typealias Body = Never
    let enabled: Bool

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs, body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        guard inputs.host.renderer.backend.supportsCompositing else {
            let unsupported = modifier.project(inputs) { _UnsupportedModifier(name: $0.enabled ? "backgroundExtensionEffect: requires Flutter rendering" : nil) }
            return _UnsupportedModifier._makeView(modifier: unsupported, inputs: inputs, body: body)
        }
        let extensionEffect = Attribute<_BackgroundExtensionLayer>(inputs.subgraph) {
            let insets = modifier.value.enabled
                ? inputs.safeAreaExpansion(for: inputs.geometry.value, ignoring: .container)
                : nil
            return _BackgroundExtensionLayer(insets: insets)
        }
        return _BackgroundExtensionLayer._makeView(modifier: _GraphValue(extensionEffect), inputs: inputs, body: body)
    }
}

private struct _BackgroundExtensionLayer: PlatformEffectModifier {
    static var pathComponent: String { "backgroundExtensionEffect" }
    static var hasActions: Bool { false }
    let insets: EdgeInsets?
    func effect(size: CGSize) -> DisplayEffect { insets.map(DisplayEffect.backgroundExtension) ?? .group }
}

extension View {
    public func scrollEdgeEffectStyle(_ style: ScrollEdgeEffectStyle?, for edges: Edge.Set) -> some View {
        transformEnvironment(\.scrollEdgeEffects) { configuration in
            configuration.configured.formUnion(edges)
            for edge in Edge.allCases where edges.contains(Edge.Set(edge)) { configuration.styles[edge] = style }
        }
    }

    public func scrollEdgeEffectHidden(_ hidden: Bool = true, for edges: Edge.Set = .all) -> some View {
        transformEnvironment(\.scrollEdgeEffects) { configuration in
            configuration.configured.formUnion(edges)
            if hidden { configuration.hidden.formUnion(edges) } else { configuration.hidden.subtract(edges) }
        }
    }

    public func backgroundExtensionEffect() -> some View { backgroundExtensionEffect(isEnabled: true) }

    public func backgroundExtensionEffect(isEnabled: Bool) -> some View {
        modifier(_BackgroundExtension(enabled: isEnabled))
    }
}
