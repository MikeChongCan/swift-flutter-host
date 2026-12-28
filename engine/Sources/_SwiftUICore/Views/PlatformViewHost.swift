import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

/// A native view embedded in the hierarchy (`NSViewRepresentable`, `UIViewRepresentable`, a GTK
/// widget, ...). Backend modules implement this protocol for their platform's representables.
@MainActor
public protocol _PlatformViewProvider: AnyObject {
    /// The native view object (NSView, GtkWidget, ...). The backend embeds it as is.
    var platformView: AnyObject { get }
    /// Size for a proposal (defaults to intrinsic content size / flexible).
    func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize
    /// Called once when the view leaves the hierarchy.
    func dismantle()
    /// The view shows nothing and takes no touches (it only watches its window or its size), so the backend does not get it.
    var isInvisible: Bool { get }
    /// The view's size after the layout, when it changes.
    func setSize(_ size: CGSize)
}

extension _PlatformViewProvider {
    public var isInvisible: Bool { false }
    public func setSize(_ size: CGSize) {}
}

/// Identity + version of a hosted native view (content changes when the representable updated).
public struct PlatformViewToken: Equatable, @unchecked Sendable {
    public let object: AnyObject
    public let version: Int

    public static func == (lhs: PlatformViewToken, rhs: PlatformViewToken) -> Bool {
        lhs.object === rhs.object && lhs.version == rhs.version
    }
}

@MainActor
private final class PlatformViewState {
    var provider: _PlatformViewProvider?
    var version = 0
}

final class PlatformViewComputer: LayoutComputer {
    let provider: _PlatformViewProvider
    let version: Int

    init(provider: _PlatformViewProvider, version: Int, path: ViewPath, tracer: UpdateTracer) {
        self.provider = provider
        self.version = version
        super.init(path: path, tracer: tracer)
    }

    override func computeSize(_ proposal: ProposedViewSize) -> CGSize { provider.sizeThatFits(proposal) }

    override func isEquivalent(to other: LayoutComputer) -> Bool {
        guard let other = other as? PlatformViewComputer else { return false }
        return other.provider === provider && other.version == version
    }
}

/// Builds the graph for a representable view: `make` runs once per identity, `update` whenever the
/// view value or the environment it reads changes.
@MainActor
public func _makePlatformViewHost<V>(
    view: _GraphValue<V>,
    inputs: _ViewInputs,
    render: (@MainActor (AnyObject, Int) -> AnyView)? = nil,
    make: @escaping @MainActor (V, EnvironmentValues, Transaction) -> _PlatformViewProvider,
    update: @escaping @MainActor (_PlatformViewProvider, V, EnvironmentValues, Transaction) -> Void
) -> _ViewOutputs {
    let inputs = inputs.with(path: typeName(V.self))
    let state = PlatformViewState()
    let environment = inputs.environment
    let host = inputs.host
    let scope = inputs.animationScope
    // The host keeps this attribute, so the attribute must not keep the host.
    let content = Attribute<RenderContent>(inputs.subgraph, isEqual: { $0 == $1 }) { [unowned host] in
        let value = view.attribute.value
        let env = environment.value
        let transaction = scope?.resolve(host.currentTransaction) ?? host.currentTransaction
        AnyAttribute.withoutDependencies {
            if let provider = state.provider {
                update(provider, value, env, transaction)
            } else {
                let provider = make(value, env, transaction)
                state.provider = provider
                update(provider, value, env, transaction)
            }
        }
        state.version += 1
        if render == nil && state.provider!.isInvisible { return .empty }
        return .platformView(PlatformViewToken(object: state.provider!.platformView, version: state.version))
    }
    inputs.subgraph.onDestroy {
        state.provider?.dismantle()
        state.provider = nil
    }
    let geometry = inputs.geometry
    let size = Attribute<CGSize>(inputs.subgraph, isEqual: { $0 == $1 }) { geometry.value.frame.size }
    size.order = inputs.depth
    size.onChange = { state.provider?.setSize($0) }
    size.isEager = true
    if let render {
        // Keep the representable identity and lifecycle, but let the SwiftUI subtree
        // handle measurement, hit testing, accessibility and presentation.
        let child = Attribute<AnyView>(inputs.subgraph) {
            _ = content.value
            return render(state.provider!.platformView, state.version)
        }
        return AnyView._makeView(view: _GraphValue(child), inputs: inputs)
    }
    inputs.makePlatformNode(content: content)
    let tracer = inputs.tracer
    let path = inputs.path
    let layout = inputs.makeLayoutAttribute {
        _ = content.value
        return PlatformViewComputer(provider: state.provider!, version: state.version, path: path, tracer: tracer)
    }
    return _ViewOutputs(layout: layout)
}


/// A Flutter texture already registered by the host. The renderer never copies its video frames.
@MainActor public protocol _TextureLayer: AnyObject {
    var _textureID: Int { get }
    var _textureFill: Bool { get }
}
