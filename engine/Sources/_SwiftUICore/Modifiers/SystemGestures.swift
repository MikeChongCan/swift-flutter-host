import Foundation

extension View {
    public nonisolated func defersSystemGestures(on edges: Edge.Set) -> some View {
        modifier(_DefersSystemGestures(edges: edges))
    }
}

private struct _DefersSystemGestures: ViewModifier {
    typealias Body = Never
    let edges: Edge.Set

    nonisolated init(edges: Edge.Set) { self.edges = edges }

    static func _makeView(modifier: _GraphValue<Self>, inputs: _ViewInputs,
                          body: @escaping @MainActor (_ViewInputs) -> _ViewOutputs) -> _ViewOutputs {
        guard inputs.host.renderer.backend.supportsSystemGestureExclusion else {
            let unsupported = modifier.project(inputs) {
                _UnsupportedModifier(name: $0.edges.isEmpty ? nil : "defersSystemGestures: requires the Android Flutter host")
            }
            return _UnsupportedModifier._makeView(modifier: unsupported, inputs: inputs, body: body)
        }
        let layer = modifier.project(inputs) { _SystemGestureExclusionLayer(edges: $0.edges) }
        return _SystemGestureExclusionLayer._makeView(modifier: layer, inputs: inputs, body: body)
    }
}

private struct _SystemGestureExclusionLayer: PlatformEffectModifier {
    static let pathComponent = "defersSystemGestures"
    static let hasActions = false
    let edges: Edge.Set

    func effect(size: CGSize) -> DisplayEffect { .systemGestureExclusion(edges) }

    func effect(size: CGSize, environment: Attribute<EnvironmentValues>) -> DisplayEffect {
        guard !edges.intersection(.horizontal).isEmpty, environment.value.layoutDirection == .rightToLeft else {
            return effect(size: size)
        }
        var physical = edges.subtracting(.horizontal)
        if edges.contains(.leading) { physical.insert(.trailing) }
        if edges.contains(.trailing) { physical.insert(.leading) }
        return .systemGestureExclusion(physical)
    }
}
