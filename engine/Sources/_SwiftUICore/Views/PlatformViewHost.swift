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
    func sizeThatFits(_ proposal: ProposedViewSize) -> CGSize
    /// Allows a hosted SwiftUI subtree to supply the default size.
    func sizeThatFits(_ proposal: ProposedViewSize, measuringContent: (ProposedViewSize) -> CGSize) -> CGSize
    /// Called once when the view leaves the hierarchy.
    func dismantle()
    /// The view shows nothing and takes no touches (it only watches its window or its size).
    var isInvisible: Bool { get }
    func setSize(_ size: CGSize)
    func setFrame(_ frame: CGRect)
    /// Invalidates drawing and measurement independently of updates to the representable value.
    func setInvalidationHandler(_ invalidate: (() -> Void)?)
}

extension _PlatformViewProvider {
    public var isInvisible: Bool { false }
    public func setSize(_ size: CGSize) {}
    public func setFrame(_ frame: CGRect) { setSize(frame.size) }
    public func setInvalidationHandler(_ invalidate: (() -> Void)?) {}
    public func sizeThatFits(_ proposal: ProposedViewSize, measuringContent: (ProposedViewSize) -> CGSize) -> CGSize {
        sizeThatFits(proposal)
    }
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
    var updating = false
}

final class PlatformViewComputer: LayoutComputer {
    let provider: _PlatformViewProvider
    let version: Int
    let renderedLayout: LayoutComputer?

    init(provider: _PlatformViewProvider, version: Int, path: ViewPath, tracer: UpdateTracer, renderedLayout: LayoutComputer? = nil) {
        self.provider = provider
        self.version = version
        self.renderedLayout = renderedLayout
        super.init(path: path, tracer: tracer)
    }

    override func computeSize(_ proposal: ProposedViewSize) -> CGSize {
        guard let renderedLayout else { return provider.sizeThatFits(proposal) }
        return provider.sizeThatFits(proposal, measuringContent: renderedLayout.sizeThatFits)
    }

    override func isEquivalent(to other: LayoutComputer) -> Bool {
        guard let other = other as? PlatformViewComputer else { return false }
        return other.provider === provider && other.version == version && other.renderedLayout === renderedLayout
    }
}

/// Builds the graph for a representable view: `make` runs once per identity, `update` whenever the
/// view value or the environment it reads changes.
@MainActor
public func _makePlatformViewHost<V>(
    view: _GraphValue<V>,
    inputs: _ViewInputs,
    render: (@MainActor (_PlatformViewProvider, Int) -> AnyView)? = nil,
    make: @escaping @MainActor (V, EnvironmentValues, Transaction) -> _PlatformViewProvider,
    update: @escaping @MainActor (_PlatformViewProvider, V, EnvironmentValues, Transaction) -> Void
) -> _ViewOutputs {
    let inputs = inputs.with(path: typeName(V.self))
    let state = PlatformViewState()
    let environment = inputs.environment
    let host = inputs.host
    let scope = inputs.animationScope
    let invalidations = Attribute(inputs.subgraph, value: 0)
    // The host keeps this attribute, so the attribute must not keep the host.
    let revision = Attribute<Int>(inputs.subgraph, isEqual: { $0 == $1 }) { [unowned host] in
        let value = view.attribute.value
        let env = environment.value
        let transaction = scope?.resolve(host.currentTransaction) ?? host.currentTransaction
        state.updating = true
        AnyAttribute.withoutDependencies {
            if let provider = state.provider {
                update(provider, value, env, transaction)
            } else {
                let provider = make(value, env, transaction)
                state.provider = provider
                update(provider, value, env, transaction)
                provider.setInvalidationHandler { [weak state = state, weak invalidations = invalidations] in
                    guard state?.updating == false, let invalidations else { return }
                    invalidations.setValue((invalidations.peekValue ?? 0) &+ 1)
                }
            }
        }
        state.updating = false
        state.version &+= 1
        return state.version
    }
    inputs.subgraph.onDestroy {
        state.provider?.setInvalidationHandler(nil)
        state.provider?.dismantle()
        state.provider = nil
    }
    let geometry = inputs.geometry
    let spaces = render == nil ? nil : inputs.coordinateSpaces
    let frame = Attribute<CGRect>(inputs.subgraph, isEqual: { $0 == $1 }) {
        let bounds = geometry.value.frame
        guard render != nil else { return CGRect(origin: .zero, size: bounds.size) }
        let location = spaces?.globalOffset() ?? .zero
        return bounds.offsetBy(dx: location.x, dy: location.y)
    }
    frame.order = inputs.depth
    frame.onChange = { state.provider?.setFrame($0) }
    frame.isEager = true
    let path = inputs.path
    let tracer = inputs.tracer
    if let render {
        let child = Attribute<AnyView>(inputs.subgraph) {
            let version = revision.value &+ invalidations.value
            return render(state.provider!, version)
        }
        let placement = Attribute<ViewGeometry>(inputs.subgraph, isEqual: { $0 == $1 }) {
            let geometry = geometry.value
            return ViewGeometry(origin: geometry.origin, size: geometry.size, proposal: ProposedViewSize(geometry.size))
        }
        let rendered = AnyView._makeView(view: _GraphValue(child), inputs: inputs.child(geometry: placement))
        let layout = inputs.makeLayoutAttribute {
            let version = revision.value &+ invalidations.value
            return PlatformViewComputer(provider: state.provider!, version: version, path: path,
                                        tracer: tracer, renderedLayout: rendered.layout.value)
        }
        return _ViewOutputs(layout: layout, preferences: rendered.preferences)
    }
    let content = Attribute<RenderContent>(inputs.subgraph, isEqual: { $0 == $1 }) {
        let version = revision.value &+ invalidations.value
        guard let provider = state.provider, !provider.isInvisible else { return .empty }
        return .platformView(PlatformViewToken(object: provider.platformView, version: version))
    }
    inputs.makePlatformNode(content: content)
    let layout = inputs.makeLayoutAttribute {
        let version = revision.value &+ invalidations.value
        return PlatformViewComputer(provider: state.provider!, version: version, path: path, tracer: tracer)
    }
    return _ViewOutputs(layout: layout)
}

/// A Flutter texture already registered by the host. The renderer never copies its video frames.
@MainActor public protocol _TextureLayer: AnyObject {
    var _textureID: Int { get }
    var _textureFill: Bool { get }
}

@_spi(UIKit)
public struct _PlatformTextureView: View {
    public typealias Body = Never
    let layer: any _TextureLayer
    let version: Int

    public init(layer: any _TextureLayer, version: Int) {
        self.layer = layer
        self.version = version
    }

    public var body: Never { fatalError("A platform texture is a primitive view") }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let content = view.attribute.map(inputs.subgraph, isEqual: { $0 == $1 }) { value in
            RenderContent.platformView(PlatformViewToken(object: value.layer, version: value.version))
        }
        inputs.makePlatformNode(content: content)
        let tracer = inputs.tracer
        let path = inputs.path
        return _ViewOutputs(layout: inputs.makeLayoutAttribute { FlexibleLayoutComputer(path: path, tracer: tracer) })
    }

    public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        .unaryElement(view: view, inputs: inputs)
    }
}

/// The backend still arbitrates pointers with SwiftUI gestures on the same path.
@_spi(UIKit)
public struct _PlatformPointerGesture: Gesture {
    public typealias Value = Void
    let version: Int
    let requirements: () -> TouchRequirements
    let receive: (PointerEvent) -> Void

    public init(version: Int, requirements: @escaping () -> TouchRequirements, receive: @escaping (PointerEvent) -> Void) {
        self.version = version
        self.requirements = requirements
        self.receive = receive
    }

    public func _makeRecognizer() -> _TypedRecognizer<Void> {
        PlatformPointerRecognizer(requirements: requirements(), receive: receive)
    }

    private final class PlatformPointerRecognizer: _TypedRecognizer<Void> {
        let receive: (PointerEvent) -> Void
        init(requirements: TouchRequirements, receive: @escaping (PointerEvent) -> Void) {
            self.receive = receive
            super.init()
            self.requirements = requirements
        }

        override func handle(_ event: PointerEvent) {
            receive(event)
            if event.phase == .ended || event.phase == .cancelled {
                finish(event.phase == .ended ? .ended : .failed)
            }
        }
    }
}

extension TouchRequirements {
    @_spi(UIKit) public static var _empty: Self { Self() }
    @_spi(UIKit)
    public func _combining(_ other: TouchRequirements) -> TouchRequirements { combining(other) }
}

extension PointerEvent {
    @_spi(UIKit)
    @MainActor
    public func _origin(in space: CoordinateSpace) -> CGPoint {
        space == .local ? .zero : (originInSpace?(space) ?? .zero)
    }
}

/// Lets a mounted platform view query the layout of its actual SwiftUI children.
@_spi(UIKit)
public struct _PlatformMeasuredView: View {
    public typealias Body = Never
    let content: AnyView
    let install: (@escaping (ProposedViewSize) -> CGSize?) -> (() -> Void)

    public init(content: AnyView, install: @escaping (@escaping (ProposedViewSize) -> CGSize?) -> (() -> Void)) {
        self.content = content
        self.install = install
    }

    public var body: Never { fatalError("A measured platform view is a primitive view") }

    public static func _makeView(view: _GraphValue<Self>, inputs: _ViewInputs) -> _ViewOutputs {
        let child = view.attribute.map(inputs.subgraph) { $0.content }
        let outputs = AnyView._makeView(view: _GraphValue(child), inputs: inputs)
        let detach = AnyAttribute.withoutDependencies {
            view.attribute.value.install { [weak host = inputs.host, weak layout = outputs.layout] proposal in
                guard let host, let layout, !layout.isDestroyed else { return nil }
                return AnyAttribute.withoutDependencies {
                    let computer = host.isUpdating ? layout.peekValue : layout.value
                    return computer?.sizeThatFits(proposal)
                }
            }
        }
        inputs.subgraph.onDestroy(detach)
        return outputs
    }

    public static func _makeViewList(view: _GraphValue<Self>, inputs: _ViewListInputs) -> _ViewListOutputs {
        .unaryElement(view: view, inputs: inputs)
    }
}

@_spi(UIKit)
public struct _PlatformControllerPresentation {
    public let dismiss: @MainActor (Bool) -> Void
    public let updateEnvironment: @MainActor (EnvironmentValues) -> Void
}

extension ViewGraph {
    @_spi(UIKit)
    public func _afterPlatformUpdate(_ action: @escaping @MainActor () -> Void) {
        enqueueAfterUpdate(action)
    }

    @_spi(UIKit)
    public var _platformContainerInsets: EdgeInsets { safeAreas.peekValue?.container ?? EdgeInsets() }

    /// Presents UIKit-owned SwiftUI content on this graph's existing presentation layer.
    @_spi(UIKit)
    public func _presentPlatformController(
        _ content: AnyView, fullScreen: Bool, animated: Bool, environment local: EnvironmentValues?, onDismiss: @escaping @MainActor (Bool) -> Void
    ) -> _PlatformControllerPresentation {
        let registry = presentations!
        let id = registry.makeID()
        let subgraph = rootSubgraph.makeChild()
        var shown = true
        var closing = false
        weak var installedEntry: PresentationEntry?
        let finish: @MainActor (Bool, Bool) -> Void = { [weak self, weak registry, weak subgraph] animated, interactive in
            guard shown, !closing else { return }
            closing = true
            let remove: @MainActor @Sendable () -> Void = { [weak self, weak registry, weak subgraph] in
                guard shown else { return }
                shown = false
                if animated {
                    registry?.remove(id: id)
                } else if let registry {
                    withTransaction(\.disablesAnimations, true) {
                        registry.entries.setValue((registry.entries.peekValue ?? []).filter { $0.id != id })
                    }
                }
                self?.enqueueAfterUpdate { [weak subgraph] in subgraph?.destroy() }
                onDismiss(interactive)
            }
            if animated, installedEntry?.slideSheet?(false, remove) == true { return }
            remove()
        }
        let rootEnvironment = environment
        let localEnvironment = Attribute(subgraph, value: local)
        let values = Attribute<EnvironmentValues>(subgraph) {
            var result = localEnvironment.value ?? rootEnvironment.value
            result.dismiss = DismissAction(action: { finish(true, false) })
            result.isPresented = true
            if result.interfaceFamily == .phone {
                result.phonePresentationID = id
                result.isPhoneSheet = !fullScreen
                result.isPhoneCover = fullScreen
                result.phoneSheetGlass = false
            }
            return result
        }
        let entry = PresentationEntry(id: id, kind: fullScreen ? .fullScreenCover : .sheet, subgraph: subgraph,
                                      environment: values, anchor: nil, dismiss: { finish(true, true) }) { inputs in
            AnyView._makeView(view: _GraphValue(inputs.constant(content)), inputs: inputs)
        }
        if !fullScreen && renderer.backend.interfaceFamily == .phone {
            entry.dimsPhoneBackground = Attribute(subgraph, value: false, isEqual: { $0 == $1 })
        }
        installedEntry = entry
        entry.isPresented = { shown && !closing }
        entry.animatesOpening = animated
        if isUpdating {
            enqueueAfterUpdate { if shown { registry.present(entry) } }
        } else {
            registry.present(entry)
        }
        subgraph.onDestroy {
            if shown {
                shown = false
                onDismiss(false)
            }
        }
        return _PlatformControllerPresentation(dismiss: { finish($0, false) }, updateEnvironment: { [weak localEnvironment] values in
            localEnvironment?.setValue(values)
        })
    }
}
