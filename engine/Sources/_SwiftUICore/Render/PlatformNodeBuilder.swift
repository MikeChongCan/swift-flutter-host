import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

struct RenderSnapshot: Equatable {
    var frame: CGRect
    var content: RenderContent
}

@MainActor
extension _ViewInputs {
    /// Creates a platform render node for this view plus the eager "sink" attribute that pushes its
    /// frame/content to the renderer whenever (and only when) they change.
    ///
    /// Returns render inputs for children of the node (for container nodes such as buttons,
    /// scroll views and effects).
    @discardableResult
    func makePlatformNode(
        content: Attribute<RenderContent>,
        actions: RenderActions? = nil,
        childOrigin: Attribute<CGPoint>? = nil
    ) -> _RenderInputs {
        let renderer = host.renderer
        let node = makePlatformNodeWithoutSink(actions: actions)

        let geometry = self.geometry
        let origin = render.origin
        let environment = self.environment
        let sink = Attribute<RenderSnapshot>(subgraph, isEqual: { $0 == $1 }) {
            let placed = geometry.value
            let base = origin?.value ?? .zero
            let resolved = TextInputBorderShape.withEnvironment(environment) { content.value }
            return RenderSnapshot(frame: CGRect(origin: placed.origin - base, size: placed.size), content: resolved)
        }
        sink.setLabel("render \(path)")
        sink.order = depth
        sink.onChange = { [viewPath = path] snapshot in
            if !renderer.backend.supportsShapeDrawingOptions, case .effect(.clip(let path)) = snapshot.content {
                if path._usesEvenOddFill { renderer.backend.reportUnsupported("clipShape: even-odd winding", path: viewPath) }
                if !path._isAntialiased && !path.isRectangularClip {
                    renderer.backend.reportUnsupported("clipShape: disabling antialiasing", path: viewPath)
                }
            }
            renderer.update(node, frame: snapshot.frame, content: snapshot.content)
        }
        sink.isEager = true

        let ownOrigin = childOrigin ?? Attribute<CGPoint>(subgraph, isEqual: { $0 == $1 }) { geometry.value.origin }
        return _RenderInputs(parent: node, origin: ownOrigin)
    }

    /// A platform render node for a view without children (text, images, shapes, colors): its
    /// sink computes the content itself, and no origin is made for children.
    func makeLeafPlatformNode(actions: RenderActions? = nil, content: @escaping @MainActor () -> RenderContent) {
        let renderer = host.renderer
        let node = makePlatformNodeWithoutSink(actions: actions)
        let geometry = self.geometry
        let origin = render.origin
        let environment = self.environment
        let sink = Attribute<RenderSnapshot>(subgraph, isEqual: { $0 == $1 }) {
            let placed = geometry.value
            let base = origin?.value ?? .zero
            let resolved = TextInputBorderShape.withEnvironment(environment, content)
            return RenderSnapshot(frame: CGRect(origin: placed.origin - base, size: placed.size), content: resolved)
        }
        sink.setLabel("render \(path)")
        sink.order = depth
        sink.onChange = { snapshot in
            renderer.update(node, frame: snapshot.frame, content: snapshot.content)
        }
        sink.isEager = true
    }

    /// Creates a platform render node for this view whose frame and content someone else pushes to
    /// the renderer (`makePlatformNode` adds the sink attribute that does).
    func makePlatformNodeWithoutSink(actions: RenderActions? = nil) -> RenderNode {
        let renderer = host.renderer
        let node = renderer.makePlatformNode(path: path)
        node.animationScope = animationScope
        if var actions {
            if actions.primary != nil, AnyAttribute.withoutDependencies({ environment.value.hasSpringLoadingPolicy }) {
                let environment = environment
                actions.canSpringLoad = { [weak environment] in
                    guard let values = environment?.value, values.isEnabled else { return false }
                    return values.springLoadingBehavior == .enabled ||
                        (values.springLoadingBehavior == .automatic && values._springLoadsAutomatically)
                }
                if !renderer.backend.supportsLocalTransfer,
                   AnyAttribute.withoutDependencies({ environment.value.springLoadingBehavior == .enabled }) {
                    renderer.backend.reportUnsupported("springLoadingBehavior", path: path)
                }
            }
            phoneListButtonScope?.registerOtherControl(actions, in: subgraph)
            renderer.setActions(node, forwarding(actions, from: node))
        }
        renderer.append(node, to: render.parent)
        subgraph.onDestroy { renderer.remove(node) }
        if let attachment = accessibility, !attachment.isConsumed {
            attachment.isConsumed = true
            let properties = attachment.properties
            let sink = Attribute<AccessibilityProperties>(subgraph, isEqual: { $0 == $1 }) { properties.value }
            let path = path
            sink.onChange = { properties in
                if !renderer.backend.supportsLocalTransfer, properties.dragPoint != nil || properties.dropPoint != nil {
                    renderer.backend.reportUnsupported("accessibilityDragPoint, accessibilityDropPoint", path: path)
                }
                renderer.setAccessibility(node, properties)
            }
            sink.isEager = true
        }
        return node
    }

    /// The actions of a view that takes touches inside a `simultaneousGesture`: backends give a touch to one view, so
    /// its pointer action passes the event on, to the gesture around it first (a grid row's tap selects the row before
    /// the double tap inside it edits a cell).
    func forwarding(_ actions: RenderActions, from node: RenderNode) -> RenderActions {
        guard let gesture = simultaneousGesture, actions.pointer != nil || actions.primary != nil || actions.pressed != nil
        else { return actions }
        var actions = actions
        let own = actions.pointer
        let forward: @MainActor (PointerEvent) -> Void = { [weak node] event in
            guard let node, let outer = gesture.node, let pointer = outer.actions.pointer else { return }
            var outerEvent = event
            outerEvent.location = node.convert(event.location, to: outer)
            if let start = event.pinch?.startLocation { outerEvent.pinch?.startLocation = node.convert(start, to: outer) }
            pointer(outerEvent)
        }
        node.outerPointer = forward
        actions.pointer = { event in
            forward(event)
            own?(event)
        }
        return actions
    }

    /// A constant attribute in this view's subgraph.
    func constant<T>(_ value: T) -> Attribute<T> {
        Attribute(subgraph, value: value)
    }
}
